import test from 'node:test';
import assert from 'node:assert/strict';
import { mkdtemp, rm, readFile } from 'node:fs/promises';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { randomBytes, createECDH } from 'node:crypto';
import { createGateway, parseSubscription } from '../src/gateway.mjs';
import * as addons from '../addons/index.mjs';

const endpoint = 'https://web.push.apple.com/Qr42';
const device = { id: 'fixture-1' };
const createSub = () => ({ endpoint, keys: {
  p256dh: createECDH('prime256v1').generateKeys().toString('base64url'),
  auth: randomBytes(16).toString('base64url')
}});
test('static app has a bounded public route table and no cache of private responses', async () => {
  const gateway = createGateway({ origin: 'https://example.test', stateDir: 'unused' });
  let headers;
  const res = { writeHead(code,h) { assert.equal(code,200); headers=h; }, end(bytes) { assert(bytes.length>10); } };
  for (const pathname of ['/','/app.js','/app.css','/icon.png','/manifest.webmanifest','/sw.js']) {
    assert.equal(gateway.serve({method:'GET'},res,{pathname}),true);
    assert.match(headers['Content-Security-Policy'],/frame-ancestors 'none'/);
    assert.equal(headers['Cache-Control'],'no-store');
  }
  for (const pathname of ['/v1/threads','/../main.mjs','/.state/devices.json','/v1/skills']) {
    assert.equal(gateway.serve({method:'GET'},res,{pathname}),false);
  }
  const html = await readFile(new URL('../web/index.html',import.meta.url),'utf8');
  const js = await readFile(new URL('../web/app.js',import.meta.url),'utf8');
  for (const [,id] of js.matchAll(/\$\('(\w+)'\)/g)) assert.ok(html.includes('id="'+id+'"'),id);
  assert.doesNotMatch(js,/\.innerHTML\b|eval\(/);
  assert.ok(addons.terminalQR('https://example.test/#pair=ABCD-1234-5678-9012').split('\n').length > 15);
});
test('only supported subscription formats and provider endpoints are accepted', () => {
  const sub = createSub();
  for (const endpoint of ['http://web.push.apple.com/x','https://example.com/sub','https://fcm.googleapis.com/', 'https://127.0.0.1/sub', 'https://bad.example@web.push.apple.com/x']) {
    assert.throws(() => parseSubscription({...sub,endpoint}), {code:'INVALID_SUBSCRIPTION'});
  }
  assert.equal(parseSubscription(sub).endpoint, endpoint);
  assert.throws(() => parseSubscription({...sub,keys:{...sub.keys,auth:''}}));
});
test('web push requires explicit subscription, filters categories, revokes and persists without network',async t=>{
  const stateDir = await mkdtemp(join(tmpdir(),'gateway-fixture-'));
  t.after(()=>rm(stateDir,{recursive:true,force:true}));
  const out = [];
  const config = { stateDir, origin:'https://example.test', addons, deliver: async (url,opts)=>{
    out.push({url,opts}); return new Response(null,{status:201});
  }};
  const gateway = createGateway(config);
  const sub = createSub();
  const style = await gateway.push('GET','/v1/appearance',device,{});
  assert.ok(['blue','violet','teal','amber','pink'].includes(style.accent));
  assert.deepEqual(Object.keys(style).sort(), ['accent','density','textSize','title']);
  const get = () => gateway.push('GET','/v1/push',device,{});
  assert.deepEqual((await get()).categories,[]);
  const row = {subscription:sub,categories:['completed']};
  await gateway.push('POST','/v1/push',device,row);
  await assert.rejects(gateway.push('POST','/v1/push',{id:'fixture-2'},row),{code:'PUSH_IN_USE'});
  const restored = createGateway(config);
  assert.deepEqual((await restored.push('GET','/v1/push',device,{})).categories,['completed']);
  restored.notify(device.id,'input'); assert.equal(out.length,0);
  await restored.push('POST','/v1/push/test',device,{});
  restored.notify(device.id,'completed');
  assert.equal(out.length,2);
  assert.equal(out[0].opts.redirect,'error');
  assert.equal(out[0].url,sub.endpoint);
  assert.ok(out[0].opts.body.length > 20);
  restored.revoke(device.id);
  assert.deepEqual((await restored.push('GET','/v1/push',device,{})).categories,[]);
});
