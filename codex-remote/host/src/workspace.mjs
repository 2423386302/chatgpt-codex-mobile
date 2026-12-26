import { constants } from 'node:fs';
import { lstat, realpath, readdir, open, mkdir, mkdtemp, writeFile, rm } from 'node:fs/promises';
import { basename, dirname, extname, isAbsolute, join, relative, resolve, sep } from 'node:path';
import { randomBytes } from 'node:crypto';
import { HttpError } from './security.mjs';

export const FILE_LIMITS = Object.freeze({ maxPreviewBytes: 256 * 1024, maxDownloadBytes: 16 * 1024 * 1024, maxImageBytes: 8 * 1024 * 1024, maxTextAttachmentBytes: 64 * 1024 });
const forbiddenExtensions = new Set(['.pem', '.key', '.p12', '.pfx', '.jks', '.keystore', '.mobileprovision', '.kdbx', '.db', '.sqlite', '.sqlite3', '.bak']);
export function allowedName(name) {
  return typeof name === 'string' && name.length > 0 && name.length <= 240 && !name.startsWith('.') && !/[<>:"|?*\\/\x00-\x1f\x7f]/.test(name)
    && !/[. ]$/.test(name) && !/^(?:con|prn|aux|nul|com\d|lpt\d)(?:\.|$)/i.test(name)
    && !/(?:^|[-_.])(?:secret|secrets|credential|credentials|password|passwords|token|tokens|auth)(?:[-_.]|$)/i.test(name)
    && !['node_modules', '$recycle.bin', 'system volume information', 'id_rsa', 'id_ed25519'].includes(name.toLowerCase())
    && !forbiddenExtensions.has(extname(name).toLowerCase());
}
function inside(root, target) { const part = relative(root, target); return part === '' || (!part.startsWith(`..${sep}`) && part !== '..' && !isAbsolute(part)); }
function imageMime(bytes) {
  if (bytes.length >= 8 && bytes.subarray(0, 8).equals(Buffer.from([137,80,78,71,13,10,26,10]))) return 'image/png';
  if (bytes.length >= 3 && bytes[0] === 255 && bytes[1] === 216 && bytes[2] === 255) return 'image/jpeg';
  if (bytes.length >= 6 && /^GIF8[79]a$/.test(bytes.subarray(0, 6).toString('ascii'))) return 'image/gif';
  if (bytes.length >= 12 && bytes.subarray(0, 4).toString() === 'RIFF' && bytes.subarray(8, 12).toString() === 'WEBP') return 'image/webp';
  return null;
}
function textContent(bytes) {
  if (bytes.includes(0)) return null;
  try { return new TextDecoder('utf-8', { fatal: true }).decode(bytes); } catch { return null; }
}

export class Workspace {
  constructor(root) { this.requestedRoot = root; this.root = null; }
  async init() {
    if (!this.requestedRoot) return;
    const absolute = resolve(this.requestedRoot); const stat = await lstat(absolute);
    if (!stat.isDirectory() || stat.isSymbolicLink()) throw new Error('WORKSPACE_ROOT must be a real directory, not a symbolic link or junction.');
    this.root = await realpath(absolute);
  }
  async locate(path = '', kind) {
    if (!this.root) throw new HttpError(409, 'WORKSPACE_DISABLED', 'Set WORKSPACE_ROOT on the computer to enable file browsing.');
    if (typeof path !== 'string' || path.length > 2048 || isAbsolute(path) || path.includes('\\') || path.includes(':')) throw new HttpError(400, 'INVALID_PATH', 'Use a relative workspace path.');
    const parts = path === '' ? [] : path.split('/');
    if (parts.some(part => !allowedName(part))) throw new HttpError(403, 'PATH_REJECTED', 'Hidden, sensitive, traversal and unsupported paths are blocked.');
    let target = this.root;
    try {
      for (const part of parts) {
        target = join(target, part); const stat = await lstat(target);
        if (stat.isSymbolicLink() || (!stat.isDirectory() && !stat.isFile()) || (stat.isFile() && stat.nlink > 1)) throw new HttpError(403, 'LINK_REJECTED', 'Links and special files are not shared.');
      }
      const actual = await realpath(target);
      if (!inside(this.root, actual)) throw new HttpError(403, 'PATH_REJECTED', 'File is outside the configured workspace.');
      const stat = await lstat(target);
      if (kind === 'directory' && !stat.isDirectory()) throw new HttpError(400, 'NOT_DIRECTORY', 'Select a directory.');
      if (kind === 'file' && !stat.isFile()) throw new HttpError(400, 'NOT_FILE', 'Select a regular file.');
      return { target, stat, path: parts.join('/') };
    } catch (error) {
      if (error instanceof HttpError) throw error;
      throw new HttpError(error.code === 'ENOENT' ? 404 : 403, 'FILE_UNAVAILABLE', 'File is unavailable or not readable.');
    }
  }
  async list(path = '') {
    const selected = await this.locate(path, 'directory');
    const names = await readdir(selected.target, { withFileTypes: true }); const entries = [];
    for (const entry of names.slice(0, 2000)) {
      if (!allowedName(entry.name) || entry.isSymbolicLink() || (!entry.isFile() && !entry.isDirectory())) continue;
      try {
        const childPath = [selected.path, entry.name].filter(Boolean).join('/');
        const child = await this.locate(childPath);
        entries.push({ name: entry.name, path: childPath, type: child.stat.isDirectory() ? 'directory' : 'file', size: child.stat.isFile() ? child.stat.size : 0 });
      } catch {}
      if (entries.length >= 500) break;
    }
    entries.sort((a,b) => (a.type === b.type ? a.name.localeCompare(b.name) : a.type === 'directory' ? -1 : 1));
    return { path: selected.path, name: selected.path ? basename(selected.target) : basename(this.root), entries, truncated: names.length > 500, limits: FILE_LIMITS };
  }
  async read(path, limit, truncate = false) {
    const selected = await this.locate(path, 'file');
    if (!truncate && selected.stat.size > limit) throw new HttpError(413, 'FILE_TOO_LARGE', 'File exceeds the transfer size limit.');
    let handle;
    try {
      handle = await open(selected.target, constants.O_RDONLY | (constants.O_NOFOLLOW || 0));
      const opened = await handle.stat(); const checked = await this.locate(path, 'file');
      if (opened.ino !== checked.stat.ino || opened.dev !== checked.stat.dev || opened.nlink > 1) throw new HttpError(403, 'FILE_CHANGED', 'File changed while opening; refresh and try again.');
      const data = Buffer.alloc(Math.min(opened.size, limit) + 1);
      const { bytesRead } = await handle.read(data, 0, data.length, 0);
      if (!truncate && bytesRead > limit) throw new HttpError(413, 'FILE_TOO_LARGE', 'File grew beyond the transfer limit.');
      return { data: data.subarray(0, Math.min(bytesRead, limit)), size: opened.size, truncated: opened.size > limit || bytesRead > limit, name: basename(path), path };
    } catch (error) {
      if (error instanceof HttpError) throw error;
      throw new HttpError(403, 'FILE_UNAVAILABLE', 'File cannot be read.');
    } finally { await handle?.close(); }
  }
  async preview(path) {
    const first = await this.read(path, FILE_LIMITS.maxPreviewBytes, true); const mime = imageMime(first.data);
    if (mime && first.size <= FILE_LIMITS.maxImageBytes) {
      const image = await this.read(path, FILE_LIMITS.maxImageBytes);
      return { path, name: image.name, size: image.size, mime, kind: 'image', base64: image.data.toString('base64'), truncated: false };
    }
    let text = textContent(first.data);
    // A truncated UTF-8 code point is not a binary-file signal.
    if (text === null && first.truncated) for (let trim = 1; trim <= 3 && text === null; trim++) text = textContent(first.data.subarray(0, -trim));
    return { path, name: first.name, size: first.size, mime: text !== null ? 'text/plain; charset=utf-8' : mime || 'application/octet-stream', kind: text !== null ? 'text' : 'binary', ...(text !== null ? { text } : {}), truncated: first.truncated };
  }
  async download(path) { const file = await this.read(path, FILE_LIMITS.maxDownloadBytes); return { ...file, mime: imageMime(file.data) || 'application/octet-stream' }; }
}

export class AttachmentStore {
  constructor(stateDir) { this.stateDir = resolve(stateDir); this.items = new Map(); this.directory = null; }
  async init() { await mkdir(this.stateDir, { recursive: true, mode: 0o700 }); this.directory = await mkdtemp(join(this.stateDir, 'uploads-')); }
  async upload(deviceId, body) {
    if (!body || typeof body !== 'object' || Object.keys(body).some(k => !['name','mime','base64'].includes(k)) || !allowedName(body.name) || typeof body.mime !== 'string' || typeof body.base64 !== 'string' || body.base64.length > 12 * 1024 * 1024 || body.base64.length % 4 || /[^A-Za-z0-9+/=]/.test(body.base64)) throw new HttpError(400, 'INVALID_ATTACHMENT', 'Attachment metadata or base64 data is invalid.');
    const data = Buffer.from(body.base64, 'base64'); const mime = imageMime(data);
    if (data.toString('base64') !== body.base64) throw new HttpError(400, 'INVALID_ATTACHMENT', 'Attachment base64 must use canonical encoding.');
    const text = mime ? null : textContent(data);
    if (!data.length || (mime ? data.length > FILE_LIMITS.maxImageBytes : data.length > FILE_LIMITS.maxTextAttachmentBytes || text === null)) throw new HttpError(413, 'ATTACHMENT_LIMIT', 'Use PNG, JPEG, GIF or WebP up to 8 MiB, or UTF-8 text up to 64 KiB.');
    if (body.mime.startsWith('image/') && !mime) throw new HttpError(400, 'INVALID_IMAGE', 'Image data does not match a supported raster format.');
    const all = [...this.items.values()];
    if (all.length >= 128 || all.reduce((n,v) => n + v.size, 0) + data.length > 64 * 1024 * 1024 || all.filter(v => v.deviceId === deviceId).reduce((n,v) => n + v.size,0) + data.length > 32 * 1024 * 1024) throw new HttpError(413, 'ATTACHMENT_QUOTA', 'Temporary attachment quota reached; restart the host after completing current tasks.');
    const id = randomBytes(18).toString('base64url'); const file = join(this.directory, id);
    if (mime) await writeFile(file, data, { flag: 'wx', mode: 0o600 });
    const item = { id, deviceId, name: body.name, mime: mime || 'text/plain', size: data.length, kind: mime ? 'image' : 'text', file, text };
    this.items.set(id, item);
    return { id, name: item.name, mime: item.mime, size: item.size, kind: item.kind };
  }
  inputs(deviceId, ids = []) {
    if (!Array.isArray(ids) || ids.length > 8 || new Set(ids).size !== ids.length) throw new HttpError(400, 'INVALID_ATTACHMENTS', 'Select up to eight distinct attachments.');
    return ids.map(id => {
      const item = this.items.get(id);
      if (!item || item.deviceId !== deviceId) throw new HttpError(404, 'ATTACHMENT_GONE', 'Attachment is missing, expired or belongs to another device.');
      return item.kind === 'image' ? { type: 'localImage', path: item.file } : { type: 'text', text: `\n[Attached file: ${item.name}]\n${item.text}\n[End attachment]`, text_elements: [] };
    });
  }
  async revoke(deviceId) { for (const [id,item] of this.items) if (item.deviceId === deviceId) { if (item.kind === 'image') await rm(item.file, { force: true }); this.items.delete(id); } }
  async close() {
    this.items.clear();
    if (this.directory && dirname(resolve(this.directory)) === this.stateDir && basename(this.directory).startsWith('uploads-')) await rm(this.directory, { recursive: true, force: true });
  }
}
