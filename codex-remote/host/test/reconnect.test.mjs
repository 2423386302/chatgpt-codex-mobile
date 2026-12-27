import { test } from 'node:test';
import assert from 'node:assert/strict';
import { EventEmitter, once } from 'node:events';
import { setTimeout as wait } from 'node:timers/promises';
import { CodexSupervisor } from '../src/supervisor.mjs';

class Fake extends EventEmitter {
  calls = [];
  async start() { this.ready = true; }
  async close() { if (this.closed) return; this.closed = true; this.emit('closed', new Error('exit')); }
  async call(method) { this.calls.push(method); return method; }
}

test('Codex restarts after an unexpected exit without replaying actions or leaking stale events', async () => {
  const children = [];
  const svc = new CodexSupervisor({}, {retryMs:5, create:()=>{ const c = new Fake(); children.push(c); return c; }});
  let events = 0; svc.on('notification', () => events++);
  await svc.start();
  await svc.call('turn/start', {});
  const again = once(svc, 'ready', { signal:AbortSignal.timeout(2000) });
  await children[0].close();
  assert.equal(svc.ready, false);
  await assert.rejects(svc.call('turn/start', {}));
  const keepAlive = setTimeout(()=>{},2200);
  try { await again; } finally { clearTimeout(keepAlive); }
  assert.equal(svc.ready,true);
  assert.equal(children.length,2);
  assert.deepEqual(children[1].calls,[]);
  children[0].emit('notification', {});
  children[1].emit('notification', {});
  assert.equal(events, 1);
  await svc.close();
  await wait(20);
  assert.equal(children.length,2);
});

test('closing the host cancels a pending reconnect', async () => {
  let count=0;
  const svc = new CodexSupervisor({}, {retryMs:10,create:()=>{count++;return new Fake();}});
  await svc.start();
  await svc.current.close();
  await svc.close();
  await wait(40);
  assert.equal(count,1);
  assert.equal(svc.ready,false);
});
