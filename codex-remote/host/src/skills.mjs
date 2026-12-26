import { open, lstat, realpath, opendir } from 'node:fs/promises';
import { constants } from 'node:fs';
import { homedir } from 'node:os';
import { createHash } from 'node:crypto';
import { isAbsolute, join, relative, resolve, sep } from 'node:path';

export class SkillError extends Error {
  constructor(status, code, message) { super(message); this.status = status; this.code = code; }
}
const normalized = path => process.platform === 'win32' ? resolve(path).toLowerCase() : resolve(path);
const inside = (root, path) => { const rel = relative(root, path); return rel !== '' && !rel.startsWith(`..${sep}`) && rel !== '..' && !isAbsolute(rel); };
const scalar = value => value.trim().replace(/^(['"])(.*)\1$/, '$2').slice(0, 2000);
export function parseSkill(content, fallbackName) {
  const fields = {};
  const match = /^\uFEFF?---\r?\n([\s\S]*?)\r?\n---(?:\r?\n|$)/.exec(content);
  if (match) {
    const lines = match[1].split(/\r?\n/);
    for (let i = 0; i < lines.length; i++) {
      const pair = /^(name|description|category):\s*(.*)$/.exec(lines[i]);
      if (!pair) continue;
      if (/^[>|][-+]?\s*$/.test(pair[2])) {
        const block = [];
        while (i + 1 < lines.length && /^(\s+\S|\s*$)/.test(lines[i + 1])) block.push(lines[++i].trim());
        fields[pair[1]] = block.join(' ').trim().slice(0, 2000);
      } else fields[pair[1]] = scalar(pair[2]);
    }
  }
  const name = fields.name || fallbackName;
  return { name: name.slice(0, 160), description: fields.description || '', category: fields.category?.slice(0, 80),
    insertText: /^[A-Za-z0-9][A-Za-z0-9_.-]{0,127}$/.test(name) ? `$${name}` : null };
}

export function createSkillLibrary({ roots = [join(homedir(), '.codex', 'skills'), join(homedir(), '.agents', 'skills')],
  maxDepth = 6, maxEntries = 5000, maxSkills = 1000, maxFileBytes = 128 * 1024 } = {}) {
  if (!Array.isArray(roots) || roots.length > 16 || roots.some(root => typeof root !== 'string' || !isAbsolute(root))) throw new SkillError(400, 'INVALID_SKILL_ROOTS', 'Skill roots must be trusted absolute directories.');
  for (const value of [maxDepth, maxEntries, maxSkills, maxFileBytes]) if (!Number.isInteger(value) || value < 1) throw new SkillError(400, 'INVALID_SKILL_LIMIT', 'Skill limits must be positive integers.');
  const trusted = [...new Set(roots.map(root => resolve(root)))];
  let registry = new Map();

  async function regularPath(path, directory = false) {
    const stat = await lstat(path);
    if (stat.isSymbolicLink() || (directory ? !stat.isDirectory() : !stat.isFile()) || normalized(await realpath(path)) !== normalized(path)) throw new SkillError(404, 'SKILL_UNAVAILABLE', 'Linked or non-regular skill paths are not allowed.');
    return stat;
  }
  async function readSkill(root, path) {
    if (!inside(root, path) || !path.endsWith(`${sep}SKILL.md`)) throw new SkillError(404, 'SKILL_NOT_FOUND', 'Skill was not found.');
    await regularPath(root, true);
    const before = await regularPath(path);
    if (before.size > maxFileBytes || before.nlink > 1) throw new SkillError(413, 'SKILL_TOO_LARGE', 'Skill is too large or hard-linked.');
    const handle = await open(path, constants.O_RDONLY | (constants.O_NOFOLLOW || 0));
    try {
      const actual = await handle.stat();
      if (!actual.isFile() || actual.ino !== before.ino || actual.dev !== before.dev || actual.nlink > 1 || actual.size > maxFileBytes) throw new SkillError(404, 'SKILL_CHANGED', 'Skill changed during reading.');
      const bytes = Buffer.alloc(maxFileBytes + 1);
      let bytesRead = 0;
      while (bytesRead < bytes.length) {
        const part = await handle.read(bytes, bytesRead, bytes.length - bytesRead, bytesRead);
        if (part.bytesRead === 0) break;
        bytesRead += part.bytesRead;
      }
      if (bytesRead > maxFileBytes) throw new SkillError(413, 'SKILL_TOO_LARGE', 'Skill exceeds the reading limit.');
      const after = await regularPath(path);
      if (after.ino !== actual.ino || after.dev !== actual.dev || after.size !== actual.size || after.mtimeMs !== actual.mtimeMs) throw new SkillError(409, 'SKILL_CHANGED', 'Skill changed during reading. Retry.');
      return bytes.subarray(0, bytesRead).toString('utf8');
    } finally { await handle.close(); }
  }
  function summary(root, path, content, index) {
    const rel = relative(root, path).split(sep).join('/');
    const parts = rel.split('/');
    const metadata = parseSkill(content, parts.at(-2) || 'skill');
    return { id: createHash('sha256').update(`${normalized(root)}\0${rel}`).digest('hex'),
      ...metadata, category: metadata.category || (parts.length > 2 ? parts[0] : '未分类'),
      source: normalized(root) === normalized(join(homedir(), '.codex', 'skills')) ? 'Codex' : normalized(root) === normalized(join(homedir(), '.agents', 'skills')) ? 'Agents' : `自定义 ${index + 1}`,
      relativePath: rel };
  }
  async function scan() {
    const found = new Map(); let entries = 0; let truncated = false;
    for (const [index, root] of trusted.entries()) {
      const queue = [{ path: root, depth: 0 }];
      while (queue.length) {
        if (entries >= maxEntries || found.size >= maxSkills) { truncated = true; break; }
        const current = queue.shift();
        try { await regularPath(current.path, true); } catch { continue; }
        let directory;
        try { directory = await opendir(current.path); } catch { continue; }
        for await (const child of directory) {
          if (++entries > maxEntries || found.size >= maxSkills) { truncated = true; break; }
          if (child.isSymbolicLink() || ['.git', 'node_modules', '.state', '.backups'].includes(child.name)) continue;
          const path = join(current.path, child.name);
          if (!inside(root, path)) continue;
          if (child.isDirectory()) { if (current.depth < maxDepth) queue.push({ path, depth: current.depth + 1 }); else truncated = true; }
          else if (child.isFile() && child.name === 'SKILL.md') {
            try { const item = summary(root, path, await readSkill(root, path), index); found.set(item.id, { item, root, path, index }); } catch { /* Unreadable/linked/oversized files never enter the library. */ }
          }
        }
      }
      if (entries >= maxEntries || found.size >= maxSkills) break;
    }
    registry = found;
    return { skills: [...found.values()].map(entry => entry.item).sort((a, b) => a.name.localeCompare(b.name)), truncated };
  }
  return {
    async list({ query = '', category = '' } = {}) {
      if (typeof query !== 'string' || query.length > 200 || typeof category !== 'string' || category.length > 80) throw new SkillError(400, 'INVALID_SKILL_QUERY', 'Skill search parameters are too long.');
      const result = await scan();
      const categories = [...new Set(result.skills.map(skill => skill.category))].sort();
      const needle = query.toLocaleLowerCase();
      return { skills: result.skills.filter(skill => (!category || skill.category === category) && (!needle || `${skill.name}\n${skill.description}\n${skill.relativePath}`.toLocaleLowerCase().includes(needle))), categories, truncated: result.truncated };
    },
    async get(id) {
      if (typeof id !== 'string' || !/^[a-f0-9]{64}$/.test(id)) throw new SkillError(404, 'SKILL_NOT_FOUND', 'Skill was not found.');
      if (!registry.has(id)) await scan();
      const record = registry.get(id);
      if (!record) throw new SkillError(404, 'SKILL_NOT_FOUND', 'Skill was not found.');
      try { const content = await readSkill(record.root, record.path); return { ...summary(record.root, record.path, content, record.index), content }; }
      catch (error) { if (error instanceof SkillError) throw error; throw new SkillError(404, 'SKILL_UNAVAILABLE', 'Skill is no longer available.'); }
    }
  };
}
