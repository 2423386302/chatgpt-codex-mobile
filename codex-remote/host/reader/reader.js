'use strict';
(() => {
  const $ = id => document.getElementById(id);
  const MAX_BYTES = 128 * 1024, MAX_SKILLS = 500, favoriteKey = 'local-skill-reader.favorites.v1';
  let skills = [], current = null, generation = 0, favorites = new Set();
  try { favorites = new Set(JSON.parse(localStorage.getItem(favoriteKey) || '[]')); } catch {}
  function metadata(text, fallback) {
    const result = { name: fallback, description: '', category: '' };
    const front = /^\uFEFF?---\r?\n([\s\S]*?)\r?\n---(?:\r?\n|$)/.exec(text);
    if (front) {
      const lines = front[1].split(/\r?\n/);
      for (let i = 0; i < lines.length; i++) {
        const match = /^(name|description|category):\s*(.*)$/.exec(lines[i]); if (!match) continue;
        let value = match[2];
        if (/^[>|][-+]?\s*$/.test(value)) { const parts = []; while (i + 1 < lines.length && /^(\s+\S|\s*$)/.test(lines[i + 1])) parts.push(lines[++i].trim()); value = parts.join(' '); }
        result[match[1]] = value.trim().replace(/^(['"])(.*)\1$/, '$2').slice(0, 2000);
      }
    }
    return result;
  }
  function saveFavorites() { try { localStorage.setItem(favoriteKey, JSON.stringify([...favorites])); } catch {} }
  function categories() {
    const previous = $('category').value; $('category').replaceChildren(new Option('全部分类', ''));
    for (const value of [...new Set(skills.map(skill => skill.category))].sort()) $('category').append(new Option(value, value));
    if ([...$('category').options].some(option => option.value === previous)) $('category').value = previous;
  }
  function render() {
    const query = $('search').value.trim().toLocaleLowerCase(), category = $('category').value;
    const visible = skills.filter(skill => (!category || skill.category === category) && (!$('favorite-only').checked || favorites.has(skill.id)) && (!query || `${skill.name}\n${skill.description}\n${skill.path}\n${skill.content}`.toLocaleLowerCase().includes(query)));
    $('list').replaceChildren();
    for (const skill of visible) {
      const button = document.createElement('button'); button.className = 'skill' + (current?.id === skill.id ? ' active' : '');
      const name = document.createElement('strong'); name.textContent = `${favorites.has(skill.id) ? '★ ' : ''}${skill.name}`;
      const summary = document.createElement('small'); summary.textContent = skill.description.slice(0, 140) || skill.category;
      button.append(name, summary); button.addEventListener('click', () => select(skill)); $('list').append(button);
    }
    $('status').textContent = `已读取 ${skills.length} 个技能，当前显示 ${visible.length} 个。内容只在本页内存中。`;
  }
  function select(skill) {
    current = skill; $('empty').hidden = true; $('detail').hidden = false;
    $('title').textContent = skill.name; $('description').textContent = skill.description; $('path').textContent = skill.path;
    $('source').textContent = `${skill.category} · 本地文件`; $('content').textContent = skill.content;
    $('favorite').textContent = favorites.has(skill.id) ? '★ 已收藏' : '☆ 收藏';
    $('insert').disabled = !/^[A-Za-z0-9][A-Za-z0-9_.-]{0,127}$/.test(skill.name); render();
  }
  async function load(files) {
    const token = ++generation; let skipped = 0; const next = [];
    $('status').textContent = '正在读取你选择的本地文件…';
    for (const file of Array.from(files)) {
      if (file.name !== 'SKILL.md') continue;
      if (file.size > MAX_BYTES || next.length >= MAX_SKILLS) { skipped++; continue; }
      try {
        const content = await file.text(); if (token !== generation) return;
        const path = file.webkitRelativePath || file.name; const parts = path.split('/');
        const info = metadata(content, parts.at(-2) || 'skill');
        next.push({ ...info, category: info.category || (parts.length > 2 ? parts[1] : '未分类'), id: `${path}\u0000${info.name}`, path, content });
      } catch { skipped++; }
    }
    if (token !== generation) return;
    skills = next.sort((a, b) => a.name.localeCompare(b.name)); current = null; categories(); $('empty').hidden = false; $('detail').hidden = true; $('content').textContent = ''; render();
    if (skipped) $('status').textContent += ` ${skipped} 个文件因大小、数量或读取失败被跳过。`;
  }
  async function copy(text) {
    try { await navigator.clipboard.writeText(text); $('status').textContent = '已复制到剪贴板，没有执行或发送。'; }
    catch {
      const area = document.createElement('textarea'); area.value = text; document.body.append(area); area.select();
      const copied = document.execCommand('copy'); area.remove(); $('status').textContent = copied ? '已复制到剪贴板。' : '浏览器不允许自动复制，请选中文本后按 Ctrl+C。';
    }
  }
  $('files').addEventListener('change', event => { load(event.target.files); event.target.value = ''; });
  $('folder').addEventListener('change', event => { load(event.target.files); event.target.value = ''; });
  for (const id of ['search', 'category', 'favorite-only']) $(id).addEventListener('input', render);
  $('favorite').addEventListener('click', () => { if (!current) return; if (favorites.has(current.id)) favorites.delete(current.id); else favorites.add(current.id); saveFavorites(); select(current); });
  $('copy').addEventListener('click', () => { if (current) copy(current.content); });
  $('insert').addEventListener('click', () => { if (current && /^[A-Za-z0-9][A-Za-z0-9_.-]{0,127}$/.test(current.name)) copy(`$${current.name}`); });
  $('clear').addEventListener('click', () => { ++generation; skills = []; current = null; $('content').textContent = ''; $('detail').hidden = true; $('empty').hidden = false; categories(); render(); });
})();
