// The wheel visitors can try. Everything in it is made up; nothing on the visitor's computer is touched.
{
const $ = s => document.querySelector(s);
const hero = $('.hero'), spot = $('.spot'), box = $('.wheel'), tip = $('.tip'), win = $('.window');
const FOLDER = '<path d="M-10-5.5a2 2 0 0 1 2-2h4.5l2 2.2H8a2 2 0 0 1 2 2V6a2 2 0 0 1-2 2H-8a2 2 0 0 1-2-2zM-10-2.2h20"/>';
const DOWN = '<circle r="9"/><path d="M0-4.5v9M-3.6 1 0 4.6 3.6 1"/>';
const CROSS = '<path d="M-4.5-4.5 4.5 4.5M4.5-4.5-4.5 4.5"/>';

const line = (y, w, c = '#b9c0dd') => `<rect x="-12" y="${y}" width="${w}" height="1.5" fill="${c}"/>`;
const sheet = '<rect x="-16.5" y="-22" width="33" height="44" rx="1.5" fill="#fff"/>';
const photo = inside => `<rect x="-28" y="-21" width="56" height="42" rx="1.5" fill="#b98f66"/>${inside}`;
const PAGES = {
  table: sheet + '<rect x="-14" y="-19" width="28" height="5" fill="#1f9d83"/><path d="M-14-9h28M-14-4h28M-14 1h28M-14 6h28M-14 11h28M-14 16h28M-5-14v32M5-14v32" stroke="#c4cbe3" stroke-width=".7"/>',
  quote: sheet + '<rect x="-16.5" y="-22" width="33" height="9" rx="1.5" fill="#1f9d83"/>' + line(-9, 24) + line(-5, 20) + line(-1, 24) + line(3, 16),
  letter: sheet + line(-16, 12, '#333b66') + line(-11, 24) + line(-7, 20) + line(-3, 24) + line(1, 14) + '<path d="M-12 12q2-5 4 0t4 0 4 0 4 0" fill="none" stroke="#5b66e8" stroke-width="1.4"/>',
  invoice: sheet + '<rect x="-12" y="-18" width="8" height="4" fill="#5b66f5"/>' + line(-10, 18, '#333b66') + line(-4, 24) + line(0, 20) + line(4, 24) + '<rect x="3" y="12" width="10" height="4" fill="#262c58"/>',
  text: sheet + line(-16, 16, '#333b66') + [-10, -6, -2, 2, 6, 10, 14].map((y, i) => line(y, 24 - i % 3 * 4)).join(''),
  receipt: photo('<g transform="rotate(-8)"><rect x="-10" y="-17" width="20" height="34" fill="#fff"/><path d="M-7-12H6M-7-8H4M-7-4H6M-7 0H3" stroke="#555" stroke-width="1.4"/><rect x="-7" y="9" width="14" height="3" fill="#222"/></g>'),
  hills: '<rect x="-28" y="-21" width="56" height="42" rx="1.5" fill="#bfe0f5"/><circle cx="14" cy="-9" r="5" fill="#fff3c4"/><path d="M-28 8-10-8 6 8 14 1 28 12v7.5a1.500 1.500 0 0 1-1.500 1.500h-53a1.500 1.500 0 0 1-1.500-1.500z" fill="#5fa58d"/>',
  sea: '<rect x="-28" y="-21" width="56" height="42" rx="1.5" fill="#ffd9c2"/><circle cx="-6" cy="0" r="7" fill="#ff9d7a"/><path d="M-28 1h56v18.500a1.500 1.500 0 0 1-1.500 1.500h-53a1.500 1.500 0 0 1-1.500-1.500z" fill="#5b7fc4"/>',
};
const FOLDERS = [
  ['Downloads', [['text', 'Ticket', 'PDF'], ['hills', 'Wallpaper', 'PNG'], ['table', 'Timetable', 'PDF'], ['letter', 'Form', 'PDF'], ['text', 'Manual', 'PDF']]],
  ['Taxes', [['table', 'Summary', 'PDF'], ['invoice', 'Payslip', 'PDF'], ['receipt', 'Receipt', 'JPG'], ['letter', 'Letter', 'PDF'], ['text', 'Notes', 'TXT']]],
  ['Photos', [['hills', 'Hills', 'HEIC'], ['sea', 'Sunset', 'JPG'], ['hills', 'Valley', 'JPG'], ['sea', 'Harbour', 'HEIC'], ['hills', 'Walk', 'JPG']]],
  ['Work', [['text', 'Agenda', 'DOCX'], ['quote', 'Proposal', 'PDF'], ['table', 'Budget', 'XLSX'], ['letter', 'Contract', 'PDF'], ['text', 'Minutes', 'DOCX']]],
  ['Recipes', [['text', 'Pancakes', 'PDF'], ['text', 'Lentil soup', 'PDF'], ['quote', 'Menu', 'PDF'], ['text', 'Flatbread', 'PDF'], ['table', 'Shopping', 'PDF']]],
  ['Invoices', [['letter', 'Signed letter', 'PDF'], ['quote', 'Printer quote', 'PDF'], ['table', 'Costs 2026', 'PDF'], ['receipt', 'Receipt photo', 'JPG'], ['invoice', 'Invoice 1042', 'PDF']]],
];
const MIDDLE = 38, INNER = 130, OUTER = 236, SPREAD = [68, 34, 0, -34, -68];

const point = (r, a) => [r * Math.sin(a * Math.PI / 180), -r * Math.cos(a * Math.PI / 180)].map(n => +n.toFixed(1));
const wedge = (r0, r1, a, half) => {
  r0 += 11; r1 -= 11;
  const d0 = half - 11 / r0 * 57.3 - 1, d1 = half - 11 / r1 * 57.3 - 1;
  return `M${point(r0, a - d0)}L${point(r1, a - d1)}A${r1} ${r1} 0 0 1 ${point(r1, a + d1)}L${point(r0, a + d0)}A${r0} ${r0} 0 0 0 ${point(r0, a - d0)}Z`;
};

// at: centre in the hero. shown: folder whose files are out. on: what is under the pointer, such as 'd5', 'f3' or 'x'.
let at = [0, 0], shown = 5, on = '', open = true, moved = false, held = null, timer = 0;
const scale = () => parseFloat(getComputedStyle(box).getPropertyValue('--s')) || 1;

function draw(focus) {
  box.hidden = !open;
  if (!open) return;
  box.style.left = at[0] + 'px'; box.style.top = at[1] + 'px';
  let s = '';
  const hot = (d, soft) => `<path class="${soft ? 'soft' : 'hot'}" d="${d}"/>`;
  const button = (id, name, x, y, inside) => `<g class="item${on == id ? ' on' : ''}" data-id="${id}" role="button" tabindex="0" aria-label="${name}" transform="translate(${x},${y})">${inside}</g>`;
  FOLDERS.forEach(([name], i) => {
    const id = 'd' + i, [x, y] = point(87, i * 60);
    if (on == id || shown == i) s += hot(wedge(MIDDLE, INNER, i * 60, 30), on != id);
    s += button(id, `${name} folder`, x, y, `<g class="icon" transform="translate(0,-8)">${i ? FOLDER : DOWN}</g><text y="16">${name}</text>`);
    if (shown == i) FOLDERS[i][1].forEach(([look, title, kind], k) => {
      const f = 'f' + k, a = i * 60 + SPREAD[k], [fx, fy] = point(184, a);
      if (on == f) s += hot(wedge(INNER + 2, OUTER - 1, a, 17));
      s += button(f, `${title}, ${kind}`, fx, +(fy - 13).toFixed(1), `<g class="page">${PAGES[look]}</g><text y="37">${title}</text><text y="50" class="kind">${kind}</text>`);
    });
  });
  s += button('x', 'Cancel', 0, 0, `<circle class="middle" r="${MIDDLE}"/><g class="icon" transform="translate(0,-8)">${CROSS}</g><text y="11" class="small">Cancel</text>`);
  box.classList.toggle('full', shown != null);
  box.querySelector('svg').innerHTML = s;
  if (focus) box.querySelector(`[data-id="${focus}"]`)?.focus();
}

function under(x, y) {  // what is at this place in the hero
  const dx = (x - at[0]) / scale(), dy = (y - at[1]) / scale(), r = Math.hypot(dx, dy);
  const a = (Math.atan2(dx, -dy) * 180 / Math.PI + 360) % 360;
  if (!open || r > (shown == null ? INNER : OUTER)) return '';
  if (r < MIDDLE) return 'x';
  if (r < INNER) return 'd' + Math.round(a / 60) % 6;
  const k = SPREAD.findIndex(d => Math.abs((a - shown * 60 - d + 540) % 360 - 180) < 17);
  return k < 0 ? 'ring' : 'f' + k;
}

function aim(id) {
  if (id == on) return;
  on = id; clearTimeout(timer);
  if (id[0] == 'd' && +id[1] != shown) timer = setTimeout(() => { shown = +id[1]; draw(); }, 320);
  draw();
}

const say = text => { tip.textContent = text; };
const again = () => matchMedia('(pointer:coarse)').matches ? 'Tap to see the wheel again.' : 'Press and hold to open the wheel again.';

function close() { clearTimeout(timer); open = false; held = null; on = ''; draw(); hero.classList.remove('busy'); }

function rest() {  // the wheel as it is when the page opens
  const h = hero.getBoundingClientRect(), r = spot.getBoundingClientRect();
  at = [r.left - h.left + r.width / 2, r.top - h.top + r.height / 2];
  open = true; shown = 5; win.hidden = true;
  on = hero.classList.contains('used') || matchMedia('(pointer:coarse)').matches ? '' : 'f3';  // the drawn pointer rests on this file
  draw();
}

function showWindow(title, inside, text) {
  win.querySelector('b').textContent = title;
  win.querySelector('div').innerHTML = inside;
  win.hidden = false;
  const w = win.offsetWidth / 2 + 12, h = win.offsetHeight / 2 + 12;
  win.style.left = Math.min(Math.max(at[0], w), hero.clientWidth - w) + 'px';
  win.style.top = Math.min(Math.max(at[1], h), hero.clientHeight - h) + 'px';
  say(text + ' ' + again());
}

function choose(id) {
  const folder = FOLDERS[shown], picked = id[0] == 'd' && FOLDERS[+id[1]];
  close();
  if (picked) {
    const files = picked[1].map(([look, title]) => `<figure><svg viewBox="-30 -26 60 52" aria-hidden="true">${PAGES[look]}</svg><figcaption>${title}</figcaption></figure>`);
    showWindow(picked[0], `<section>${files.join('')}</section>`, `That opened ${picked[0]}.`);
  } else if (id[0] == 'f') {
    const [look, title, kind] = folder[1][+id[1]];
    showWindow(`${title}.${kind.toLowerCase()}`, `<svg class="big" viewBox="-30 -24 60 48" aria-hidden="true">${PAGES[look]}</svg>`, `That opened ${title}.`);
  } else say('Closed. ' + again());
}

function openAt(x, y) {
  const r = INNER * scale() + 8, keep = (v, size) => Math.min(Math.max(v, r), size - r);
  at = [keep(x, hero.clientWidth), keep(y, hero.clientHeight)];
  open = true; shown = null; on = ''; moved = false; win.hidden = true;
  hero.classList.add('busy');
  draw();
}

const place = e => { const h = hero.getBoundingClientRect(); return [e.clientX - h.left, e.clientY - h.top]; };
let last = null;
hero.addEventListener('pointerdown', e => {
  if (e.pointerType == 'touch' || e.button || e.ctrlKey || e.target.closest('a')) return;
  e.preventDefault();
  hero.classList.add('used');
  const [x, y] = place(e), id = under(x, y);
  held = { x, y, inside: !!id };
  if (id) moved = true;
  else { openAt(x, y); say('Keep holding, point at a folder, and let go.'); }
  hero.setPointerCapture(e.pointerId);
});
hero.addEventListener('pointermove', e => {
  if (e.pointerType == 'touch') return;
  last = place(e);
  const [x, y] = last;
  if (held && Math.hypot(x - held.x, y - held.y) > 6) moved = true;
  if (!open || (held && !moved)) return;
  if (!held && !hero.classList.contains('used') && !under(x, y)) return;
  hero.classList.add('used');
  aim(under(x, y));
});
hero.addEventListener('pointerup', e => {
  if (e.pointerType == 'touch' || !held) return;
  const id = under(...place(e));
  held = null; hero.classList.remove('busy');
  if (!moved) say('The wheel stays open after a quick click. Point at a folder and click.');
  else if (id != 'ring') choose(id || 'x');
});
hero.addEventListener('pointercancel', () => { if (held) close(); });

// Fingers tap instead of holding, so the page still scrolls.
hero.addEventListener('click', e => {
  if (e.pointerType != 'touch' || e.target.closest('a')) return;
  hero.classList.add('used');
  if (!open) { rest(); say('Tap a folder to see its newest files.'); return; }
  const id = under(...place(e));
  if (id[0] == 'd' && +id[1] != shown) { shown = +id[1]; draw(); say(`These are the newest files in ${FOLDERS[shown][0]}. Tap one, or tap the folder to open it.`); }
  else if (id && id != 'ring') choose(id);
});

// Tab and Return work too, and so does Whirlet's own shortcut.
box.addEventListener('keydown', e => {
  const id = e.target.dataset?.id;
  if (!id || (e.key != 'Enter' && e.key != ' ')) return;
  e.preventDefault();
  hero.classList.add('used');
  if (id[0] == 'd' && +id[1] != shown) { shown = +id[1]; draw(id); say(`These are the newest files in ${FOLDERS[shown][0]}. Press Return again to open the folder.`); }
  else { choose(id); hero.focus({ preventScroll: true }); }
});
let keys = false;
addEventListener('keydown', e => {
  if (e.key == 'Escape' && open && hero.classList.contains('used')) { close(); say('Closed. ' + again()); }
  if (e.code != 'KeyW' || !e.ctrlKey || !e.altKey || e.metaKey || e.repeat || keys || !last) return;
  const h = hero.getBoundingClientRect();
  if (h.bottom < 200) return;
  e.preventDefault();
  keys = true; hero.classList.add('used');
  openAt(...last); held = { x: at[0], y: at[1] };
});
addEventListener('keyup', () => {
  if (!keys) return;
  keys = false; held = null; hero.classList.remove('busy');
  if (moved && on != 'ring') choose(on || 'x');
});

let width = 0;
new ResizeObserver(() => { if (hero.clientWidth != width) { width = hero.clientWidth; rest(); } }).observe(hero);
document.fonts?.ready.then(() => { if (!hero.classList.contains('used')) rest(); });
tip.hidden = false;
say(matchMedia('(pointer:coarse)').matches ? 'Try it: tap a folder' : 'Try it: press and hold anywhere here');

for (const b of document.querySelectorAll('.copy-line')) b.addEventListener('click', async () => {
  try { await navigator.clipboard.writeText(b.previousElementSibling.textContent); b.textContent = 'Copied'; }
  catch { b.textContent = 'Select and copy'; getSelection().selectAllChildren(b.previousElementSibling); }
  setTimeout(() => { b.textContent = 'Copy'; }, 2000);
});
}
