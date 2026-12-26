'use strict';
(() => {
  const $ = id => document.getElementById(id); let guide = null;
  for (const [id, title] of Object.entries(ConnectionGuide.providers)) $('mode').append(new Option(title, id));
  function generate() {
    try {
      guide = ConnectionGuide.buildGuide(Object.fromEntries(['mode', 'origin', 'port', 'tunnel', 'frpServer', 'frpPort'].map(id => [id, $(id).value])));
      $('error').textContent = ''; $('title').textContent = guide.title; $('commands').textContent = guide.commands; $('config').textContent = guide.config;
      $('config-title').textContent = guide.configName || '此方式没有配置文件模板'; $('copy-config').disabled = !guide.config;
      $('notes').replaceChildren(...guide.notes.map(text => { const li = document.createElement('li'); li.textContent = text; return li; }));
      $('docs').hidden = !guide.documentation; $('docs').href = guide.documentation || '#'; $('status').textContent = '已生成本地文本；没有执行命令或发送网络请求。';
    } catch (error) { guide = null; $('error').textContent = error.message; $('commands').textContent = ''; $('config').textContent = ''; }
  }
  async function copy(value) {
    try { await navigator.clipboard.writeText(value); $('status').textContent = '已复制。请检查内容后自行执行。'; }
    catch { const area = document.createElement('textarea'); area.value = value; document.body.append(area); area.select(); const ok = document.execCommand('copy'); area.remove(); $('status').textContent = ok ? '已复制。' : '请选中文本后按 Ctrl+C。'; }
  }
  $('generate').addEventListener('click', generate);
  $('copy-commands').addEventListener('click', () => { if (guide) copy(guide.commands); });
  $('copy-config').addEventListener('click', () => { if (guide?.config) copy(guide.config); });
  generate();
})();
