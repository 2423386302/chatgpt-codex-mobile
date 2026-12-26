import test from 'node:test';
import assert from 'node:assert/strict';
import { mkdtemp, mkdir, writeFile, rm, symlink, link } from 'node:fs/promises';
import { join } from 'node:path';
import { tmpdir } from 'node:os';
import { createSkillLibrary, parseSkill } from '../src/skills.mjs';

async function fixture(t) {
  const root = await mkdtemp(join(tmpdir(), 'codex-skill-test-'));
  t.after(() => rm(root, { recursive: true, force: true }));
  return root;
}
async function skill(root, directory, body) { const path = join(root, directory); await mkdir(path, { recursive: true }); await writeFile(join(path, 'SKILL.md'), body); return join(path, 'SKILL.md'); }

test('skill metadata handles folded descriptions without executing YAML', () => {
  assert.deepEqual(parseSkill('---\nname: safe-skill\ndescription: >\n  Read only.\n  Never execute.\ncategory: Coding\n---\n# Body', 'fallback'), { name: 'safe-skill', description: 'Read only. Never execute.', category: 'Coding', insertText: '$safe-skill' });
  assert.equal(parseSkill('---\nname: "bad name; run"\n---\n', 'x').insertText, null);
});
test('library lists, categorizes, searches and reads only registered SKILL.md files', async t => {
  const root = await fixture(t);
  const content = '---\nname: explain-code\ndescription: Explain local source\n---\n# Read only\nDo not execute.';
  await skill(root, 'coding/explain', content);
  await writeFile(join(root, 'private.txt'), 'PRIVATE_SENTINEL');
  const library = createSkillLibrary({ roots: [root] });
  const list = await library.list({ query: 'source' });
  assert.equal(list.skills.length, 1); assert.deepEqual(list.categories, ['coding']);
  assert.equal(list.skills[0].relativePath, 'coding/explain/SKILL.md');
  assert.ok(!JSON.stringify(list).includes(root)); assert.ok(!JSON.stringify(list).includes('PRIVATE_SENTINEL'));
  assert.equal((await library.get(list.skills[0].id)).content, content);
  assert.equal((await library.list({ category: 'other' })).skills.length, 0);
  await assert.rejects(library.get('../private.txt'), /not found/);
  await assert.rejects(library.get('f'.repeat(64)), /not found/);
});
test('oversized files and hardlinks are excluded and limits report truncation', async t => {
  const root = await fixture(t);
  const original = await skill(root, 'first', '---\nname: first\n---\nSmall');
  await skill(root, 'large', 'X'.repeat(200));
  await mkdir(join(root, 'linked'));
  await link(original, join(root, 'linked/SKILL.md'));
  const library = createSkillLibrary({ roots: [root], maxFileBytes: 100 });
  assert.equal((await library.list()).skills.length, 0);
  assert.equal((await createSkillLibrary({ roots: [root], maxEntries: 1 }).list()).truncated, true);
  assert.throws(() => createSkillLibrary({ roots: ['relative'] }), /absolute/);
});
test('directory links cannot escape roots; replacing a registered parent is rejected', async t => {
  const root = await fixture(t); const outside = await fixture(t);
  await skill(outside, 'secret', 'OUTSIDE_SENTINEL');
  await symlink(outside, join(root, 'escape'), process.platform === 'win32' ? 'junction' : 'dir');
  const local = await skill(root, 'local', '---\nname: local\n---\nSafe');
  const library = createSkillLibrary({ roots: [root] });
  const list = await library.list(); assert.equal(list.skills.length, 1);
  await rm(join(root, 'local'), { recursive: true });
  await symlink(join(outside, 'secret'), join(root, 'local'), process.platform === 'win32' ? 'junction' : 'dir');
  await assert.rejects(library.get(list.skills[0].id), /Linked|changed|available/);
  assert.equal((await createSkillLibrary({ roots: [join(root, 'escape')] }).list()).skills.length, 0);
});
