import test from 'node:test';
import assert from 'node:assert/strict';
import { EventEmitter, once } from 'node:events';
import { mkdtemp, mkdir, writeFile, rm, symlink, link, stat } from 'node:fs/promises';
import { tmpdir } from 'node:os';
import { dirname, basename, join, resolve } from 'node:path';
import { request } from 'node:http';
import { Workspace, AttachmentStore, FILE_LIMITS } from '../src/workspace.mjs';
import { createBridgeServer } from '../src/server.mjs';

async function fixture() {
  const base = await mkdtemp(join(tmpdir(), 'codex-remote-test-v2-'));
  const root = join(base, 'workspace'); await mkdir(root); await mkdir(join(root, 'src'));
  await writeFile(join(root, 'hello.txt'), 'Hello 工作区'); await writeFile(join(root, '.env'), 'SECRET');
  await writeFile(join(root, 'auth.json'), 'SECRET'); await writeFile(join(root, 'src', 'main.js'), 'console.log(1);');
  return { base, root, async close() { assert.equal(dirname(resolve(base)), resolve(tmpdir())); assert.ok(basename(base).startsWith('codex-remote-test-v2-')); await rm(base, { recursive: true, force: true }); } };
}

test('workspace confines paths and rejects secret names, hidden files, links and hard links', async () => {
  const f = await fixture();
  try {
    const workspace = new Workspace(f.root); await workspace.init();
    const list = await workspace.list(); assert.deepEqual(list.entries.map(x => x.name), ['src','hello.txt']);
    for (const path of ['../hello.txt', '.env', 'auth.json', '/etc/passwd', 'C:/Windows/win.ini', 'src/../hello.txt', 'src\\main.js']) await assert.rejects(workspace.locate(path));
    const outside = join(f.base, 'outside'); await mkdir(outside); await writeFile(join(outside, 'safe.txt'), 'outside');
    await symlink(outside, join(f.root, 'linked'), process.platform === 'win32' ? 'junction' : 'dir');
    await assert.rejects(workspace.locate('linked/safe.txt'), { code: 'LINK_REJECTED' });
    await link(join(outside, 'safe.txt'), join(f.root, 'hard.txt')); await assert.rejects(workspace.locate('hard.txt'), { code: 'LINK_REJECTED' });
    assert.ok(!(await workspace.list()).entries.some(x => ['linked','hard.txt'].includes(x.name)));
    await assert.rejects(new Workspace().list(), { code: 'WORKSPACE_DISABLED' });
  } finally { await f.close(); }
});

test('workspace text previews are capped and downloads enforce byte limits', async () => {
  const f = await fixture();
  try {
    const workspace = new Workspace(f.root); await workspace.init();
    const preview = await workspace.preview('hello.txt'); assert.equal(preview.kind, 'text'); assert.equal(preview.text, 'Hello 工作区');
    const original = await workspace.download('hello.txt'); assert.equal(original.data.toString(), 'Hello 工作区');
    await writeFile(join(f.root, 'large.txt'), Buffer.alloc(FILE_LIMITS.maxPreviewBytes + 100, 65));
    const capped = await workspace.preview('large.txt'); assert.equal(capped.truncated, true); assert.equal(capped.text.length, FILE_LIMITS.maxPreviewBytes);
    await writeFile(join(f.root, 'too-large.bin'), Buffer.alloc(FILE_LIMITS.maxDownloadBytes + 1));
    await assert.rejects(workspace.download('too-large.bin'), { code: 'FILE_TOO_LARGE' });
  } finally { await f.close(); }
});

test('attachments are owner-bound, size-limited and translated to Codex input without path injection', async () => {
  const f = await fixture(); const store = new AttachmentStore(join(f.base, 'state')); await store.init();
  try {
    const text = await store.upload('one', { name: 'note.txt', mime: 'text/plain', base64: Buffer.from('Attachment content').toString('base64') });
    assert.equal(text.kind, 'text'); assert.ok(store.inputs('one', [text.id])[0].text.includes('Attachment content'));
    assert.throws(() => store.inputs('two', [text.id]), { code: 'ATTACHMENT_GONE' });
    assert.throws(() => store.inputs('one', [text.id, text.id]), { code: 'INVALID_ATTACHMENTS' });
    const png = Buffer.from([137,80,78,71,13,10,26,10,0,0,0,0]);
    const image = await store.upload('one', { name: 'pixel.png', mime: 'image/png', base64: png.toString('base64') });
    const input = store.inputs('one', [image.id])[0]; assert.equal(input.type, 'localImage'); assert.equal(dirname(input.path), store.directory);
    for (const body of [
      { name: '../leak.txt', mime: 'text/plain', base64: 'YQ==' },
      { name: 'bad.png', mime: 'image/png', base64: 'YQ==' },
      { name: 'bad.txt', mime: 'text/plain', base64: 'YQ===' },
      { name: 'large.txt', mime: 'text/plain', base64: Buffer.alloc(FILE_LIMITS.maxTextAttachmentBytes + 1, 65).toString('base64') }
    ]) await assert.rejects(store.upload('one', body));
    await store.revoke('one'); assert.throws(() => store.inputs('one', [image.id]));
  } finally { const path = store.directory; await store.close(); await assert.rejects(stat(path), { code: 'ENOENT' }); await f.close(); }
});

class RPC extends EventEmitter {
  ready = true; closed = false; calls = []; replies = [];
  async call(method, params) {
    this.calls.push({ method, params });
    if (method === 'model/list') return { data: [{ id: 'test-model', model: 'test-model', displayName: 'Test model' }], nextCursor: null };
    if (method === 'thread/start') return { thread: { id: 'new-thread', turns: [], cwd: params.cwd || 'default' } };
    if (method === 'turn/start') return { turn: { id: 'new-turn', status: 'inProgress', items: [] } };
    return {};
  }
  respond(id, result) { this.replies.push({ id, result }); }
  reject() {}
  async close() { this.closed = true; this.ready = false; this.emit('closed'); }
}

test('v2 routes create threads, share files, attach input, manage devices, expose skills and use optional gateway hooks', async () => {
  const f = await fixture(); const rpc = new RPC(); const notices = []; const revoked = [];
  const gateway = {
    serve(req, res, url) { if (url.pathname !== '/test-web') return false; res.writeHead(200, { 'Content-Type': 'application/json' }); res.end('{"web":true}'); return true; },
    async push(method, path, device) { return { deviceId: device.id, method, path }; },
    notify(device, kind) { notices.push({ device, kind }); }, revoke(id) { revoked.push(id); }
  };
  const skillLibrary = { async list(options) { return { skills: [{ id: 'skill-1', name: options.query || 'Example' }], categories: [], truncated: false }; }, async get(id) { return { id, content: 'Fixture skill' }; } };
  const bridge = await createBridgeServer({ rpc, stateDir: join(f.base, 'state'), network: { publicOrigin: 'https://v2.test' }, workspaceRoot: f.root, gateway, skillLibrary });
  bridge.server.listen(0, '127.0.0.1'); await once(bridge.server, 'listening'); const port = bridge.server.address().port;
  const one = await bridge.devices.create('One'); const two = await bridge.devices.create('Two');
  const send = (path, method = 'GET', body, token = one.token) => new Promise((resolve, reject) => {
    const bytes = body === undefined ? null : Buffer.from(JSON.stringify(body));
    const req = request({ hostname: '127.0.0.1', port, path, method, headers: { Host: 'v2.test', ...(token ? { Authorization: `Bearer ${token}` } : {}), ...(bytes ? { 'Content-Type': 'application/json', 'Content-Length': bytes.length } : {}) } }, res => {
      const chunks = []; res.on('data', b => chunks.push(b)); res.on('end', () => { const data = Buffer.concat(chunks); let body; try { body = JSON.parse(data); } catch {} resolve({ status: res.statusCode, body, data, headers: res.headers }); });
    }); req.on('error', reject); req.end(bytes);
  });
  try {
    assert.equal((await send('/test-web', 'GET', undefined, '')).body.web, true);
    assert.equal((await send('/v1/workspace', 'GET', undefined, '')).status, 401);
    assert.equal((await send('/v1/models')).body.data[0].id, 'test-model');
    const created = await send('/v1/threads', 'POST', { cwd: 'src', model: 'test-model' }); assert.equal(created.status, 201);
    assert.deepEqual(rpc.calls.at(-1), { method: 'thread/start', params: { cwd: join(f.root, 'src'), model: 'test-model' } });
    assert.equal((await send('/v1/threads', 'POST', { cwd: '../outside' })).status, 403);
    assert.equal((await send('/v1/workspace')).body.entries.length, 2);
    assert.equal((await send('/v1/files/preview?path=hello.txt')).body.text, 'Hello 工作区');
    const file = await send('/v1/files/download?path=hello.txt'); assert.equal(file.data.toString(), 'Hello 工作区'); assert.match(file.headers['content-disposition'], /attachment/);
    const upload = await send('/v1/attachments', 'POST', { name: 'hello.txt', mime: 'text/plain', base64: Buffer.from('Phone attachment').toString('base64') }); assert.equal(upload.status, 201);
    assert.equal((await send('/v1/threads/new-thread/turns', 'POST', { text: '', attachments: [upload.body.id], model: 'test-model' })).status, 200);
    assert.equal(rpc.calls.at(-1).params.model, 'test-model'); assert.match(rpc.calls.at(-1).params.input[0].text, /Phone attachment/);
    const devices = (await send('/v1/devices')).body; assert.equal(devices.devices.length, 2); assert.ok(!JSON.stringify(devices).includes('tokenHash'));
    const diagnostic = (await send('/v1/diagnostics')).body; assert.equal(diagnostic.workspaceEnabled, true); assert.ok(!JSON.stringify(diagnostic).includes(f.root));
    assert.equal((await send('/v1/skills?q=Search')).body.skills[0].name, 'Search');
    assert.equal((await send('/v1/skills/skill-1')).body.content, 'Fixture skill');
    assert.equal((await send('/v1/push/status')).body.deviceId, one.deviceId);
    rpc.emit('request', { id: 'approval', method: 'item/fileChange/requestApproval', params: { threadId: 'new-thread', turnId: 'new-turn' } });
    rpc.emit('notification', { method: 'turn/completed', params: { threadId: 'new-thread', turn: { id: 'new-turn', status: 'completed' } } });
    assert.deepEqual(notices.map(x => x.kind), ['approval','completed']);
    assert.equal((await send(`/v1/devices/${two.deviceId}`, 'DELETE')).body.revoked, true); assert.equal(revoked[0], two.deviceId);
    await bridge.revokeDevice(one.deviceId); assert.equal((await send('/v1/devices')).status, 401);
  } finally { await bridge.close(); await f.close(); }
});
