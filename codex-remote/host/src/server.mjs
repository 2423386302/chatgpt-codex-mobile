import { sameLAN, verifyLANCertificate } from './lan.mjs';
import http from 'node:http';
import https from 'node:https';
import { readFile } from 'node:fs/promises';
import { randomBytes } from 'node:crypto';
import { hostname } from 'node:os';
import { HttpError, DeviceStore, PairingCode, RateLimiter, sanitize, validateNetwork } from './security.mjs';
import { Workspace, AttachmentStore, FILE_LIMITS } from './workspace.mjs';

const supportedRequests = new Set(['item/commandExecution/requestApproval', 'item/fileChange/requestApproval', 'item/tool/requestUserInput']);
const notifications = new Set([
  'thread/started', 'thread/status/changed', 'thread/name/updated', 'thread/closed', 'thread/archived',
  'thread/deleted', 'thread/unarchived', 'turn/started', 'turn/completed', 'turn/diff/updated',
  'turn/plan/updated', 'item/started', 'item/completed', 'item/agentMessage/delta', 'item/plan/delta',
  'item/commandExecution/outputDelta', 'item/fileChange/outputDelta', 'item/fileChange/patchUpdated',
  'item/mcpToolCall/progress', 'error'
]);

export class EventBuffer {
  constructor({ maxCount = 2000, maxBytes = 8 * 1024 * 1024, now = Date.now } = {}) {
    this.base = now() * 100; this.cursor = this.base; this.floor = this.base;
    this.events = []; this.bytes = 0; this.maxCount = maxCount; this.maxBytes = maxBytes;
  }
  append(method, params) {
    let event = { seq: ++this.cursor, method, params };
    let size = Buffer.byteLength(JSON.stringify(event));
    if (size > 256 * 1024) { event = { seq: event.seq, method: 'bridge/refreshRequired', params: { reason: 'A large event was omitted. Refresh thread history.' } }; size = Buffer.byteLength(JSON.stringify(event)); }
    this.events.push({ event, size }); this.bytes += size;
    while (this.events.length > this.maxCount || this.bytes > this.maxBytes) {
      const removed = this.events.shift(); this.bytes -= removed.size; this.floor = removed.event.seq;
    }
  }
  read(after) {
    if (after !== 0 && (after < this.base || after > this.cursor)) throw new HttpError(409, 'BRIDGE_RESTARTED', 'Host restarted. Refresh history and restart polling with after=0.');
    if (after !== 0 && after < this.floor) throw new HttpError(409, 'EVENTS_EXPIRED', 'Event history expired. Refresh thread history and restart polling with after=0.');
    const events = this.events.filter(entry => entry.event.seq > after).slice(0, 200).map(entry => entry.event);
    return { events, cursor: events.at(-1)?.seq ?? this.cursor };
  }
}

function object(value) { return !!value && typeof value === 'object' && !Array.isArray(value); }
function exactKeys(value, allowed) {
  if (!object(value) || Object.keys(value).some(key => !allowed.includes(key))) throw new HttpError(400, 'INVALID_BODY', 'Request contains unsupported fields.');
}
function validId(value) { return typeof value === 'string' && /^[A-Za-z0-9][A-Za-z0-9_-]{0,127}$/.test(value); }
function pagination(url) {
  const cursor = url.searchParams.get('cursor');
  if (cursor && cursor.length > 4096) throw new HttpError(400, 'INVALID_CURSOR', 'Cursor is too long.');
  return cursor || undefined;
}
async function readJSON(req, maxBytes = 65536) {
  const length = req.headers['content-length'];
  if (length && (!/^\d+$/.test(length) || Number(length) > maxBytes)) throw new HttpError(413, 'BODY_TOO_LARGE', 'Request body exceeds the endpoint size limit.');
  if (length === '0' || (!length && !req.headers['transfer-encoding'])) return {};
  if (!/^application\/json(?:;.*)?$/i.test(req.headers['content-type'] || '')) throw new HttpError(415, 'CONTENT_TYPE', 'Use application/json.');
  let size = 0; const chunks = [];
  for await (const chunk of req) {
    size += chunk.length;
    if (size > maxBytes) throw new HttpError(413, 'BODY_TOO_LARGE', 'Request body exceeds the endpoint size limit.');
    chunks.push(chunk);
  }
  try { return JSON.parse(Buffer.concat(chunks).toString('utf8')); }
  catch { throw new HttpError(400, 'INVALID_JSON', 'Request body is not valid JSON.'); }
}
function reply(res, status, body) {
  if (res.destroyed || res.writableEnded) return;
  const bytes = Buffer.from(JSON.stringify(body));
  res.writeHead(status, { 'Content-Type': 'application/json; charset=utf-8', 'Content-Length': bytes.length,
    'Cache-Control': 'no-store', 'X-Content-Type-Options': 'nosniff', 'Referrer-Policy': 'no-referrer',
    'Content-Security-Policy': "default-src 'none'; frame-ancestors 'none'" });
  res.end(bytes);
}

export async function createBridgeServer({ rpc, stateDir, network, pairing = new PairingCode(), name = hostname(), mode = 'isolated', eventOptions, now = Date.now, workspaceRoot, skillLibrary, gateway }) {
  const config = validateNetwork(network);
  const checkPeer = network.lanPin ? sameLAN(config.bindHost) : null;
  const cert = config.tlsCert ? await readFile(config.tlsCert) : null;
  if (checkPeer) verifyLANCertificate(config, cert, network.lanPin);
  const devices = new DeviceStore(stateDir); await devices.load();
  const workspace = new Workspace(workspaceRoot); await workspace.init();
  const attachments = new AttachmentStore(stateDir); await attachments.init();
  const limiter = new RateLimiter({ now }); const events = new EventBuffer(eventOptions);
  const owners = new Map(); const pending = new Map(); const resuming = new Set();
  let stopping = false;
  function notify(deviceId, kind) { if (deviceId) { try { gateway?.notify?.(deviceId, kind); } catch {} } }
  function selectedModel(model) {
    if (model === undefined || model === null) return {};
    if (typeof model !== 'string' || !/^[A-Za-z0-9][A-Za-z0-9._:/-]{0,199}$/.test(model)) throw new HttpError(400, 'INVALID_MODEL', 'Select a valid model from the model picker.');
    return { model };
  }

  function deny(request, reason) {
    try {
      if (request.method.includes('requestApproval')) rpc.respond(request.rpcId ?? request.id, { decision: 'cancel' });
      else rpc.reject(request.rpcId ?? request.id, reason || 'Request is no longer available.');
    } catch {}
  }
  function clearPending(predicate, reason) {
    for (const [id, request] of pending) {
      if (!predicate(request)) continue;
      deny(request, reason); pending.delete(id);
    }
  }
  function expirePending() { clearPending(request => request.expiresAt <= now(), 'Remote request expired.'); }
  const sweep = setInterval(expirePending, 5000); sweep.unref();

  rpc.on('request', request => {
    const threadId = request.params?.threadId;
    if (!supportedRequests.has(request.method)) { try { rpc.reject(request.id); } catch {} return; }
    const owner = owners.get(threadId);
    if (!owner || pending.size >= 64 || stopping) { deny(request, 'Open and explicitly take over this thread on the paired device first.'); return; }
    const id = randomBytes(18).toString('base64url');
    const params = sanitize(request.params);
    if (Buffer.byteLength(JSON.stringify(params)) > 256 * 1024) { deny(request, 'Approval request exceeds the mobile limit.'); return; }
    pending.set(id, { id, rpcId: request.id, method: request.method, params, owner, expiresAt: now() + 600_000 });
    notify(owner, request.method === 'item/tool/requestUserInput' ? 'input' : 'approval');
  });
  rpc.on('notification', ({ method, params }) => {
    if (method === 'serverRequest/resolved') {
      for (const [id, request] of pending) if (request.rpcId === params?.requestId) pending.delete(id);
      return;
    }
    if (method === 'turn/completed') {
      clearPending(r => r.params.threadId === params?.threadId && r.params.turnId === params?.turn?.id, 'Turn completed.');
      notify(owners.get(params?.threadId), ['failed', 'interrupted'].includes(params?.turn?.status) ? params.turn.status : 'completed');
    }
    if (method === 'error' && !params?.willRetry) notify(owners.get(params?.threadId), 'error');
    if (!notifications.has(method)) return;
    if (params?.item?.type === 'reasoning') return;
    const safe = sanitize(params);
    if (safe !== undefined) events.append(method, safe);
  });
  let connectionGeneration = 0;
  rpc.on('closed', () => {
    connectionGeneration++;
    pending.clear(); owners.clear();
    events.append('bridge/disconnected', { refreshRequired: true, message: '电脑正在重新连接 Codex。连接恢复后，请刷新并重新接管会话。' });
  });

  function ensureReady() { if (!rpc.ready || rpc.closed || stopping) throw new HttpError(503, 'CODEX_UNAVAILABLE', '电脑正在自动重连 Codex，请稍后返回电脑列表再进入，无需重新配对。'); }
  function requireOwner(threadId, device) {
    if (resuming.has(threadId)) throw new HttpError(409, 'THREAD_BUSY', 'Wait for the explicit resume operation to finish.');
    if (owners.get(threadId) !== device.id) throw new HttpError(409, 'TAKEOVER_REQUIRED', 'Explicitly resume this thread before sending messages or interrupting it.');
  }
  async function call(method, params) {
    ensureReady();
    try { return await rpc.call(method, params); }
    catch (error) { throw new HttpError(502, 'CODEX_ERROR', error.message || 'Codex request failed. Refresh history before retrying.'); }
  }
  async function revokeDevice(target) {
    if (!devices.devices.some(d => d.id === target)) throw new HttpError(404, 'DEVICE_NOT_FOUND', 'Device was not found.');
    clearPending(r => r.owner === target, 'Device was revoked.');
    for (const [threadId, owner] of owners) if (owner === target) owners.delete(threadId);
    await devices.revoke(target); await attachments.revoke(target); gateway?.revoke?.(target);
    return { revoked: true };
  }

  async function handle(req, res) {
    try {
      if (checkPeer && !checkPeer(req.socket.remoteAddress)) throw new HttpError(403, 'LAN_ONLY', 'This computer only accepts devices on the same subnet.');
      if ((req.headers.host || '').toLowerCase() !== config.allowedHost) throw new HttpError(403, 'HOST_REJECTED', 'Host header does not match PUBLIC_ORIGIN.');
      const origin = req.headers.origin;
      if ((origin && origin !== config.publicOrigin) || req.headers['sec-fetch-site'] === 'cross-site') throw new HttpError(403, 'ORIGIN_REJECTED', 'Cross-origin requests are not allowed.');
      if (!req.url?.startsWith('/') || req.url.startsWith('//') || req.url.length > 8192) throw new HttpError(400, 'INVALID_URL', 'Invalid request URL.');
      const url = new URL(req.url, config.publicOrigin);
      const ip = req.socket.remoteAddress || 'unknown';
      limiter.check(`ip:${ip}`, 360);
      if (gateway?.serve?.(req, res, url)) return;
      if (req.method === 'GET' && url.pathname === '/health') return reply(res, 200, { ok: !!rpc.ready && !rpc.closed, service: 'codex-remote', protocol: 1, mode });
      if (req.method === 'POST' && url.pathname === '/v1/pair') {
        limiter.check(`pair:${ip}`, 5); ensureReady();
        const body = await readJSON(req); exactKeys(body, ['code', 'deviceName']);
        if (typeof body.deviceName !== 'string' || !body.deviceName.trim() || body.deviceName.length > 80 || /[\x00-\x1f\x7f]/.test(body.deviceName)) throw new HttpError(400, 'INVALID_DEVICE_NAME', 'Device name must contain 1–80 printable characters.');
        if (typeof body.code !== 'string' || body.code.length > 80) throw new HttpError(400, 'INVALID_CODE', 'Pairing code is invalid.');
        pairing.consume(body.code);
        const result = await devices.create(body.deviceName.trim());
        return reply(res, 201, { ...result, name });
      }
      const device = devices.authenticate(req.headers.authorization);
      limiter.check(`device:${device.id}`, 240);
      if ((url.pathname.startsWith('/v1/push') || url.pathname === '/v1/appearance') && gateway) return reply(res, 200, await gateway.push(req.method, url.pathname, device, await readJSON(req)));
      if (req.method === 'GET' && url.pathname === '/v1/devices') return reply(res, 200, { devices: devices.devices.map(({ id, name, createdAt }) => ({ id, name, createdAt, current: id === device.id })) });
      const deviceRoute = /^\/v1\/devices\/([A-Za-z0-9_-]+)$/.exec(url.pathname);
      if (req.method === 'DELETE' && deviceRoute) {
        const target = deviceRoute[1] === 'self' ? device.id : deviceRoute[1];
        return reply(res, 200, await revokeDevice(target));
      }
      if (req.method === 'GET' && url.pathname === '/v1/diagnostics') {
        return reply(res, 200, { version: '0.4.0', mode, codexReady: !!rpc.ready && !rpc.closed, workspaceEnabled: !!workspace.root, pairedDeviceCount: devices.devices.length, pendingRequests: pending.size, eventBufferCount: events.events.length, limits: FILE_LIMITS, capabilities: ['threads','models','attachments','devices','diagnostics',...(workspace.root ? ['workspace','preview','download'] : []),...(skillLibrary ? ['skills'] : []),...(gateway ? ['web','push'] : [])] });
      }
      if (req.method === 'GET' && url.pathname === '/v1/models') return reply(res, 200, sanitize(await call('model/list', { limit: 100, cursor: pagination(url), includeHidden: false })));
      if (req.method === 'POST' && url.pathname === '/v1/threads') {
        const body = await readJSON(req); exactKeys(body, ['cwd','model']);
        const params = selectedModel(body.model);
        if (workspace.root || body.cwd !== undefined) params.cwd = (await workspace.locate(body.cwd ?? '', 'directory')).target;
        const result = await call('thread/start', params);
        if (!validId(result.thread?.id)) throw new HttpError(502, 'INVALID_THREAD_RESPONSE', 'Codex did not return a valid new thread.');
        owners.set(result.thread.id, device.id);
        return reply(res, 201, { thread: sanitize(result.thread), mode });
      }
      if (req.method === 'GET' && url.pathname === '/v1/workspace') return reply(res, 200, await workspace.list(url.searchParams.get('path') || ''));
      if (req.method === 'GET' && url.pathname === '/v1/files/preview') return reply(res, 200, await workspace.preview(url.searchParams.get('path') || ''));
      if (req.method === 'GET' && url.pathname === '/v1/files/download') {
        limiter.check(`download:${device.id}`, 20);
        const file = await workspace.download(url.searchParams.get('path') || '');
        res.writeHead(200, { 'Content-Type': file.mime, 'Content-Length': file.data.length, 'Content-Disposition': `attachment; filename="download"; filename*=UTF-8''${encodeURIComponent(file.name)}`, 'Cache-Control': 'no-store', 'X-Content-Type-Options': 'nosniff', 'Content-Security-Policy': "default-src 'none'; sandbox" });
        return res.end(file.data);
      }
      if (req.method === 'POST' && url.pathname === '/v1/attachments') {
        limiter.check(`upload:${device.id}`, 20);
        return reply(res, 201, await attachments.upload(device.id, await readJSON(req, 12 * 1024 * 1024)));
      }
      if (req.method === 'GET' && (url.pathname === '/v1/skills' || url.pathname.startsWith('/v1/skills/'))) {
        if (!skillLibrary) throw new HttpError(503, 'SKILLS_UNAVAILABLE', 'Skill library is not configured on the host.');
        try {
          const result = url.pathname === '/v1/skills' ? await skillLibrary.list({ query: url.searchParams.get('q') || undefined, category: url.searchParams.get('category') || undefined }) : await skillLibrary.get(url.pathname.slice('/v1/skills/'.length));
          if (!result) throw new HttpError(404, 'SKILL_NOT_FOUND', 'Skill was not found.');
          return reply(res, 200, result);
        } catch (error) { if (error instanceof HttpError) throw error; throw new HttpError([400,403,404,413].includes(error.status) ? error.status : 400, 'SKILL_UNAVAILABLE', 'Skill is unavailable, invalid, or exceeds the safe read limit.'); }
      }
      if (req.method === 'GET' && url.pathname === '/v1/threads') {
        const data = await call('thread/list', { limit: 50, cursor: pagination(url), sortKey: 'updated_at', sortDirection: 'desc' });
        return reply(res, 200, sanitize(data));
      }
      if (req.method === 'GET' && url.pathname === '/v1/events') {
        ensureReady(); expirePending();
        const raw = url.searchParams.get('after') || '0';
        if (!/^\d{1,16}$/.test(raw) || !Number.isSafeInteger(Number(raw))) throw new HttpError(400, 'INVALID_CURSOR', 'Event cursor must be a nonnegative safe integer.');
        const result = events.read(Number(raw));
        return reply(res, 200, { ...result, requests: [...pending.values()].filter(r => r.owner === device.id).map(({ id, method, params }) => ({ id, method, params })) });
      }
      const threadRoute = /^\/v1\/threads\/([^/]+)\/(history|resume|turns|interrupt)$/.exec(url.pathname);
      if (threadRoute) {
        const [, threadId, action] = threadRoute;
        if (!validId(threadId)) throw new HttpError(400, 'INVALID_THREAD_ID', 'Invalid thread identifier.');
        if (req.method === 'GET' && action === 'history') {
          const result = await call('thread/turns/list', { threadId, limit: 6, sortDirection: 'desc', itemsView: 'full', cursor: pagination(url) });
          return reply(res, 200, sanitize(result));
        }
        if (req.method === 'POST' && action === 'resume') {
          const body = await readJSON(req); exactKeys(body, []);
          if (resuming.has(threadId)) throw new HttpError(409, 'THREAD_BUSY', 'Another resume operation is in progress.');
          resuming.add(threadId);
          const generation = connectionGeneration;
          const previous = owners.get(threadId);
          if (previous && previous !== device.id) clearPending(r => r.params.threadId === threadId, 'Thread was taken over by another paired device.');
          owners.set(threadId, device.id);
          try {
            const result = await call('thread/resume', { threadId, excludeTurns: true });
            return reply(res, 200, { thread: sanitize(result.thread), mode });
          } catch (error) {
            clearPending(r => r.params.threadId === threadId && r.owner === device.id, 'Resume failed.');
            if (previous && generation === connectionGeneration) owners.set(threadId, previous); else owners.delete(threadId);
            throw error;
          } finally { resuming.delete(threadId); }
        }
        if (req.method === 'POST' && action === 'turns') {
          requireOwner(threadId, device); const body = await readJSON(req); exactKeys(body, ['text','attachments','model']);
          if (typeof body.text !== 'string' || Buffer.byteLength(body.text) > 48000) throw new HttpError(400, 'INVALID_TEXT', 'Message must be text up to 48000 UTF-8 bytes.');
          const files = attachments.inputs(device.id, body.attachments);
          if (!body.text.trim() && !files.length) throw new HttpError(400, 'INVALID_TEXT', 'Send text or at least one attachment.');
          const input = [...(body.text.trim() ? [{ type: 'text', text: body.text, text_elements: [] }] : []), ...files];
          const result = await call('turn/start', { threadId, input, ...selectedModel(body.model) });
          return reply(res, 200, sanitize(result));
        }
        if (req.method === 'POST' && action === 'interrupt') {
          requireOwner(threadId, device); const body = await readJSON(req); exactKeys(body, ['turnId']);
          if (!validId(body.turnId)) throw new HttpError(400, 'INVALID_TURN_ID', 'Invalid turn identifier.');
          return reply(res, 200, sanitize(await call('turn/interrupt', { threadId, turnId: body.turnId })));
        }
      }
      const requestRoute = /^\/v1\/requests\/([A-Za-z0-9_-]{24})$/.exec(url.pathname);
      if (req.method === 'POST' && requestRoute) {
        ensureReady(); expirePending(); const request = pending.get(requestRoute[1]);
        if (!request || request.owner !== device.id) throw new HttpError(404, 'REQUEST_GONE', 'Request was resolved, expired or belongs to another device.');
        const body = await readJSON(req); exactKeys(body, ['result']);
        if (request.method === 'item/tool/requestUserInput') {
          exactKeys(body.result, ['answers']);
          if (!object(body.result.answers)) throw new HttpError(400, 'INVALID_ANSWERS', 'Answers must be a question-ID map.');
          const questions = request.params.questions || [];
          if (questions.length > 32 || Object.keys(body.result.answers).length !== questions.length) throw new HttpError(400, 'INVALID_ANSWERS', 'Answer every displayed question exactly once.');
          for (const question of questions) {
            const answer = body.result.answers[question.id]; exactKeys(answer, ['answers']);
            if (!Array.isArray(answer.answers) || answer.answers.length < 1 || answer.answers.length > 20 || answer.answers.some(v => typeof v !== 'string' || !v.trim() || v.length > 8000)) throw new HttpError(400, 'INVALID_ANSWERS', 'Each answer must contain nonempty text.');
          }
        } else {
          exactKeys(body.result, ['decision']);
          if (!['accept', 'decline', 'cancel'].includes(body.result.decision)) throw new HttpError(400, 'INVALID_DECISION', 'Only one-time accept, decline or cancel is supported.');
        }
        rpc.respond(request.rpcId, body.result); pending.delete(request.id);
        return reply(res, 200, { resolved: true });
      }
      throw new HttpError(404, 'NOT_FOUND', 'Endpoint not found.');
    } catch (error) {
      reply(res, error instanceof HttpError ? error.status : 500, { error: { code: error instanceof HttpError ? error.code : 'INTERNAL_ERROR', message: error instanceof HttpError ? error.message : 'Host operation failed. Check the local host console.' } });
      if (!req.complete) req.resume();
    }
  }
  const options = { maxHeaderSize: 8192, requestTimeout: 15000, headersTimeout: 10000, keepAliveTimeout: 5000 };
  const server = config.tlsCert
    ? https.createServer({ ...options, cert, key: await readFile(config.tlsKey), minVersion: 'TLSv1.2' }, handle)
    : http.createServer(options, handle);
  return {
    server, config, pairing, devices, events, revokeDevice,
    async close() {
      if (stopping) return; stopping = true; clearInterval(sweep);
      clearPending(() => true, 'Host is stopping.'); owners.clear();
      await rpc.close();
      await attachments.close();
      if (server.listening) await new Promise(resolve => { server.close(resolve); server.closeAllConnections(); });
    }
  };
}
