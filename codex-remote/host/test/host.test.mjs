import test from 'node:test';
import assert from 'node:assert/strict';
import { EventEmitter, once } from 'node:events';
import { mkdtemp, readFile, rm } from 'node:fs/promises';
import { tmpdir } from 'node:os';
import { dirname, join, resolve, basename } from 'node:path';
import { fileURLToPath } from 'node:url';
import { request } from 'node:http';
import { PairingCode, validateNetwork, sanitize, DeviceStore, RateLimiter } from '../src/security.mjs';
import { createBridgeServer, EventBuffer } from '../src/server.mjs';
import { CodexRPC } from '../src/protocol.mjs';

const testDir = dirname(fileURLToPath(import.meta.url));
async function removeOwnedTemp(path) {
  assert.equal(dirname(resolve(path)), resolve(tmpdir()));
  assert.ok(basename(path).startsWith('codex-remote-test-'));
  await rm(path, { recursive: true, force: true });
}

class MockRPC extends EventEmitter {
  ready = true; closed = false; calls = []; responses = []; rejects = [];
  async call(method, params) {
    this.calls.push({ method, params });
    if (method === 'thread/list') return { data: [{ id: 'thread-1', name: 'Fixture', turns: [] }], nextCursor: 'next-list' };
    if (method === 'thread/resume') return { thread: { id: params.threadId, name: 'Fixture', turns: [] }, developerInstructions: 'PRIVATE_INSTRUCTIONS' };
    if (method === 'thread/turns/list') return { data: [{ id: 'turn-1', status: 'completed', items: [{ type: 'reasoning', id: 'secret', content: ['DO_NOT_FORWARD_REASONING'] }, { type: 'agentMessage', id: 'message-1', text: 'Visible response' }] }], nextCursor: null };
    if (method === 'turn/start') return { turn: { id: 'turn-2', status: 'inProgress', items: [] } };
    return {};
  }
  respond(id, result) { this.responses.push({ id, result }); }
  reject(id, reason) { this.rejects.push({ id, reason }); }
  async close() { this.closed = true; this.ready = false; this.emit('closed'); }
}

test('network configuration refuses remote plaintext and non-origin URLs', () => {
  assert.throws(() => validateNetwork({ bindHost: '0.0.0.0', port: 8787 }), /requires TLS/);
  assert.throws(() => validateNetwork({ publicOrigin: 'http://192.168.1.2:8787' }), /requires HTTPS/);
  for (const publicOrigin of ['https://example.test/path', 'https://a:b@example.test', 'https://example.test/?x=1']) assert.throws(() => validateNetwork({ publicOrigin }));
  assert.equal(validateNetwork({ publicOrigin: 'https://computer.example.test' }).publicOrigin, 'https://computer.example.test');
});

test('pairing code is single-use and expires', () => {
  let now = 1000; const first = new PairingCode({ now: () => now, ttlMs: 100 });
  assert.throws(() => first.consume('WRONG'), { code: 'PAIRING_FAILED' });
  first.consume(first.code.toLowerCase()); assert.throws(() => first.consume(first.code), { code: 'PAIRING_FAILED' });
  const second = new PairingCode({ now: () => now, ttlMs: 100 }); now = 1101;
  assert.throws(() => second.consume(second.code), { code: 'PAIRING_FAILED' });
});

test('rate limit is bounded and expires', () => {
  let now = 0; const limiter = new RateLimiter({ now: () => now, maxKeys: 2 });
  limiter.check('a', 1, 10); assert.throws(() => limiter.check('a', 1, 10), { code: 'RATE_LIMITED' });
  limiter.check('b', 1, 10); assert.throws(() => limiter.check('c', 1, 10), { code: 'RATE_LIMITED' });
  now = 11; limiter.check('c', 1, 10);
});

test('sanitizer removes reasoning items, credential fields and prototype keys', () => {
  const input = JSON.parse('{"items":[{"type":"reasoning","content":["hidden"]},{"type":"agentMessage","text":"visible"}],"accessToken":"hidden","__proto__":{"polluted":true}}');
  assert.deepEqual(sanitize(input), { items: [{ type: 'agentMessage', text: 'visible' }] });
  assert.equal({}.polluted, undefined);
});

test('event pagination detects loss and restart without silently skipping', () => {
  const events = new EventBuffer({ maxCount: 2, now: () => 100 });
  events.append('a', {}); const first = events.read(0).cursor;
  events.append('b', {}); events.append('c', {}); events.append('d', {});
  assert.throws(() => events.read(first), { code: 'EVENTS_EXPIRED' });
  assert.throws(() => events.read(1), { code: 'BRIDGE_RESTARTED' });
  assert.throws(() => events.read(999999), { code: 'BRIDGE_RESTARTED' });
  assert.deepEqual(events.read(0).events.map(v => v.method), ['c', 'd']);
});

test('device store persists hashes only and supports revocation across restart', async () => {
  const path = await mkdtemp(join(tmpdir(), 'codex-remote-test-'));
  try {
    const store = new DeviceStore(path); await store.load(); const paired = await store.create('Test iPhone');
    const contents = await readFile(join(path, 'devices.json'), 'utf8'); assert.ok(!contents.includes(paired.token));
    assert.equal(store.authenticate(`Bearer ${paired.token}`).id, paired.deviceId);
    const restarted = new DeviceStore(path); await restarted.load(); assert.equal(restarted.authenticate(`Bearer ${paired.token}`).id, paired.deviceId);
    await restarted.revoke(paired.deviceId); assert.throws(() => restarted.authenticate(`Bearer ${paired.token}`), { code: 'UNAUTHORIZED' });
    const again = new DeviceStore(path); await again.load(); assert.throws(() => again.authenticate(`Bearer ${paired.token}`), { code: 'UNAUTHORIZED' });
  } finally { await removeOwnedTemp(path); }
});

test('HTTP bridge enforces pairing, takeover, request routing, origins and teardown', async t => {
  const stateDir = await mkdtemp(join(tmpdir(), 'codex-remote-test-'));
  const rpc = new MockRPC(); const bridge = await createBridgeServer({ rpc, stateDir, network: { publicOrigin: 'https://computer.example.test' } });
  bridge.server.listen(0, '127.0.0.1'); await once(bridge.server, 'listening');
  const port = bridge.server.address().port;
  let token;
  function send(path, { method = 'GET', body, headers = {}, auth = true, raw } = {}) {
    return new Promise((resolve, reject) => {
      const content = raw ?? (body === undefined ? undefined : JSON.stringify(body));
      const req = request({ hostname: '127.0.0.1', port, path, method, headers: { Host: 'computer.example.test', ...(auth && token ? { Authorization: `Bearer ${token}` } : {}), ...(content === undefined ? {} : { 'Content-Type': 'application/json', 'Content-Length': Buffer.byteLength(content) }), ...headers } }, res => {
        let data = ''; res.setEncoding('utf8'); res.on('data', v => data += v); res.on('end', () => resolve({ status: res.statusCode, body: JSON.parse(data) }));
      }); req.on('error', reject); req.end(content);
    });
  }
  try {
    await t.test('health reveals no paths; unauthenticated reads rejected', async () => {
      const health = await send('/health'); assert.equal(health.status, 200); assert.equal(health.body.service, 'codex-remote');
      assert.equal((await send('/v1/threads')).status, 401);
      assert.equal((await send('/health', { headers: { Host: 'evil.test' } })).status, 403);
      assert.equal((await send('/health', { headers: { Origin: 'https://evil.test' } })).status, 403);
      assert.equal((await send('/health', { headers: { 'Sec-Fetch-Site': 'cross-site' } })).status, 403);
    });
    await t.test('pairing requires correct code and is single-use', async () => {
      assert.equal((await send('/v1/pair', { method: 'POST', body: { code: 'wrong', deviceName: 'Phone' } })).status, 401);
      const paired = await send('/v1/pair', { method: 'POST', body: { code: bridge.pairing.code, deviceName: 'Phone' } });
      assert.equal(paired.status, 201); token = paired.body.token; assert.ok(token);
      assert.equal((await send('/v1/pair', { method: 'POST', body: { code: bridge.pairing.code, deviceName: 'Phone' } })).status, 401);
    });
    await t.test('listing and paged history preserve cursors and omit private reasoning', async () => {
      const threads = await send('/v1/threads?cursor=previous'); assert.equal(threads.body.nextCursor, 'next-list');
      assert.equal(rpc.calls.at(-1).params.cursor, 'previous');
      const history = await send('/v1/threads/thread-1/history'); assert.equal(history.status, 200);
      assert.equal(history.body.data[0].items.length, 1); assert.ok(!JSON.stringify(history.body).includes('DO_NOT_FORWARD_REASONING'));
      assert.equal(rpc.calls.at(-1).params.sortDirection, 'desc');
    });
    await t.test('mutations require explicit resume and never override approval or sandbox settings', async () => {
      assert.equal((await send('/v1/threads/thread-1/turns', { method: 'POST', body: { text: 'Hello' } })).body.error.code, 'TAKEOVER_REQUIRED');
      assert.equal((await send('/v1/threads/thread-1/resume', { method: 'POST', body: { sandbox: 'danger-full-access' } })).status, 400);
      const resumed = await send('/v1/threads/thread-1/resume', { method: 'POST', body: {} }); assert.equal(resumed.status, 200);
      assert.deepEqual(rpc.calls.at(-1), { method: 'thread/resume', params: { threadId: 'thread-1', excludeTurns: true } });
      assert.ok(!JSON.stringify(resumed).includes('PRIVATE_INSTRUCTIONS'));
      const turn = await send('/v1/threads/thread-1/turns', { method: 'POST', body: { text: 'Hello' } }); assert.equal(turn.status, 200);
      assert.deepEqual(rpc.calls.at(-1).params, { threadId: 'thread-1', input: [{ type: 'text', text: 'Hello', text_elements: [] }] });
      assert.equal((await send('/v1/threads/thread-1/interrupt', { method: 'POST', body: { turnId: 'turn-2' } })).status, 200);
    });
    await t.test('body, type and input limits reject bad requests', async () => {
      assert.equal((await send('/v1/threads/thread-1/turns', { method: 'POST', body: { text: '' } })).status, 400);
      assert.equal((await send('/v1/threads/thread-1/turns', { method: 'POST', body: { text: 'x'.repeat(66000) } })).status, 413);
      assert.equal((await send('/v1/threads/thread-1/turns', { method: 'POST', body: { text: 'x' }, headers: { 'Content-Type': 'text/plain' } })).status, 415);
      assert.equal((await send('/v1/threads/thread-1/turns', { method: 'POST', raw: '{bad' })).status, 400);
      assert.equal((await send('/v1/events?after=NaN')).status, 400);
    });
    await t.test('events omit reasoning; only visible supported pending requests are returned', async () => {
      rpc.emit('notification', { method: 'item/reasoning/textDelta', params: { delta: 'hidden' } });
      rpc.emit('notification', { method: 'item/started', params: { item: { type: 'reasoning', content: ['hidden'] } } });
      rpc.emit('notification', { method: 'item/agentMessage/delta', params: { threadId: 'thread-1', turnId: 'turn-2', itemId: 'message-2', delta: 'Visible' } });
      rpc.emit('request', { id: 'unknown', method: 'item/tool/call', params: { threadId: 'thread-1' } });
      rpc.emit('request', { id: 'not-owned', method: 'item/fileChange/requestApproval', params: { threadId: 'thread-other' } });
      rpc.emit('request', { id: 'command-id', method: 'item/commandExecution/requestApproval', params: { threadId: 'thread-1', turnId: 'turn-2', command: 'echo fixture' } });
      const data = (await send('/v1/events?after=0')).body;
      assert.equal(data.events.length, 1); assert.equal(data.events[0].method, 'item/agentMessage/delta');
      assert.equal(data.requests.length, 1); assert.notEqual(data.requests[0].id, 'command-id');
      assert.equal(rpc.rejects.at(-1).id, 'unknown'); assert.equal(rpc.responses.at(-1).result.decision, 'cancel');
      const id = data.requests[0].id;
      assert.equal((await send(`/v1/requests/${id}`, { method: 'POST', body: { result: { decision: 'acceptForSession' } } })).status, 400);
      assert.equal((await send(`/v1/requests/${id}`, { method: 'POST', body: { result: { decision: 'accept' } } })).status, 200);
      assert.deepEqual(rpc.responses.at(-1), { id: 'command-id', result: { decision: 'accept' } });
      assert.equal((await send(`/v1/requests/${id}`, { method: 'POST', body: { result: { decision: 'accept' } } })).status, 404);
    });
    await t.test('user-input answers are validated and server-resolved requests vanish', async () => {
      rpc.emit('request', { id: 900, method: 'item/tool/requestUserInput', params: { threadId: 'thread-1', turnId: 'turn-2', questions: [{ id: 'color', question: 'Color?', isSecret: false, options: null }] } });
      let pending = (await send('/v1/events')).body.requests[0];
      assert.equal((await send(`/v1/requests/${pending.id}`, { method: 'POST', body: { result: { answers: {} } } })).status, 400);
      assert.equal((await send(`/v1/requests/${pending.id}`, { method: 'POST', body: { result: { answers: { color: { answers: ['blue'] } } } } })).status, 200);
      assert.deepEqual(rpc.responses.at(-1), { id: 900, result: { answers: { color: { answers: ['blue'] } } } });
      rpc.emit('request', { id: 901, method: 'item/fileChange/requestApproval', params: { threadId: 'thread-1', turnId: 'turn-2' } });
      rpc.emit('notification', { method: 'serverRequest/resolved', params: { threadId: 'thread-1', requestId: 901 } });
      assert.deepEqual((await send('/v1/events')).body.requests, []);
    });
    await t.test('revocation cancels approvals and immediately rejects the old bearer', async () => {
      rpc.emit('request', { id: 'pending-on-revoke', method: 'item/fileChange/requestApproval', params: { threadId: 'thread-1', turnId: 'turn-2' } });
      assert.equal((await send('/v1/devices/self', { method: 'DELETE' })).status, 200);
      assert.equal(rpc.responses.at(-1).id, 'pending-on-revoke'); assert.equal(rpc.responses.at(-1).result.decision, 'cancel');
      assert.equal((await send('/v1/threads')).status, 401);
    });
  } finally { await bridge.close(); await removeOwnedTemp(stateDir); }
});

test('real child-process NDJSON integration initializes, streams, rejects and closes', async () => {
  const rpc = new CodexRPC({ command: process.execPath, args: [join(testDir, 'fixtures', 'app-server.mjs')], timeoutMs: 1500 });
  try {
    await rpc.start(); assert.equal(rpc.ready, true);
    const list = await rpc.call('thread/list', {}); assert.equal(list.data[0].id, 'fixture-thread');
    const notification = once(rpc, 'notification'); const approval = once(rpc, 'request');
    await rpc.call('fixture/events', {});
    assert.equal((await notification)[0].method, 'item/agentMessage/delta');
    const request = (await approval)[0]; assert.equal(request.id, 'fixture-approval'); rpc.respond(request.id, { decision: 'decline' });
    await assert.rejects(rpc.call('fixture/error', {}), /Synthetic RPC failure/);
    await assert.rejects(rpc.call('fixture/timeout', {}), /timed out/);
  } finally { await rpc.close(); }
  assert.equal(rpc.closed, true); assert.equal(rpc.pending.size, 0);
});

test('NDJSON handles fragmented and coalesced frames with a per-frame byte limit', () => {
  const rpc = new CodexRPC({ maxLineBytes: 80 }); const received = [];
  rpc.child = { kill() { assert.fail('Valid frames must not terminate the process'); } };
  rpc.on('notification', message => received.push(message));
  rpc.consume('{"method":"first","params":');
  rpc.consume('{"n":1}}\n' + '{"method":"a","params":{"n":2}}\n'.repeat(5));
  assert.equal(received.length, 6); assert.equal(received[0].method, 'first'); assert.equal(rpc.closed, false);
  assert.equal(rpc.buffer, '');
});

test('oversized, malformed and disconnected RPC streams reject pending calls', () => {
  for (const chunk of ['x'.repeat(100), JSON.stringify({ method: 'x', params: { value: 'x'.repeat(90) } }) + '\n', '{not-json}\n']) {
    const rpc = new CodexRPC({ maxLineBytes: 80 }); let killed = false; let rejected = false;
    rpc.child = { kill() { killed = true; } };
    rpc.pending.set(1, { timeout: setTimeout(() => {}, 100), resolve() {}, reject() { rejected = true; } });
    rpc.consume(chunk);
    assert.equal(killed, true); assert.equal(rejected, true); assert.equal(rpc.closed, true); assert.equal(rpc.pending.size, 0);
  }
});
