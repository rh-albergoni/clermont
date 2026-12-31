(() => {
const $ = s => document.querySelector(s), $$ = s => [...document.querySelectorAll(s)];
const root = document.documentElement, T = JSON.parse($('#strings').textContent);

/* top bar, menu */
const bar = $('.bar'), edge = () => bar.classList.toggle('scrolled', scrollY > 8);
addEventListener('scroll', edge, {passive: true}); edge();
const menu = $('#menu'), side = $('.side');
const toggle = on => { root.classList.toggle('open', on); menu.setAttribute('aria-expanded', on); };
menu.onclick = () => toggle(!root.classList.contains('open'));
if (side) {
  const kept = sessionStorage.getItem('side');
  if (kept) side.scrollTop = kept;
  const here = side.querySelector('[aria-current]');
  if (here) { const a = here.getBoundingClientRect(), b = side.getBoundingClientRect(); if (a.top < b.top || a.bottom > b.bottom) here.scrollIntoView({block: 'center'}); }
  addEventListener('pagehide', () => sessionStorage.setItem('side', side.scrollTop));
}

/* the other language opens at the section being read: both share the same ids */
const heads = $$('.prose :is(h2,h3)[id]'), links = new Map($$('.toc a').map(a => [a.hash.slice(1), a]));
let current = '';
const follow = () => {
  const line = bar.offsetHeight + 60;
  let at = null, sub = null;
  for (const h of heads) if (h.getBoundingClientRect().top < line) { sub = h; if (h.tagName === 'H2') at = h; }
  if (at && innerHeight + scrollY >= document.body.scrollHeight - 4) at = heads.filter(h => h.tagName === 'H2').pop();
  current = sub ? sub.id : '';
  for (const [id, a] of links) a.classList.toggle('on', !!at && id === at.id);
};
if (heads.length) { addEventListener('scroll', follow, {passive: true}); follow(); }
for (const a of $$('.lang a')) a.addEventListener('click', () => { a.hash = current; });

/* copy */
document.addEventListener('click', async e => {
  const b = e.target.closest('.copy'); if (!b) return;
  const code = b.previousElementSibling;
  try { await navigator.clipboard.writeText(code.textContent.replace(/\n$/, '')); }
  catch { getSelection().selectAllChildren(code); return; }
  b.classList.add('ok'); b.setAttribute('aria-label', T.copied);
  setTimeout(() => { b.classList.remove('ok'); b.setAttribute('aria-label', T.copy); }, 1400);
});

/* search: the index only loads when someone opens it */
const box = $('#search'), field = box.querySelector('input'), hits = $('#hits'), none = $('#none');
const norm = s => s.normalize('NFD').replace(/[\u0300-\u036f]/g, '').toLowerCase();
const esc = s => s.replace(/[&<>"]/g, c => `&#${c.charCodeAt(0)};`);
let index, pick = 0;
const load = () => index ? Promise.resolve() : new Promise((ok, no) => {
  const s = document.createElement('script'); s.src = 'search.js'; s.onerror = no;
  s.onload = () => { index = window.CLERMONT_DOCS.map(([url, page, head, text]) => ({url, page, head, text, h: norm(head), p: norm(page), t: norm(text)})); ok(); };
  document.head.append(s);
});
const paint = (s, words) => {   /* text and its accent-free form have the same length after NFC */
  const flat = [...s].map(c => norm(c).slice(0, 1) || c).join('');
  const on = new Array(s.length).fill(false);
  for (const w of words) for (let i = flat.indexOf(w); i >= 0; i = flat.indexOf(w, i + w.length)) on.fill(true, i, i + w.length);
  let out = '', open = false;
  for (let i = 0; i < s.length; i++) { if (on[i] !== open) { out += on[i] ? '<mark>' : '</mark>'; open = on[i]; } out += esc(s[i]); }
  return out + (open ? '</mark>' : '');
};
const select = i => {
  const all = [...hits.querySelectorAll('a')]; if (!all.length) return;
  pick = (i + all.length) % all.length;
  all.forEach((a, n) => a.setAttribute('aria-selected', n === pick));
  all[pick].scrollIntoView({block: 'nearest'}); field.setAttribute('aria-activedescendant', all[pick].id);
};
const run = () => {
  if (!index) return;
  const q = norm(field.value.trim()), words = [...new Set(q.split(/\s+/).filter(Boolean))];
  let found;
  if (!words.length) found = index.filter(s => !s.head && T.first.includes(s.url));
  else {
    found = [];
    for (const s of index) {
      let score = 0;
      for (const w of words) {
        const a = s.p.indexOf(w), b = s.h.indexOf(w), n = s.t.split(w).length - 1;
        if (a < 0 && b < 0 && !n) { score = 0; break; }
        score += (a === 0 ? 14 : a > 0 ? 8 : 0) * (s.head ? .5 : 1.5) + (b === 0 ? 12 : b > 0 ? 7 : 0) + Math.min(n, 4);
      }
      if (score) found.push([score + (s.h === q || s.p === q ? 20 : 0) + (!s.head && s.p.startsWith(q) ? 30 : 0), s]);
    }
    found = found.sort((a, b) => b[0] - a[0]).slice(0, 24).map(f => f[1]);
  }
  none.hidden = found.length > 0; none.textContent = T.none.replace('%s', field.value.trim());
  hits.innerHTML = found.map((s, i) => {
    const at = words.length ? Math.max(0, s.t.search(new RegExp(words.map(w => w.replace(/[^\w]/g, '\\$&')).join('|')))) : 0;
    const from = at < 50 ? 0 : s.text.indexOf(' ', at - 50) + 1, cut = s.text.slice(from, from + 150);
    return `<li role="none"><a role="option" id="hit${i}" href="${s.url}"><b>${paint(s.head || s.page, words)}</b>${s.head ? ` <i>${T.in} ${esc(s.page)}</i>` : ''}<small>${(from ? '… ' : '') + paint(cut, words)}</small></a></li>`;
  }).join('');
  hits.scrollTop = 0; select(0);
};
const open = () => { if (box.open) return; toggle(false); box.showModal(); field.select(); load().then(run, () => { none.hidden = false; none.textContent = T.offline; }); };
$('.find').onclick = open;
field.oninput = run;
box.onclick = e => { if (e.target === box || e.target.closest('.shut') || e.target.closest('#hits a')) box.close(); };
hits.onmousemove = e => { const a = e.target.closest('a'); if (a && a.getAttribute('aria-selected') !== 'true') select([...hits.querySelectorAll('a')].indexOf(a)); };
field.onkeydown = e => {
  if (e.key === 'ArrowDown' || e.key === 'ArrowUp') { e.preventDefault(); select(pick + (e.key === 'ArrowDown' ? 1 : -1)); }
  else if (e.key === 'Enter') { e.preventDefault(); hits.querySelector('[aria-selected=true]')?.click(); }
};
addEventListener('keydown', e => {
  if ((e.ctrlKey || e.metaKey) && e.key.toLowerCase() === 'k') { e.preventDefault(); open(); }
  else if (e.key === '/' && !e.target.closest('input,textarea') && !box.open) { e.preventDefault(); open(); }
  else if (e.key === 'Escape') toggle(false);
});
if (/Mac|iPhone|iPad/.test(navigator.platform)) for (const k of $$('.find kbd')) k.textContent = '⌘ K';

/* home: code tabs */
const tabs = $$('.tabs button');
const show = i => tabs.forEach((b, n) => { b.setAttribute('aria-selected', n === i); b.tabIndex = n === i ? 0 : -1; $('#' + b.getAttribute('aria-controls')).hidden = n !== i; });
tabs.forEach((b, i) => { b.onclick = () => show(i); b.onkeydown = e => {
  const d = {ArrowRight: 1, ArrowLeft: -1}[e.key]; if (!d) return;
  const n = (i + d + tabs.length) % tabs.length; show(n); tabs[n].focus(); }; });

/* home: Pascal's triangle. Light the odd numbers and it becomes a mountain */
const figure = $('.mountain');
if (figure) {
  const svg = figure.querySelector('svg'), note = figure.querySelector('figcaption'), idle = note.innerHTML;
  const NS = 'http://www.w3.org/2000/svg', W = 40, H = 34.6, hex = 'M0-21.4 18.5-10.7V10.7L0 21.4-18.5 10.7V-10.7Z';
  const mix = (a, b, t) => `rgb(${a.map((v, i) => Math.round(v + (b[i] - v) * t))})`;
  const snow = [250, 236, 200], brass = [233, 188, 91], ember = [178, 104, 72], stone = [27, 49, 58], base = [23, 41, 49];
  let cells, rows = 0;
  const draw = () => {
    const n = figure.clientWidth < 520 ? 12 : 16; if (n === rows) return;
    rows = n; cells = []; svg.replaceChildren(); svg.setAttribute('viewBox', `${-n * W / 2} -24 ${n * W} ${(n - 1) * H + 48}`);
    for (let r = 0; r < n; r++) { cells.push([]); for (let k = 0; k <= r; k++) {
      const v = k && k < r ? cells[r - 1][k - 1].v + cells[r - 1][k].v : 1, g = document.createElementNS(NS, 'g'), t = r / (n - 1);
      const spot = document.createElementNS(NS, 'g'); spot.setAttribute('transform', `translate(${(k - r / 2) * W} ${r * H})`);
      g.setAttribute('class', 'cell' + (v % 2 ? ' odd' : '')); g.style.setProperty('--r', r);
      const p = document.createElementNS(NS, 'path'); p.setAttribute('d', hex);
      p.setAttribute('fill', v % 2 ? (t < .35 ? mix(snow, brass, t / .35) : mix(brass, ember, (t - .35) / .65)) : mix(stone, base, t));
      const s = document.createElementNS(NS, 'text'); s.textContent = v; s.setAttribute('dy', '.34em'); s.setAttribute('font-size', v > 999 ? 13 : v > 99 ? 15 : 17);
      g.append(p, s); spot.append(g); svg.append(spot); cells[r].push({g, v, r, k}); p.dataset.at = r + ' ' + k;
    } }
  };
  const clear = () => { svg.classList.remove('pick'); for (const c of cells.flat()) c.g.classList.remove('up', 'sum', 'at'); };
  const point = e => {
    const at = document.elementFromPoint(e.clientX, e.clientY)?.dataset?.at; if (!at) return;
    const [r, k] = at.split(' ').map(Number); svg.classList.remove('play'); clear(); svg.classList.add('pick');
    for (let i = 0; i <= r; i++) for (let j = Math.max(0, k - (r - i)); j <= Math.min(i, k); j++) cells[i][j].g.classList.add('up');
    cells[r][k].g.classList.add('at');
    const two = r ? [cells[r - 1][k - 1], cells[r - 1][k]].filter(Boolean) : []; for (const c of two) c.g.classList.add('sum');
    note.innerHTML = two.length === 2 ? `<b>${cells[r][k].v} = ${two[0].v} + ${two[1].v}</b>` : T.edge;
  };
  svg.addEventListener('pointermove', point); svg.addEventListener('pointerdown', point);
  svg.addEventListener('pointerleave', e => { if (e.pointerType === 'mouse') { clear(); note.innerHTML = idle; } });
  draw(); svg.classList.add('play'); addEventListener('resize', draw);
}
})();
