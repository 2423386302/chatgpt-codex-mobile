import { EventEmitter } from 'node:events';
import { spawn, execFileSync } from 'node:child_process';
import { existsSync } from 'node:fs';
import { delimiter, dirname, extname, join, resolve } from 'node:path';

export function findCodex(command = process.env.CODEX_COMMAND) {
  const candidates = [];
  if (command) candidates.push(command);
  else if (process.platform === 'win32') {
    try { candidates.push(...execFileSync('where.exe', ['codex'], { encoding: 'utf8', windowsHide: true }).trim().split(/\r?\n/)); } catch {}
  } else {
    for (const path of (process.env.PATH || '').split(delimiter)) candidates.push(join(path, 'codex'));
  }
  for (const item of candidates) {
    if (!existsSync(item)) continue;
    const file = resolve(item);
    if (extname(file).toLowerCase() === '.cmd') {
      const js = join(dirname(file), 'node_modules', '@openai', 'codex', 'bin', 'codex.js');
      if (existsSync(js)) return { command: process.execPath, prefix: [js] };
      continue;
    }
    return extname(file).toLowerCase() === '.js' ? { command: process.execPath, prefix: [file] } : { command: file, prefix: [] };
  }
  throw new Error('Codex was not found. Install Codex or set CODEX_COMMAND to codex.exe / codex.js.');
}

export class CodexRPC extends EventEmitter {
  constructor({ command, args, env, timeoutMs = 30_000, maxLineBytes = 16 * 1024 * 1024 } = {}) {
    super(); this.command = command; this.args = args; this.env = env;
    this.timeoutMs = timeoutMs; this.maxLineBytes = maxLineBytes;
    this.pending = new Map(); this.nextId = 1; this.buffer = ''; this.closed = false; this.ready = false;
  }
  async start() {
    this.child = spawn(this.command, this.args, { env: this.env || process.env, windowsHide: true, shell: false, stdio: ['pipe', 'pipe', 'pipe'] });
    this.child.stdout.setEncoding('utf8');
    this.child.stdout.on('data', chunk => this.consume(chunk));
    // Drain stderr without logging possibly sensitive provider information.
    this.child.stderr.on('data', () => {});
    this.child.once('error', () => this.fail(new Error('Unable to start the Codex app-server.')));
    this.child.once('exit', () => this.fail(new Error('Codex app-server disconnected. Restart the host and refresh history.')));
    this.child.stdin.on('error', () => this.fail(new Error('Codex app-server input disconnected.')));
    await this.call('initialize', {
      clientInfo: { name: 'codex_remote', title: 'Codex Remote', version: '0.1.0' },
      capabilities: { experimentalApi: true, requestAttestation: false }
    });
    this.send({ method: 'initialized' }); this.ready = true;
  }
  send(message) {
    if (this.closed || !this.child || this.child.stdin.destroyed) throw new Error('Codex app-server is unavailable.');
    const line = JSON.stringify(message) + '\n';
    if (Buffer.byteLength(line) > this.maxLineBytes) throw new Error('RPC message is too large.');
    this.child.stdin.write(line);
  }
  call(method, params) {
    if (this.pending.size >= 64) return Promise.reject(new Error('Too many concurrent Codex requests.'));
    const id = this.nextId++;
    return new Promise((resolve, reject) => {
      const timeout = setTimeout(() => { this.pending.delete(id); reject(new Error('Codex request timed out. Refresh history before retrying a mutation.')); }, this.timeoutMs);
      timeout.unref();
      this.pending.set(id, { resolve, reject, timeout });
      try { this.send({ id, method, params }); } catch (error) { clearTimeout(timeout); this.pending.delete(id); reject(error); }
    });
  }
  respond(id, result) { this.send({ id, result }); }
  reject(id, message = 'This remote client does not support this request.') { this.send({ id, error: { code: -32601, message } }); }
  consume(chunk) {
    if (this.closed) return;
    this.buffer += chunk;
    for (;;) {
      const newline = this.buffer.indexOf('\n');
      if (newline < 0) {
        if (Buffer.byteLength(this.buffer) > this.maxLineBytes) { this.fail(new Error('Codex output exceeded the frame limit.')); this.child?.kill(); }
        break;
      }
      const line = this.buffer.slice(0, newline); this.buffer = this.buffer.slice(newline + 1);
      if (Buffer.byteLength(line) > this.maxLineBytes) { this.fail(new Error('Codex output exceeded the frame limit.')); this.child?.kill(); return; }
      if (!line.trim()) continue;
      let message;
      try { message = JSON.parse(line); } catch { this.fail(new Error('Codex returned invalid protocol data.')); this.child?.kill(); return; }
      if (!message || typeof message !== 'object') continue;
      if (typeof message.method === 'string') {
        if (Object.hasOwn(message, 'id') && this.listenerCount('request') === 0) this.reject(message.id);
        else this.emit(Object.hasOwn(message, 'id') ? 'request' : 'notification', message);
      } else if (Object.hasOwn(message, 'id')) {
        const pending = this.pending.get(message.id); if (!pending) continue;
        this.pending.delete(message.id); clearTimeout(pending.timeout);
        if (message.error) {
          const error = new Error(typeof message.error.message === 'string' ? message.error.message.slice(0, 1200) : 'Codex request failed.');
          error.rpcCode = message.error.code; pending.reject(error);
        } else pending.resolve(message.result);
      }
    }
  }
  fail(error) {
    if (this.closed) return; this.closed = true; this.ready = false; this.buffer = '';
    for (const pending of this.pending.values()) { clearTimeout(pending.timeout); pending.reject(error); }
    this.pending.clear(); this.emit('closed', error);
  }
  async close() {
    this.fail(new Error('Host is stopping.'));
    if (!this.child || this.child.exitCode !== null) return;
    this.child.stdin.end();
    await new Promise(resolve => {
      const timer = setTimeout(() => { this.child.kill(); resolve(); }, 1500); timer.unref();
      this.child.once('exit', () => { clearTimeout(timer); resolve(); });
    });
  }
}
