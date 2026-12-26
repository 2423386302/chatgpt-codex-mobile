import { randomBytes, createHash, timingSafeEqual, randomUUID } from 'node:crypto';
import { mkdir, readFile, writeFile, rename, chmod } from 'node:fs/promises';
import { join } from 'node:path';
import { execFileSync } from 'node:child_process';

export class HttpError extends Error {
  constructor(status, code, message) { super(message); this.status = status; this.code = code; }
}
export const hash = value => createHash('sha256').update(value).digest('hex');
const equalHash = (a, b) => a.length === b.length && timingSafeEqual(Buffer.from(a), Buffer.from(b));
export const isLoopback = host => ['127.0.0.1', 'localhost', '::1', '[::1]'].includes(host.toLowerCase());

function privateWindowsDirectory(path) {
  if (process.platform !== 'win32') return;
  // A fresh protected DACL, not an additive grant that leaves broad explicit ACEs.
  const script = `$ErrorActionPreference='Stop'; $p=$env:CODEX_REMOTE_ACL_PATH; ` +
    `$user=[Security.Principal.WindowsIdentity]::GetCurrent().User; ` +
    `$system=[Security.Principal.SecurityIdentifier]::new('S-1-5-18'); ` +
    `$acl=[Security.AccessControl.DirectorySecurity]::new(); $acl.SetOwner($user); $acl.SetAccessRuleProtection($true,$false); ` +
    `foreach($sid in @($user,$system)) { $rule=[Security.AccessControl.FileSystemAccessRule]::new($sid,'FullControl','ContainerInherit,ObjectInherit','None','Allow'); $acl.AddAccessRule($rule) }; ` +
    `[IO.Directory]::SetAccessControl($p,$acl); ` +
    `$f=[IO.Path]::Combine($p,'devices.json'); if([IO.File]::Exists($f)) { ` +
    `$fa=[Security.AccessControl.FileSecurity]::new(); $fa.SetOwner($user); $fa.SetAccessRuleProtection($true,$false); ` +
    `foreach($sid in @($user,$system)) { $fa.AddAccessRule([Security.AccessControl.FileSystemAccessRule]::new($sid,'FullControl','Allow')) }; [IO.File]::SetAccessControl($f,$fa) }`;
  try { execFileSync('powershell.exe', ['-NoProfile', '-NonInteractive', '-Command', script], { env: { ...process.env, CODEX_REMOTE_ACL_PATH: path }, windowsHide: true, stdio: 'pipe', timeout: 15_000 }); }
  catch { throw new Error('Could not restrict the state directory to the current Windows user and SYSTEM.'); }
}

export function validateNetwork({ bindHost = '127.0.0.1', port = 8787, publicOrigin, tlsCert, tlsKey }) {
  if (!!tlsCert !== !!tlsKey) throw new Error('TLS_CERT and TLS_KEY must both be supplied.');
  if (!Number.isInteger(port) || port < 1 || port > 65535) throw new Error('PORT must be 1–65535.');
  if (!isLoopback(bindHost) && !tlsCert) throw new Error('A non-loopback listener requires TLS_CERT and TLS_KEY.');
  const defaultHost = bindHost.includes(':') ? `[${bindHost.replace(/^\[|\]$/g, '')}]` : bindHost;
  const url = new URL(publicOrigin || `${tlsCert ? 'https' : 'http'}://${defaultHost}:${port}`);
  if (!['http:', 'https:'].includes(url.protocol) || url.username || url.password || url.pathname !== '/' || url.search || url.hash) {
    throw new Error('PUBLIC_ORIGIN must be an exact HTTP(S) origin without a path, credentials, query or fragment.');
  }
  if (url.protocol !== 'https:' && !isLoopback(url.hostname)) throw new Error('A remote PUBLIC_ORIGIN requires HTTPS.');
  return { bindHost, port, publicOrigin: url.origin, allowedHost: url.host.toLowerCase(), tlsCert, tlsKey };
}

export class PairingCode {
  constructor({ ttlMs = 600_000, now = Date.now } = {}) {
    this.now = now; this.expiresAt = now() + ttlMs; this.used = false;
    this.code = randomBytes(8).toString('hex').toUpperCase().match(/.{4}/g).join('-');
    this.digest = hash(this.code.replaceAll('-', ''));
  }
  consume(code) {
    const normalized = typeof code === 'string' ? code.replace(/[\s-]/g, '').toUpperCase() : '';
    if (this.used || this.now() > this.expiresAt || !equalHash(hash(normalized), this.digest)) {
      throw new HttpError(401, 'PAIRING_FAILED', 'Pairing code is invalid, expired or already used. Restart the host for a new code.');
    }
    this.used = true;
  }
}

export class DeviceStore {
  constructor(directory) { this.directory = directory; this.devices = []; this.writeQueue = Promise.resolve(); }
  async load() {
    await mkdir(this.directory, { recursive: true, mode: 0o700 });
    privateWindowsDirectory(this.directory);
    if (process.platform !== 'win32') {
      await chmod(this.directory, 0o700);
      try { await chmod(join(this.directory, 'devices.json'), 0o600); } catch (error) { if (error.code !== 'ENOENT') throw error; }
    }
    try {
      const value = JSON.parse(await readFile(join(this.directory, 'devices.json'), 'utf8'));
      if (!Array.isArray(value) || value.length > 32 || value.some(d => !d || typeof d.id !== 'string' || !/^[a-f0-9]{64}$/.test(d.tokenHash) || typeof d.name !== 'string')) throw new Error('Invalid device store');
      this.devices = value;
    } catch (error) { if (error.code !== 'ENOENT') throw new Error('Device store is unreadable; keep a backup and restore or reset it explicitly.'); }
  }
  async save() {
    const contents = JSON.stringify(this.devices, null, 2);
    const write = async () => {
      const target = join(this.directory, 'devices.json');
      const temp = join(this.directory, `devices-${randomUUID()}.tmp`);
      await writeFile(temp, contents, { mode: 0o600, flag: 'wx' });
      await rename(temp, target);
      await chmod(target, 0o600);
    };
    this.writeQueue = this.writeQueue.then(write, write);
    await this.writeQueue;
  }
  async create(name) {
    if (this.devices.length >= 32) throw new HttpError(409, 'DEVICE_LIMIT', 'The host device limit has been reached.');
    const token = randomBytes(32).toString('base64url');
    const device = { id: randomUUID(), name, tokenHash: hash(token), createdAt: new Date().toISOString() };
    this.devices.push(device);
    try { await this.save(); } catch (error) { this.devices = this.devices.filter(d => d.id !== device.id); throw error; }
    return { token, deviceId: device.id };
  }
  authenticate(header) {
    const match = /^Bearer ([A-Za-z0-9_-]{43})$/.exec(header || '');
    if (!match) throw new HttpError(401, 'UNAUTHORIZED', 'A valid paired-device token is required.');
    const digest = hash(match[1]);
    const device = this.devices.find(d => equalHash(d.tokenHash, digest));
    if (!device) throw new HttpError(401, 'UNAUTHORIZED', 'Device token is invalid or revoked.');
    return device;
  }
  async revoke(id) { this.devices = this.devices.filter(d => d.id !== id); await this.save(); }
}

export class RateLimiter {
  constructor({ now = Date.now, maxKeys = 2048 } = {}) { this.now = now; this.maxKeys = maxKeys; this.entries = new Map(); }
  check(key, limit, windowMs = 60_000) {
    const now = this.now();
    if (this.entries.size >= this.maxKeys) {
      for (const [k, v] of this.entries) if (v.until <= now) this.entries.delete(k);
      if (this.entries.size >= this.maxKeys && !this.entries.has(key)) throw new HttpError(429, 'RATE_LIMITED', 'Try again later.');
    }
    let bucket = this.entries.get(key);
    if (!bucket || bucket.until <= now) { bucket = { count: 0, until: now + windowMs }; this.entries.set(key, bucket); }
    if (++bucket.count > limit) throw new HttpError(429, 'RATE_LIMITED', 'Too many requests. Try again in one minute.');
  }
}

// Only public conversation items are forwarded. Never expose raw reasoning or credentials.
export function sanitize(value, depth = 0) {
  if (depth > 30) return '[maximum nesting reached]';
  if (typeof value === 'string') return value.length > 131072 ? value.slice(0, 131072) + '\n[output truncated]' : value;
  if (!value || typeof value !== 'object') return value;
  if (Array.isArray(value)) return value.slice(0, 2000).map(v => sanitize(v, depth + 1)).filter(v => v !== undefined);
  if (value.type === 'reasoning') return undefined;
  const output = {};
  for (const [key, child] of Object.entries(value)) {
    if (['__proto__', 'prototype', 'constructor', 'accessToken', 'refreshToken', 'idToken', 'apiKey', 'authorization', 'baseInstructions', 'developerInstructions'].includes(key)) continue;
    const result = sanitize(child, depth + 1);
    if (result !== undefined) output[key] = result;
  }
  return output;
}
