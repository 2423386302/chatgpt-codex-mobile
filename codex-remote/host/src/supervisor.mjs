import { EventEmitter } from 'node:events';
import { CodexRPC } from './protocol.mjs';

// Retain the HTTPS server and paired devices across a local app-server exit.
// Never retry RPCs: a mutation might have reached Codex before the disconnect.
export class CodexSupervisor extends EventEmitter {
  constructor(options, { create = () => new CodexRPC(options), retryMs = 700 } = {}) {
    super();
    this.create = create; this.retryMs = retryMs; this.failures = 0;
    this.stopped = false; this.current = null; this.timer = undefined;
  }
  get ready() { return !this.stopped && !!this.current?.ready && !this.current?.closed; }
  get closed() { return !this.ready; }
  async start() {
    if (this.stopped || this.current) throw new Error('Invalid supervisor state.');
    const child = this.create();
    this.current = child;
    for (const method of ['notification', 'request']) {
      child.on(method, msg => {
        if (this.stopped || this.current !== child) return;
        if (method === 'request' && !this.listenerCount('request')) {
          try { child.reject(msg.id); } catch {}
        } else this.emit(method, msg);
      });
    }
    try {
      await child.start();
      if (child.closed || !child.ready || this.stopped) throw new Error('Codex did not start.');
    } catch (err) {
      if (this.current === child) this.current = null;
      await child.close().catch(() => {});
      throw err;
    }
    const started = Date.now();
    child.once('closed', err => {
      if (this.stopped || this.current !== child) return;
      this.current = null;
      if (Date.now() - started > 30000) this.failures = 0;
      this.emit('closed', err);
      child.close().catch(() => {}).finally(() => this.schedule());
    });
    this.emit('ready');
  }
  schedule() {
    if (this.stopped || this.current || this.timer) return;
    const delay = Math.min(30000, this.retryMs * (2 ** Math.min(6, this.failures++)));
    this.timer = setTimeout(async () => {
      this.timer = undefined;
      if (this.stopped) return;
      try { await this.start(); }
      catch { if (!this.stopped) this.schedule(); }
    }, delay);
    this.timer.unref();
  }
  call(method, params) {
    if (!this.ready) return Promise.reject(new Error('电脑正在重新连接 Codex。请稍后下拉刷新。'));
    return this.current.call(method, params);
  }
  respond(id, result) { if (this.ready) this.current.respond(id, result); }
  reject(id, reason) { if (this.ready) this.current.reject(id, reason); }
  async close() {
    this.stopped = true;
    clearTimeout(this.timer);
    const child = this.current; this.current = null;
    if (child) await child.close();
  }
}
