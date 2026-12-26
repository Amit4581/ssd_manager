/// The page a computer's browser loads from [ShareServer].
const String shareWebPage = r'''<!DOCTYPE html>
<html lang="en">
<head>
<meta charset="utf-8">
<meta name="viewport" content="width=device-width, initial-scale=1">
<title>SSD Manager · Phone files</title>
<style>
  :root { --p:#5d3bd7; --soft:#ece7fd; --bg:#f4f2f8; --card:#fff; --text:#1f1b2d; --muted:#8a85a0; --line:#e7e3ef; --bad:#d64561; }
  * { box-sizing: border-box; }
  body { margin:0; font: 15px/1.45 system-ui, -apple-system, "Segoe UI", Roboto, sans-serif; background:var(--bg); color:var(--text); }
  header { position:sticky; top:0; z-index:2; background:var(--bg); padding:18px 28px 10px; }
  .top { display:flex; align-items:center; gap:14px; max-width:1100px; margin:0 auto; }
  .logo { width:38px; height:38px; border-radius:12px; background:var(--p); color:#fff; display:grid; place-items:center; font-weight:700; box-shadow:0 6px 14px rgba(93,59,215,.28); }
  h1 { font-size:19px; margin:0; flex:1; }
  main { max-width:1100px; margin:0 auto; padding:0 28px 60px; }
  .crumbs { display:flex; flex-wrap:wrap; gap:4px; align-items:center; margin:6px 0 14px; max-width:1100px; margin-inline:auto; }
  .crumbs a { color:var(--muted); text-decoration:none; padding:4px 8px; border-radius:8px; }
  .crumbs a:hover { background:var(--soft); color:var(--p); }
  .crumbs a.cur { color:var(--p); background:var(--soft); font-weight:600; }
  .card { background:var(--card); border-radius:20px; box-shadow:0 8px 24px rgba(42,22,128,.07); overflow:hidden; }
  table { width:100%; border-collapse:collapse; }
  th { text-align:left; font-weight:600; color:var(--muted); font-size:13px; padding:12px 16px; border-bottom:1px solid var(--line); }
  td { padding:10px 16px; border-bottom:1px solid var(--line); }
  tr:last-child td { border-bottom:none; }
  tr.row:hover td { background:#faf9fd; }
  td.name { display:flex; align-items:center; gap:12px; }
  .ic { width:34px; height:34px; border-radius:10px; display:grid; place-items:center; font-size:16px; flex:none; }
  .name a { color:var(--text); text-decoration:none; font-weight:500; word-break:break-all; }
  .name a:hover { color:var(--p); }
  .num { color:var(--muted); white-space:nowrap; font-size:13.5px; }
  .btn { border:0; background:var(--card); color:var(--text); padding:9px 16px; border-radius:12px; font:inherit; font-weight:600; cursor:pointer; box-shadow:0 3px 10px rgba(42,22,128,.08); }
  .btn:hover { color:var(--p); }
  .btn.primary { background:var(--p); color:#fff; }
  .btn.primary:hover { filter:brightness(1.08); }
  .small { padding:6px 10px; font-size:13px; box-shadow:none; background:transparent; color:var(--p); }
  .drop { border:2px dashed transparent; }
  body.dragging .drop { border-color:var(--p); background:var(--soft); }
  .empty { padding:48px; text-align:center; color:var(--muted); }
  .login { max-width:360px; margin:12vh auto; text-align:center; padding:34px 30px; }
  .login input { width:100%; font-size:28px; letter-spacing:12px; text-align:center; padding:12px; border-radius:14px; border:0; background:var(--bg); margin:18px 0 12px; outline:none; }
  .login input:focus { box-shadow:0 0 0 2px var(--p); }
  .err { color:var(--bad); min-height:20px; font-size:14px; }
  .bar { position:fixed; left:50%; transform:translateX(-50%); bottom:22px; background:var(--text); color:#fff; padding:12px 18px; border-radius:14px; min-width:280px; display:none; box-shadow:0 10px 30px rgba(0,0,0,.2); }
  .bar .track { height:6px; background:rgba(255,255,255,.2); border-radius:6px; margin-top:8px; overflow:hidden; }
  .bar .fill { height:100%; width:0; background:#a891ff; transition:width .15s; }
  @media (max-width:640px) { .hide-s { display:none; } header, main { padding-left:14px; padding-right:14px; } }
</style>
</head>
<body>
<header>
  <div class="top">
    <div class="logo">S</div>
    <h1>Phone files</h1>
    <span id="actions" style="display:none; gap:8px;">
      <button class="btn" id="mk">New folder</button>
      <button class="btn primary" id="up">Upload files</button>
    </span>
  </div>
</header>
<main id="app"></main>
<input type="file" id="picker" multiple hidden>
<div class="bar" id="bar"><div id="barText">Uploading…</div><div class="track"><div class="fill" id="barFill"></div></div></div>
<script>
const app = document.getElementById('app');
let roots = [], cwd = null, uploads = false;

const kinds = [
  [/\.(jpe?g|png|gif|webp|bmp|heic|svg)$/i, '🖼', '#fbe3ee'],
  [/\.(mp4|mkv|avi|mov|webm|3gp|m4v)$/i, '🎬', '#fde9db'],
  [/\.(mp3|wav|aac|flac|ogg|m4a|opus)$/i, '🎵', '#dcf3ef'],
  [/\.(zip|rar|7z|tar|gz)$/i, '🗜', '#f6edd2'],
  [/\.apk$/i, '📦', '#e2f1e4'],
  [/\.(pdf|docx?|xlsx?|pptx?|txt|md|csv)$/i, '📄', '#e1e9fa'],
];
function kind(name, dir) {
  if (dir) return ['📁', '#ece7fd'];
  for (const [re, ic, bg] of kinds) if (re.test(name)) return [ic, bg];
  return ['📄', '#efedf4'];
}
function size(n) {
  if (n < 1024) return n + ' B';
  const u = ['KB','MB','GB','TB']; let i = -1;
  do { n /= 1024; i++; } while (n >= 1024 && i < u.length - 1);
  return n.toFixed(n < 10 ? 1 : 0) + ' ' + u[i];
}
function esc(s) { return s.replace(/[&<>"']/g, c => ({'&':'&amp;','<':'&lt;','>':'&gt;','"':'&quot;',"'":'&#39;'}[c])); }

async function api(url, opts) {
  const r = await fetch(url, opts);
  if (r.status === 401) { showLogin(); throw new Error('login'); }
  const j = await r.json().catch(() => ({}));
  if (!r.ok) throw new Error(j.error || ('Error ' + r.status));
  return j;
}

function showLogin(msg) {
  document.getElementById('actions').style.display = 'none';
  app.innerHTML = `<div class="card login">
    <h2 style="margin:0">Enter the PIN</h2>
    <div style="color:var(--muted);margin-top:6px">It's shown on your phone in SSD Manager.</div>
    <input id="pin" inputmode="numeric" maxlength="4" autocomplete="off" autofocus>
    <div class="err" id="err">${msg ? esc(msg) : ''}</div>
    <button class="btn primary" id="go" style="width:100%;padding:12px">Open files</button></div>`;
  const pin = document.getElementById('pin');
  const go = async () => {
    const r = await fetch('/api/login', {method:'POST', body: JSON.stringify({pin: pin.value})});
    if (r.ok) start(); else { document.getElementById('err').textContent = 'That PIN is not right'; pin.select(); }
  };
  document.getElementById('go').onclick = go;
  pin.onkeydown = e => { if (e.key === 'Enter') go(); };
  pin.focus();
}

async function start() {
  const j = await api('/api/roots');
  roots = j.roots; uploads = j.uploads;
  if (roots.length === 1) open(roots[0].path); else showRoots();
}

function showRoots() {
  cwd = null;
  document.getElementById('actions').style.display = 'none';
  app.innerHTML = `<div class="crumbs"><a class="cur">Storage</a></div><div class="card"><table>${
    roots.map(r => `<tr class="row"><td class="name"><span class="ic" style="background:#ece7fd">💾</span>
      <a href="#" data-p="${esc(r.path)}">${esc(r.name)}</a></td></tr>`).join('')}</table></div>`;
  app.querySelectorAll('a[data-p]').forEach(a => a.onclick = e => { e.preventDefault(); open(a.dataset.p); });
}

function crumbs(path) {
  const root = roots.find(r => path === r.path || path.startsWith(r.path + '/'));
  const out = [];
  if (roots.length > 1) out.push(['Storage', null]);
  if (!root) return out;
  out.push([root.name, root.path]);
  let acc = root.path;
  for (const part of path.slice(root.path.length).split('/').filter(Boolean)) {
    acc += '/' + part; out.push([part, acc]);
  }
  return out;
}

async function open(path) {
  let j;
  try { j = await api('/api/list?path=' + encodeURIComponent(path)); }
  catch (e) { if (e.message !== 'login') alert(e.message); return; }
  cwd = j.path;
  document.getElementById('actions').style.display = uploads ? 'flex' : 'none';
  const cs = crumbs(cwd);
  const crumbHtml = cs.map(([n, p], i) => `<a href="#" class="${i === cs.length - 1 ? 'cur' : ''}" data-c="${p === null ? '' : esc(p)}">${esc(n)}</a>`).join('<span style="color:var(--muted)">›</span>');
  const rows = j.items.map(it => {
    const [ic, bg] = kind(it.name, it.dir);
    const date = new Date(it.mtime).toLocaleString([], {dateStyle:'medium', timeStyle:'short'});
    const link = it.dir
      ? `<a href="#" data-p="${esc(it.path)}">${esc(it.name)}</a>`
      : `<a href="/dl?view=1&path=${encodeURIComponent(it.path)}" target="_blank">${esc(it.name)}</a>`;
    const act = it.dir ? '' : `<a class="btn small" href="/dl?path=${encodeURIComponent(it.path)}">Download</a>`;
    return `<tr class="row"><td class="name"><span class="ic" style="background:${bg}">${ic}</span>${link}</td>
      <td class="num hide-s">${it.dir ? '' : size(it.size)}</td><td class="num hide-s">${date}</td><td style="text-align:right">${act}</td></tr>`;
  }).join('');
  app.innerHTML = `<div class="crumbs">${crumbHtml}</div>
    <div class="card drop">${j.items.length ? `<table><tr><th>Name</th><th class="hide-s">Size</th><th class="hide-s">Modified</th><th></th></tr>${rows}</table>`
      : `<div class="empty">This folder is empty.${uploads ? '<br>Drop files here to upload them.' : ''}</div>`}</div>
    ${uploads ? '<p style="color:var(--muted);font-size:13px;text-align:center">Tip: drag files from your computer onto this page to upload them here.</p>' : ''}`;
  app.querySelectorAll('a[data-p]').forEach(a => a.onclick = e => { e.preventDefault(); open(a.dataset.p); });
  app.querySelectorAll('a[data-c]').forEach(a => a.onclick = e => { e.preventDefault(); a.dataset.c ? open(a.dataset.c) : showRoots(); });
}

function uploadFiles(files) {
  if (!cwd || !uploads || !files.length) return;
  const list = [...files];
  const total = list.reduce((a, f) => a + f.size, 0) || 1;
  let done = 0, i = 0;
  const bar = document.getElementById('bar'), fill = document.getElementById('barFill'), text = document.getElementById('barText');
  bar.style.display = 'block';
  const next = () => {
    if (i >= list.length) { text.textContent = 'Upload finished'; setTimeout(() => bar.style.display = 'none', 1500); open(cwd); return; }
    const f = list[i++];
    text.textContent = `Uploading ${f.name} (${i} of ${list.length})`;
    const x = new XMLHttpRequest();
    x.open('POST', '/api/upload?dir=' + encodeURIComponent(cwd));
    x.setRequestHeader('X-File-Name', encodeURIComponent(f.name));
    x.upload.onprogress = e => { fill.style.width = ((done + e.loaded) / total * 100) + '%'; };
    x.onload = () => {
      if (x.status >= 400) { let m = 'Upload failed'; try { m = JSON.parse(x.responseText).error; } catch (_) {} alert(f.name + ': ' + m); }
      done += f.size; next();
    };
    x.onerror = () => { alert('Upload of ' + f.name + ' failed. Is the phone still on Wi-Fi?'); bar.style.display = 'none'; };
    x.send(f);
  };
  next();
}

document.getElementById('up').onclick = () => document.getElementById('picker').click();
document.getElementById('picker').onchange = e => { uploadFiles(e.target.files); e.target.value = ''; };
document.getElementById('mk').onclick = async () => {
  const name = prompt('Folder name');
  if (!name) return;
  try { await api('/api/mkdir?dir=' + encodeURIComponent(cwd) + '&name=' + encodeURIComponent(name), {method:'POST'}); open(cwd); }
  catch (e) { if (e.message !== 'login') alert(e.message); }
};
let depth = 0;
addEventListener('dragenter', e => { e.preventDefault(); if (cwd && uploads && ++depth) document.body.classList.add('dragging'); });
addEventListener('dragleave', () => { if (--depth <= 0) { depth = 0; document.body.classList.remove('dragging'); } });
addEventListener('dragover', e => e.preventDefault());
addEventListener('drop', e => { e.preventDefault(); depth = 0; document.body.classList.remove('dragging'); uploadFiles(e.dataTransfer.files); });

start().catch(() => {});
</script>
</body>
</html>
''';
