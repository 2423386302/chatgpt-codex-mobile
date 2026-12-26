import { readFileSync, renameSync, writeFileSync } from 'node:fs';
import { join } from 'node:path';
import { randomUUID, createPublicKey } from 'node:crypto';
import { HttpError } from './security.mjs';

const titles = new Map(Object.entries({
  completed: '任务完成', failed: '任务失败', interrupted: '任务已停止',
  error: '执行异常', approval: '等待审批', input: '等待回答'
}));
const endpoints = /^https:\/\/(?:[a-z0-9-]+(?:\.[a-z0-9-]+)*\.push\.apple\.com\/[a-zA-Z0-9_./~=-]+|fcm\.googleapis\.com\/(?:fcm\/send|wp)\/[a-zA-Z0-9_:.~-]+)$/;
function invalid() { throw new HttpError(400, 'INVALID_SUBSCRIPTION', '无效的推送订阅或类别。'); }
export function parseSubscription(sub) {
  if (typeof sub?.endpoint !== 'string' || sub.endpoint.length > 2048 || !endpoints.test(sub.endpoint)
      || new URL(sub.endpoint).href !== sub.endpoint) invalid();
  const { p256dh, auth } = sub.keys ?? {};
  if (typeof p256dh !== 'string' || typeof auth !== 'string' || !/^[\w-]{87}$/.test(p256dh) || !/^[\w-]{22}$/.test(auth)) invalid();
  const point = Buffer.from(p256dh, 'base64url');
  if (point[0] !== 4 || point.toString('base64url') !== p256dh || Buffer.from(auth, 'base64url').toString('base64url') !== auth) invalid();
  try {
    createPublicKey({ format: 'jwk', key: { kty: 'EC', crv: 'P-256', x: point.subarray(1,33).toString('base64url'), y: point.subarray(33).toString('base64url') } });
  } catch { invalid(); }
  return { endpoint: sub.endpoint, keys: { p256dh, auth } };
}
const files = new Map([
  ['/', ['index.html', 'text/html; charset=utf-8']],
  ['/app.js', ['app.js', 'text/javascript; charset=utf-8']],
  ['/app.css', ['app.css', 'text/css; charset=utf-8']],
  ['/sw.js', ['sw.js', 'text/javascript; charset=utf-8']],
  ['/manifest.webmanifest', ['manifest.webmanifest', 'application/manifest+json']],
  ['/icon.png', ['icon.png', 'image/png']]
]);
const policy = "default-src 'none'; base-uri 'none'; script-src 'self'; style-src 'self'; img-src 'self' blob:; connect-src 'self'; manifest-src 'self'; worker-src 'self'; form-action 'none'; frame-ancestors 'none'";
export function createGateway({ stateDir, origin, addons, deliver = fetch }) {
  const data = new Map([...files].map(([route,[file,type]]) =>
    [route, { bytes: readFileSync(new URL('../web/' + file, import.meta.url)), type }]));
  function appearance() {
    try {
      const raw = readFileSync(new URL('../web/appearance.json', import.meta.url),'utf8');
      const value = JSON.parse(raw.replace(/^\uFEFF/,''));
      const pick = (choices, key) => choices.includes(value[key]) ? value[key] : choices[0];
      return { accent:pick(['teal','blue','violet','amber','pink'],'accent'),
        textSize:pick(['standard','compact','large'],'textSize'),
        density:pick(['regular','compact'],'density'),
        title:typeof value.title === 'string' ? value.title.trim().slice(0,48) : '' };
    } catch { return {}; }
  }
  const filepath = join(stateDir, 'webpush.json');
  let state;
  const inFlight = new Set();
  const lastSent = new Map();
  function commit(next) {
    const tmp = filepath + '.' + randomUUID() + '.tmp';
    writeFileSync(tmp, JSON.stringify(next), { mode: 0o600, flag: 'wx' });
    renameSync(tmp, filepath); state = next;
  }
  function init() {
    if (state) return;
    try { state = JSON.parse(readFileSync(filepath, 'utf8')); }
    catch (error) {
      if (error.code !== 'ENOENT') throw error;
      commit({ keys: addons.generateVAPIDKeys(), devices: {} });
    }
  }
  function revoke(id) {
    if (!addons) return;
    init();
    if (!Object.hasOwn(state.devices, id)) return;
    const devices = { ...state.devices };
    delete devices[id]; commit({ ...state, devices });
  }
  async function send(id, category) {
    const row = state.devices[id];
    if (!row || inFlight.has(id)) return false;
    inFlight.add(id);
    try {
      const sub = parseSubscription(row.subscription);
      const payload = JSON.stringify({ title: 'ChatGPT Remote', body: titles.get(category) || '通知测试' });
      const request = addons.generateRequestDetails(sub, payload, {
        TTL: 180, urgency: 'normal', vapidDetails: { subject: origin, ...state.keys }
      });
      const response = await deliver(sub.endpoint, { method: 'POST', headers: request.headers, body: request.body,
        redirect: 'error', signal: AbortSignal.timeout(8000) });
      await response.body?.cancel();
      if ([404, 410].includes(response.status) && state.devices[id] === row) revoke(id);
      return response.ok;
    } finally { inFlight.delete(id); }
  }
  return {
    serve(req, res, url) {
      const file = data.get(url.pathname);
      if (!file || req.method !== 'GET') return false;
      res.writeHead(200, { 'Content-Type': file.type, 'Content-Length': file.bytes.length,
        'Content-Security-Policy': policy, 'Referrer-Policy': 'no-referrer',
        'Cache-Control': 'no-store', 'X-Content-Type-Options': 'nosniff', 'X-Frame-Options': 'DENY' });
      res.end(file.bytes); return true;
    },
    async push(method, path, device, body) {
      if (method === 'GET' && path === '/v1/appearance') return appearance();
      if (!addons || !origin.startsWith('https:')) throw new HttpError(503, 'PUSH_DISABLED', '需要 HTTPS 和主机扩展包。');
      init();
      const id = device.id;
      if (path === '/v1/push/test' && method === 'POST') {
        if (!state.devices[id]) invalid();
        const now = Date.now();
        if ((lastSent.get(id) || 0) + 15000 > now) throw new HttpError(429, 'PUSH_LIMIT', '请稍后再试。');
        lastSent.set(id, now);
        const ok = await send(id, 'test').catch(() => false);
        if (!ok) throw new HttpError(502, 'PUSH_FAILED', '推送服务未接受通知，请检查网络或重新订阅。');
        return { accepted: true };
      }
      if (path !== '/v1/push') throw new HttpError(404, 'NOT_FOUND', '未知操作。');
      if (method === 'DELETE') revoke(id);
      else if (method === 'POST') {
        const subscription = parseSubscription(body?.subscription);
        const categories = body?.categories;
        if (!Array.isArray(categories) || !categories.length || categories.length > titles.size || !categories.every(k => titles.has(k))) invalid();
        if (Object.entries(state.devices).some(([key, row]) => key !== id && row.subscription.endpoint === subscription.endpoint))
          throw new HttpError(409, 'PUSH_IN_USE', '此浏览器已与另一设备记录绑定，请先关闭原订阅。');
        commit({ ...state, devices: { ...state.devices, [id]: { subscription, categories } } });
      } else if (method !== 'GET') invalid();
      return { publicKey: state.keys.publicKey, categories: state.devices[id]?.categories ?? [] };
    },
    notify(id, category) {
      if (!id || !addons || !titles.has(category)) return;
      try {
        init();
        if (state.devices[id]?.categories.includes(category)) void send(id, category).catch(() => {});
      } catch { console.warn('Web Push unavailable; check private state storage.'); }
    },
    revoke(id) { try { revoke(id); } catch { console.warn('Could not clean up the local Web Push subscription.'); } }
  };
}
