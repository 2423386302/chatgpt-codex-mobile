'use strict';
const $ = id => document.getElementById(id);
let toastTimer;
function notice(text) {
  $('toast').textContent = String(text); $('toast').hidden = false;
  clearTimeout(toastTimer); toastTimer = setTimeout(() => $('toast').hidden = true, 5200);
}
function run(fn) { return async event => {
  const el = event.currentTarget;
  if (el.dataset.busy) return;
  el.dataset.busy = 'yes';
  try { await fn(event); } catch (err) { notice(err.message); }
  finally { delete el.dataset.busy; }
}; }
function ui(tag, text, cls) {
  const e = document.createElement(tag);
  if (text != null) e.textContent = text;
  if (cls) e.className = cls;
  return e;
}
function btn(label, fn, cls) { const x = ui('button', label, cls); x.onclick = run(fn); return x; }
const authKey = 'remote-device-v2';
let token = sessionStorage.getItem(authKey) || localStorage.getItem(authKey);
const fragment = location.hash.slice(1);
if (fragment) history.replaceState(null,'','/');
if (/^pair=[A-F0-9]{4}(-[A-F0-9]{4}){3}$/.test(fragment)) $('code').value = fragment.slice(5);
const dark = matchMedia('(prefers-color-scheme: dark)');
$('theme').value = localStorage.getItem('remote-theme') || 'auto';
function theme() {
  const value = $('theme').value;
  document.documentElement.dataset.theme = value === 'auto' ? (dark.matches ? 'dark' : 'light') : value;
}
let hostAccent = 'teal';
$('color').value = localStorage.getItem('remote-accent') || 'host';
function setAccent() {
  document.documentElement.dataset.accent = $('color').value === 'host' ? hostAccent : $('color').value;
}
$('color').onchange = () => { localStorage.setItem('remote-accent', $('color').value); setAccent(); };
setAccent();
theme(); dark.addEventListener('change',theme);
$('theme').onchange = () => { localStorage.setItem('remote-theme',$('theme').value); theme(); };
function forget() {
  localStorage.removeItem(authKey); sessionStorage.removeItem(authKey); token = null; location.replace('/');
}
async function api(path, method='GET', body, binary=false) {
  const headers = {};
  if (token && path !== '/pair') headers.Authorization = 'Bearer ' + token;
  if (body) headers['Content-Type'] = 'application/json';
  const res = await fetch('/v1' + path, { method, headers, body: body ? JSON.stringify(body) : undefined,
    cache:'no-store', credentials:'omit', redirect:'error', mode:'same-origin', signal:AbortSignal.timeout(40000) });
  if (res.status === 401 && token) forget();
  if (binary && res.ok && res.headers.get('content-disposition')?.startsWith('attachment')) return res.blob();
  const json = await res.json();
  if (!res.ok) {
    if (json.error?.code === 'TAKEOVER_REQUIRED') control(false);
    throw Object.assign(new Error(json.error?.message || '连接失败'),{code:json.error?.code});
  }
  return json;
}
function page(section) {
  for (const id of ['pane','shelf','prefs']) $(id).hidden = id !== section;
  for (const id of ['home','files','skills','settings']) $(id).setAttribute('aria-current',String(id===section || (id==='home' && section==='pane') || (id==='settings' && section==='prefs')));
}
let selected = '', current = '', cursor = 0, next, older, lastRequests = '', taking = false;
let draining = true;
let chatEpoch = 0, readEpoch = 0, listEpoch = 0, shelfEpoch = 0, threads = [], polls = 0, lastMessage;
const drafts = new Map();
function control(active) {
  taking = active;
  $('take').hidden = taking; $('send').disabled = !taking;
  $('stop').hidden = !current || !taking; $('upload').disabled = !taking;
}
function threadPath(id = selected) { return '/threads/' + encodeURIComponent(id); }
function renderList() {
  const q = $('search').value.toLowerCase();
  $('list').replaceChildren();
  for (const thread of threads) {
    const title = thread.name || thread.preview?.slice(0,80) || '未命名会话';
    if (!(title + ' ' + (thread.cwd || '')).toLowerCase().includes(q)) continue;
    const item = btn(title, () => openChat(thread),'entry');
    item.setAttribute('aria-current', String(thread.id === selected));
    if (thread.cwd) item.append(ui('div',thread.cwd.split(/[\\/]/).pop(),'hint'));
    $('list').append(item);
  }
  if (!$('list').childElementCount) $('list').append(ui('p','没有匹配的会话。'));
  $('more').hidden = !next;
}
async function loadList(more=false) {
  const epoch = ++listEpoch;
  const result = await api('/threads' + (more && next ? '?cursor=' + encodeURIComponent(next) : ''));
  if (epoch !== listEpoch) return;
  threads = more ? threads.concat(result.data) : result.data;
  next = result.nextCursor; renderList();
}
function showItem(item) {
  if (!item || item.type === 'reasoning') return;
  let line;
  if (item.type === 'userMessage') {
    line = ui('div',(item.content || []).map(x => x.text || '[附件]').join('\n'),'message user');
  } else if (item.type === 'agentMessage') {
    line = ui('div',item.text,'message');
  } else {
    line = ui('details'); line.append(ui('summary',item.type || '工具'),ui('pre',JSON.stringify(item,null,2)));
  }
  $('messages').append(line);
}
async function historyPage(more=false) {
  if (!selected) return;
  const epoch = ++readEpoch;
  const result = await api(threadPath() + '/history' + (more && older ? '?cursor=' + encodeURIComponent(older) : ''));
  if (epoch !== readEpoch) return;
  const previous = more ? [...$('messages').childNodes] : [];
  $('messages').replaceChildren();
  if (!more) { current = ''; lastMessage = null; }
  for (const turn of result.data.slice().reverse()) {
    if (!more && turn.status === 'inProgress') current = turn.id;
    for (const item of turn.items || []) showItem(item);
  }
  $('messages').append(...previous); older = result.nextCursor; $('older').hidden = !older;
  control(taking);
}
async function openChat(thread, owned=false) {
  if (selected) drafts.set(selected, $('draft').value);
  ++chatEpoch; ++readEpoch; selected = thread.id; current = ''; lastRequests = ''; lastMessage = null;
  $('draft').value = drafts.get(selected) || ''; $('upload').value = '';
  $('title').textContent = thread.name || thread.preview?.slice(0,80) || '新会话';
  $('messages').replaceChildren(); $('pending').replaceChildren(); $('intro').hidden = true;
  $('chat').hidden = false; $('pane').classList.add('detail'); page('pane'); renderList(); control(owned);
  if (!owned) await historyPage();
  $('composer').scrollIntoView({block:'end'});
}
function renderRequests(rows) {
  const requests = rows.filter(x => x.params?.threadId === selected);
  const key = requests.map(r => r.id).join(',');
  if (lastRequests === key) return;
  lastRequests = key; $('pending').replaceChildren();
  for (const r of requests) {
    const card = ui('section',null,'card');
    const answer = async result => {
      await api('/requests/' + encodeURIComponent(r.id), 'POST', {result});
      card.remove();
    };
    if (r.method === 'item/tool/requestUserInput') {
      const fields = [];
      for (const q of r.params.questions) {
        const label = ui('label',q.question), input = ui('input');
        input.type = q.isSecret ? 'password' : 'text'; input.autocomplete = 'off';
        label.append(input); fields.push([q.id,input]); card.append(label);
        for (const opt of q.options || []) card.append(btn(opt.label, () => {input.value = opt.label;}));
      }
      card.append(btn('提交回答',() => answer({answers:Object.fromEntries(fields.map(([id,inp]) => [id,{answers:[inp.value]}]))})));
    } else {
      card.append(ui('b','请求审批 · 请核对操作'),ui('pre', JSON.stringify(r.params,null,2)),
        btn('允许一次',() => answer({decision:'accept'})),btn('拒绝',() => answer({decision:'decline'})));
    }
    $('pending').append(card);
  }
}
async function poll() {
  if (!token) return;
  let delay = document.hidden ? 9000 : 1700;
  try {
    const epoch = chatEpoch, first = cursor === 0, data = await api('/events?after=' + cursor);
    cursor = data.cursor; $('state').textContent = '在线';
    const initial = first || draining || epoch !== chatEpoch;
    draining = data.events.length >= 200 && draining;
    let refresh = false;
    for (const evt of data.events) {
      const p = evt.params;
      if (initial || !selected) continue;
      if (evt.method === 'bridge/refreshRequired') { refresh = true; continue; }
      if (p?.threadId !== selected) continue;
      if (evt.method === 'turn/started') { current = p.turn.id; control(taking); }
      if (evt.method === 'item/agentMessage/delta') {
        if (!lastMessage || lastMessage.dataset.item !== p.itemId) {
          lastMessage = ui('div','','message'); lastMessage.dataset.item = p.itemId; $('messages').append(lastMessage);
        }
        lastMessage.append(document.createTextNode(p.delta || ''));
      }
      if (evt.method === 'turn/completed' || evt.method === 'item/completed' && p.item?.type === 'agentMessage') refresh = true;
    }
    if (selected) renderRequests(data.requests || []);
    if (refresh) await historyPage();
    if (++polls % 20 === 0 && !selected && threads.length <= 50) await loadList();
  } catch (error) {
    if (['BRIDGE_RESTARTED','EVENTS_EXPIRED'].includes(error.code)) {
      cursor = 0; draining = true; control(false); lastRequests = ''; $('pending').replaceChildren();
      if (selected) await historyPage().catch(() => {});
    }
    $('state').textContent = '重连中'; delay = 5000;
  }
  setTimeout(poll,delay);
}
$('pair').onclick = run(async () => {
  const data = await api('/pair','POST',{code:$('code').value,deviceName:$('device').value});
  ($('remember').checked ? localStorage : sessionStorage).setItem(authKey,data.token);
  location.replace('/');
});
$('home').onclick = run(async () => { page('pane'); $('pane').classList.remove('detail'); await loadList(); });
$('back').onclick = () => $('pane').classList.remove('detail');
$('more').onclick = run(() => loadList(true));
$('search').oninput = renderList;
$('older').onclick = run(() => historyPage(true));
$('create').onclick = run(async () => {
  const result = await api('/threads','POST',{});
  threads.unshift(result.thread); await openChat(result.thread,true);
});
$('take').onclick = run(async () => {
  if (!confirm('请先停止电脑或其他设备上同一会话的任务。确定接管？')) return;
  const epoch = chatEpoch;
  await api(threadPath()+'/resume','POST',{});
  if (epoch === chatEpoch) { control(true); await historyPage(); }
});
$('stop').onclick = run(async () => {
  if (taking && current) await api(threadPath() + '/interrupt','POST',{turnId:current});
});
$('send').onclick = run(async () => {
  const epoch = chatEpoch, message = $('draft').value, file = $('upload').files[0];
  if (!taking || (!message.trim() && !file)) return;
  const attachments = [];
  if (file) {
    if (file.size > 8388608) throw new Error('图片最大 8 MiB，文本最大 64 KiB。');
    const encoded = await new Promise((resolve,reject) => {
      const r = new FileReader(); r.onload = () => resolve(r.result.split(',')[1]); r.onerror = reject; r.readAsDataURL(file);
    });
    const saved = await api('/attachments','POST',{name:file.name,mime:file.type,base64:encoded});
    attachments.push(saved.id);
  }
  if (epoch !== chatEpoch) return;
  const result = await api(threadPath() + '/turns','POST',{text:message,attachments});
  if (epoch !== chatEpoch) return;
  if ($('draft').value === message) { $('draft').value = ''; drafts.delete(selected); }
  $('upload').value = ''; current = result.turn?.id || ''; control(taking);
  $('messages').append(ui('div', message || '[附件]','message user'));
  $('composer').scrollIntoView({block:'end'});
});
function insert(text) {
  if (!selected) throw new Error('请先打开一个会话，再插入。');
  $('draft').value += ($('draft').value ? ' ' : '') + text + ' ';
  page('pane'); $('pane').classList.add('detail'); $('draft').focus();
}
async function shelf(kind, path='') {
  const epoch = ++shelfEpoch;
  page('shelf');
  $('shelf').replaceChildren(ui('p','读取中…'));
  const prefix = '?path=' + encodeURIComponent(path);
  const data = await api(kind === 'skills' ? '/skills' : '/workspace' + prefix);
  if (epoch !== shelfEpoch) return;
  const title = ui('h2',kind === 'skills' ? '技能阅读器' : path || '工作区');
  const filter = ui('input'); filter.type = 'search'; filter.placeholder = '按名称搜索';
  const list = ui('div');
  $('shelf').replaceChildren(title,filter);
  if (kind === 'files' && path) $('shelf').append(btn('↑ 上一级',() => shelf(kind,path.split('/').slice(0,-1).join('/'))));
  if (data.truncated) $('shelf').append(ui('p','列表已达到主机显示上限，部分结果被省略。'));
  $('shelf').append(list);
  function render() {
    list.replaceChildren();
    for (const entry of data.skills || data.entries || []) {
      if (!(entry.name + ' ' + (entry.description || '')).toLowerCase().includes(filter.value.toLowerCase())) continue;
      const folder = entry.type === 'directory';
      const link = btn((folder ? '▸ ' : '') + entry.name, async () => {
        if (folder) return shelf('files',entry.path);
        const id = ++shelfEpoch;
        const item = await api(kind === 'skills' ? '/skills/' + encodeURIComponent(entry.id) : '/files/preview?path=' + encodeURIComponent(entry.path));
        if (id !== shelfEpoch) return;
        const detail = ui('div');
        detail.append(btn('‹ 返回列表', () => shelf(kind,path)),ui('h2',entry.name));
        if (kind === 'skills') {
          if (item.insertText) detail.append(btn('插入技能',() => insert(item.insertText)));
          detail.append(btn('复制全文',() => navigator.clipboard.writeText(item.content)),ui('pre',item.content));
        } else {
          detail.append(btn('复制路径',() => navigator.clipboard.writeText(entry.path)),
            btn('下载原件',async () => {
              const blob = await api('/files/download?path=' + encodeURIComponent(entry.path),'GET',null,true);
              const a = ui('a'); a.href = URL.createObjectURL(blob); a.download = entry.name;
              a.click(); setTimeout(() => URL.revokeObjectURL(a.href),30000);
            }));
          if (item.kind === 'image') {
            const img = ui('img'); img.alt = item.name;
            const raw = Uint8Array.from(atob(item.base64),x=>x.charCodeAt(0));
            img.src = URL.createObjectURL(new Blob([raw],{type:item.mime}));
            img.onload = img.onerror = () => URL.revokeObjectURL(img.src); detail.append(img);
          } else detail.append(ui('pre',item.text ?? '二进制文件，请下载后查看。'));
          if (item.truncated) detail.append(ui('p','仅显示文件开头。'));
        }
        $('shelf').replaceChildren(detail);
      },'entry');
      if (entry.description) link.append(ui('p',entry.description));
      list.append(link);
    }
    if (!list.childElementCount) list.append(ui('p','暂无匹配的内容。'));
  }
  filter.oninput = render; render();
}
$('files').onclick = run(() => shelf('files'));
$('skills').onclick = run(() => shelf('skills'));
const categories = { completed:'任务完成',failed:'任务失败',interrupted:'任务停止',error:'执行异常',approval:'等待审批',input:'等待回答' };
let publicKey, registration;
async function refreshDevices() {
  const {devices} = await api('/devices');
  $('devices').replaceChildren();
  for (const d of devices) {
    const row = ui('p',d.name + (d.current ? ' · 此设备' : ' '));
    if (!d.current) row.append(btn('撤销',async () => {
      if (confirm('确定撤销这台设备的访问权限？')) { await api('/devices/' + encodeURIComponent(d.id),'DELETE'); await refreshDevices(); }
    }));
    $('devices').append(row);
  }
}
$('settings').onclick = run(async () => {
  page('prefs'); await refreshDevices();
  const push = await api('/push'); publicKey = push.publicKey;
  $('categories').replaceChildren(ui('small',push.categories.length ? '网页推送已启用' : '网页推送已关闭'));
  for (const [key,title] of Object.entries(categories)) {
    const label = ui('label'), checkbox = ui('input'); checkbox.type = 'checkbox'; checkbox.value = key;
    checkbox.checked = !push.categories.length || push.categories.includes(key);
    label.append(checkbox,document.createTextNode(' ' + title)); $('categories').append(label);
  }
  if ('serviceWorker' in navigator) {
    await navigator.serviceWorker.register('/sw.js'); registration = await navigator.serviceWorker.ready;
  }
});
$('enable').onclick = run(async () => {
  if (!publicKey || !registration?.pushManager || !('Notification' in window)) throw new Error('请从支持推送的主屏幕 Web App 或浏览器打开，并等待准备完成。');
  const chosen = Array.from(document.querySelectorAll('#categories input:checked'), el => el.value);
  if (!chosen.length) throw new Error('请至少选择一类，或直接停用。');
  if (await Notification.requestPermission() !== 'granted') throw new Error('未获通知权限。');
  const applicationServerKey = Uint8Array.from(atob(publicKey.replaceAll('-','+').replaceAll('_','/')), c => c.charCodeAt(0));
  const sub = await registration.pushManager.subscribe({userVisibleOnly:true, applicationServerKey});
  await api('/push','POST',{subscription:sub.toJSON(),categories:chosen});
  notice('订阅已保存'); $('settings').click();
});
$('disable').onclick = run(async () => {
  await api('/push','DELETE'); await (await registration?.pushManager?.getSubscription())?.unsubscribe();
  notice('网页推送已停用'); $('settings').click();
});
$('test').onclick = run(async () => { await api('/push/test','POST',{}); notice('推送服务已接受测试请求，请检查通知。'); });
$('diag').onclick = run(async () => $('report').textContent = JSON.stringify(await api('/diagnostics'),null,2));
$('logout').onclick = run(async () => {
  if (!confirm('确定撤销本网页授权并退出吗？')) return;
  await api('/devices/self','DELETE'); forget();
});
if (token) {
  $('welcome').hidden = true; $('desk').hidden = false; page('pane');
  loadList().catch(err => notice(err.message)); poll();
  const applyStyle = async () => {
    if (document.hidden || !token) return;
    try {
      const prefs = await api('/appearance');
      const el = document.documentElement;
      hostAccent = prefs.accent || 'teal'; setAccent();
      el.dataset.font = prefs.textSize || 'standard';
      el.dataset.density = prefs.density || 'regular';
      document.querySelector('header strong').textContent = prefs.title || 'ChatGPT Remote';
    } catch { /* cosmetic: no interruption of an active chat */ }
  };
  applyStyle(); setInterval(applyStyle,15000);
}
