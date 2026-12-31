const $ = (s, r = document) => r.querySelector(s), $$ = (s, r = document) => [...r.querySelectorAll(s)];
const calm = matchMedia('(prefers-reduced-motion:reduce)').matches;
const clamp = (v, a, b) => Math.min(b, Math.max(a, v));
const el = (tag, cls, text) => { const e = document.createElement(tag); if (cls) e.className = cls; if (text != null) e.textContent = text; return e; };
const MEDIA = new URL('media/', import.meta.url).href;
const time = s => `${Math.floor(s / 60)}:${String(Math.floor(s % 60)).padStart(2, '0')}`;

/* What's on screen: things run only while you can see them. */
const seen = new Map();
const eye = new IntersectionObserver(list => list.forEach(e => { const s = seen.get(e.target); s.on = e.isIntersecting; s.change?.(s.on); }), { rootMargin: '120px' });
function watch(target, change) { const s = { on: false, change }; seen.set(target, s); eye.observe(target); return s; }
const autoplay = v => watch(v, on => { if (calm) return; on ? v.play().catch(() => {}) : v.pause(); });
const ticks = [];
(function loop(t) { for (const f of ticks) f(t || 0); requestAnimationFrame(loop); })();

/* ── The first screen is a sheet you can cut open ── */
{
  const hero = $('#hero'), sheet = $('.sheet'), box = $('.pieces'), blade = $('.blade'), tape = $('#tape'), hint = $('.hint span');
  let W, H, pieces = [], cuts = 0, gone = false;
  autoplay($('.under'));

  // Stretch each line to the full width, the way a clip is stretched on a timeline.
  function set() {
    W = hero.clientWidth; H = hero.clientHeight;
    sheet.innerHTML = (W < H * .85 ? ['You', 'film.', 'It cuts.'] : ['You film.', 'It cuts.']).map(l => `<span class="ln">${l}</span>`).join(' ');
    const foot = $('.foot').offsetHeight, top = W < 700 ? 92 : 118, lines = $$('.ln', sheet), room = H - foot - top - 24, x = parseFloat(getComputedStyle(lines[0]).left), wide = W - x * 2;
    const size = Math.min(room / lines.length / .8, W * .5);
    lines.forEach((l, i) => {
      l.style.fontSize = size + 'px';
      let lo = 50, hi = 150;
      for (let k = 0; k < 9; k++) { const mid = (lo + hi) / 2; l.style.fontStretch = mid + '%'; l.offsetWidth > wide ? hi = mid : lo = mid; }
      l.style.fontStretch = lo + '%';
      const f = Math.min(1, wide / l.offsetWidth); l.style.fontSize = size * f + 'px';
      const h = size * .8; l.style.top = top + i * h + (h - size * f * .8) / 2 + 'px';
    });
  }
  function make(poly, x, y) {
    const e = el('div', 'piece'), face = el('div', 'face');
    face.innerHTML = sheet.innerHTML;
    const pts = poly.map(p => p.map(n => n.toFixed(1)));
    e.style.clipPath = `polygon(${pts.map(p => p[0] + 'px ' + p[1] + 'px').join(',')})`;
    e.innerHTML = `<svg><polygon points="${pts.map(p => p.join()).join(' ')}"/></svg>`;
    e.prepend(face); box.append(e);
    return { poly, x, y, e };
  }
  const place = p => p.e.style.transform = `translate(${p.x}px,${p.y}px)`;
  function heal() {
    gone = false; cuts = 0; tape.hidden = true; box.textContent = '';
    pieces = [make([[-90, -90], [W + 90, -90], [W + 90, H + 90], [-90, H + 90]], 0, 0)];
    hint.textContent = 'Drag across the page to cut it.';
  }
  const area = p => Math.abs(p.reduce((s, a, i) => { const b = p[(i + 1) % p.length]; return s + a[0] * b[1] - b[0] * a[1]; }, 0)) / 2;
  function cut(a, b) {
    const len = Math.hypot(b[0] - a[0], b[1] - a[1]); if (len < 30 || gone) return;
    const n = [-(b[1] - a[1]) / len, (b[0] - a[0]) / len], next = [], gap = clamp(Math.min(W, H) * .075, 30, 72);
    for (const p of pieces) {
      const d = p.poly.map(q => (q[0] + p.x - a[0]) * n[0] + (q[1] + p.y - a[1]) * n[1]), one = [], two = [];
      p.poly.forEach((q, i) => {
        const j = (i + 1) % p.poly.length, r = p.poly[j];
        (d[i] >= 0 ? one : two).push(q);
        if (d[i] >= 0 !== d[j] >= 0) { const t = d[i] / (d[i] - d[j]), m = [q[0] + (r[0] - q[0]) * t, q[1] + (r[1] - q[1]) * t]; one.push(m); two.push(m); }
      });
      const parts = [[one, 1], [two, -1]].filter(([q]) => q.length > 2 && area(q) > 200);
      if (parts.length === 2) { p.e.remove(); for (const [q, s] of parts) { const m = make(q, p.x, p.y); place(m); next.push([m, s]); } }
      else next.push([p, d.reduce((s, v) => s + v, 0) > 0 ? 1 : -1]);
    }
    pieces = next.map(([p]) => p);
    box.offsetWidth;
    for (const [p, s] of next) { p.x += n[0] * s * gap / 2; p.y += n[1] * s * gap / 2; place(p); }
    // The blade runs the whole width of the sheet, whatever length you drew.
    const g = Math.atan2(b[1] - a[1], b[0] - a[0]), far = Math.hypot(W, H);
    if (!calm) blade.animate([{ opacity: 1, transform: `translate(${a[0] - Math.cos(g) * far}px,${a[1] - Math.sin(g) * far}px) rotate(${g}rad) scaleX(4)` }, { opacity: 1, transform: `translate(${b[0] + Math.cos(g) * far}px,${b[1] + Math.sin(g) * far}px) rotate(${g}rad) scaleX(9)` }], { duration: 420, easing: 'ease-in' });
    cuts++; tape.hidden = cuts < 2;
    if (cuts > 6) return fall();
    hint.textContent = cuts === 1 ? 'Drag across the page to cut it.' : cuts < 5 ? `${cuts} cuts. Keep going.` : 'It’s about to fall apart.';
  }
  function fall() {
    gone = true; hint.textContent = 'Nailed it. One take.';
    setTimeout(() => pieces.forEach(p => { const c = p.poly.reduce((s, q) => [s[0] + q[0] / p.poly.length, s[1] + q[1] / p.poly.length], [0, 0]); p.e.style.transformOrigin = `${c[0]}px ${c[1]}px`; p.e.classList.add('drop'); p.e.style.transitionDelay = Math.random() * .35 + 's'; p.e.style.transform = `translate(${p.x + (Math.random() - .5) * 260}px,${H * 1.5}px) rotate(${(Math.random() - .5) * 90}deg)`; }), 380);
  }
  const at = e => { const r = hero.getBoundingClientRect(); return [e.clientX - r.left, e.clientY - r.top]; };
  let from = null;
  hero.addEventListener('pointerdown', e => { if (e.button || e.target.closest('a,button')) return; from = at(e); });
  addEventListener('pointermove', e => {
    if (!from) return; const p = at(e), l = Math.hypot(p[0] - from[0], p[1] - from[1]);
    blade.style.cssText = `opacity:1;transform:translate(${from[0]}px,${from[1]}px) rotate(${Math.atan2(p[1] - from[1], p[0] - from[0])}rad) scaleX(${l / 100})`;
  });
  addEventListener('pointerup', e => { if (!from) return; const a = from; from = null; blade.style.opacity = 0; const b = at(e); stop(); if (Math.hypot(b[0] - a[0], b[1] - a[1]) < 30) { const g = (Math.random() - .5) * 2.4; cut([a[0] - 99 * Math.cos(g), a[1] - 99 * Math.sin(g)], [a[0] + 99 * Math.cos(g), a[1] + 99 * Math.sin(g)]); } else cut(a, b); });
  addEventListener('pointercancel', () => { from = null; blade.style.opacity = 0; });
  let first; const stop = () => clearTimeout(first);
  tape.onclick = () => { stop(); heal(); };
  document.fonts.load('900 100px Anybody').finally(() => {
    set(); hero.classList.add('live'); heal();
    first = setTimeout(() => cut([0, H * .74], [W, H * .2]), calm ? 0 : 900);
    let w = W, h = H; addEventListener('resize', () => { if (hero.clientWidth === w && Math.abs(hero.clientHeight - h) < 90) return; w = hero.clientWidth; h = hero.clientHeight; const was = cuts; set(); heal(); if (was) cut([0, H * .74], [W, H * .2]); });
  });
}

/* ── The first cut: MANIAIC's real decisions about a real 59-second test take ── */
{
  // Loudness every 0.2 s, and the stretches each version keeps, both read out of the project.
  const LOUD = 'cb7ef3ffdfec40000004eedda3ea800000eefdcfdcffefcc630000bededb21da4cfca600007bfedbfcfdc60003ecedbeaccda20000ecdbbbfaccdb10000efcfeccebd51eccfb7200000000000000000fcc2ecdfb5000008cebad71fccbd930001ffdd73f92fffdcddc820000fee952ccac41eefbc920008dcdddb60000000eecb61fccaa500000000decddffdecc1cddc96000000';
  const KEEP = {
    tight: [[0, .67], [1.23, 2.77], [3.83, 6.23], [6.7, 10.07], [12.17, 13.67], [14.73, 16.9], [21.17, 23.5], [24.53, 27.97], [31.67, 33.67], [34.77, 37.5], [38.43, 39.73], [40.33, 42.37], [43.13, 46.87], [47.57, 49], [50.43, 52.67], [54.63, 58.3]],
    story: [[0, .67], [1.23, 2.9], [3.7, 10.23], [12.1, 13.83], [14.63, 17.07], [21.07, 23.67], [24.4, 28.1], [31.57, 33.8], [34.67, 37.63], [38.33, 39.73], [40.33, 42.5], [43, 47], [47.47, 49.17], [50.33, 52.83], [54.53, 58.3]],
    natural: [[0, 3.13], [3.57, 10.47], [12.1, 14.07], [14.5, 17.3], [20.9, 23.9], [24.27, 28.33], [31.4, 34.03], [34.53, 37.87], [38.2, 49.4], [50.2, 53.07], [54.4, 58.3]],
  };
  const SAID = [
    [6.92, 'This desert is the quietest place I have ever filmed.'],
    [10.5, 'You can hear your own.', 'False start', [10.5, 12.05]],
    [12.54, 'Sorry, you can hear.'],
    [14.97, 'You can hear your own heart beat out here.'],
    [17.4, 'It took us 12 days to walk to the gate.', 'Repeated later', [17.35, 20.85], 'Check this. The two takes give different numbers.'],
    [21.39, 'It took us 14 days to walk to the gate.', '', [21.17, 23.5]],
    [24.74, 'By noon, the sand is too hard to touch.'],
    [26.96, 'So we moved that night.'],
    [31.95, 'Hang on, is the red light on?'],
  ];
  const FIRST = 4, SECOND = 5, back = new Set(); let which = 'raw', swapped = false;
  const inside = (list, t) => list.some(([a, b]) => t >= a && t < b);
  const kept = t => { // Does this moment stay, after whatever you've put back?
    if (which === 'raw') return true;
    for (const [i, r] of SAID.entries()) if (r[3] && inside([r[3]], t)) { if (i === SECOND) { if (swapped) return false; } else if (back.has(i) || i === FIRST && swapped) return true; }
    return inside(KEEP[which], t);
  };
  const upTo = end => { let s = 0; for (let t = .01; t < end; t += .02) if (kept(t)) s += .02; return s; };

  const list = $('#script'), tabs = $('#cuts'), full = Object.fromEntries($$('button', tabs).map(b => [b.dataset.cut, $('b', b).textContent]));
  const rows = SAID.map(([at, text, why, span, check], i) => {
    const li = el('li'), stamp = el('time'), p = el('p', '', text), box = el('div'); li.append(stamp, p, box); list.append(li);
    return { li, stamp, box, at, why, check, i };
  });
  const act = (row, text, f) => { const b = el('button', '', text); b.onclick = () => { f(); show(); ($('button', row) || $('[aria-pressed=true]', tabs)).focus({ preventScroll: true }); }; return b; };
  function show() {
    for (const r of rows) {
      const stays = kept(r.at + .4), out = which !== 'raw' && !stays; r.li.className = out ? 'out' : ''; r.stamp.textContent = out ? '' : time(which === 'raw' ? r.at : upTo(r.at)); r.box.replaceChildren();
      if (out && r.check) r.box.append(el('strong', '', r.check));
      if (out && r.i !== SECOND) { r.box.append(el('span', '', r.why), act(r.box, 'Put back', () => back.add(r.i))); if (r.i === FIRST) r.box.append(act(r.box, 'Use this take', () => { swapped = true; back.delete(FIRST); })); }
      if (out && r.i === SECOND) r.box.append(el('span', '', 'You picked the other take'), act(r.box, 'Use this take', () => swapped = false));
      if (which !== 'raw' && back.has(r.i)) r.box.append(el('span', '', 'You put this back'), act(r.box, 'Take it out again', () => back.delete(r.i)));
    }
    $$('button', tabs).forEach(b => { const on = b.dataset.cut === which; b.setAttribute('aria-pressed', on); $('b', b).textContent = on && (back.size || swapped) && which !== 'raw' ? time(upTo(59.2)) : full[b.dataset.cut]; });
    $('.key').style.opacity = which === 'raw' ? 1 : 0; moving = true;
  }
  tabs.onclick = e => { const b = e.target.closest('button'); if (b) { clearTimeout(soon); which = b.dataset.cut; show(); } };

  // The strip: what's taken out glows, then the gaps close up.
  const c = $('#wave'), g = c.getContext('2d'), bins = [...LOUD].map((h, i) => ({ v: parseInt(h, 16) / 15, t: (i + .5) * .2, w: 1 })); let moving = true, soon;
  const s = watch(c, on => { if (on) moving = true; });
  ticks.push(() => {
    if (!s.on || !moving) return; moving = false;
    const d = Math.min(devicePixelRatio, 2), W = Math.round(c.clientWidth * d), H = Math.round(c.clientHeight * d); if (c.width !== W || c.height !== H) { c.width = W; c.height = H; }
    g.clearRect(0, 0, W, H); const u = W / bins.length; let x = 0, run = null;
    const flush = () => { if (!run) return; const w = x - run.x; if (w > d) { g.fillStyle = run.keep ? '#24465a' : '#4b3a22'; g.beginPath(); g.roundRect(run.x, 0, Math.max(1, w - 1.5 * d), H, Math.min(5 * d, w / 2)); g.fill(); } run = null; };
    const marks = [];
    for (const b of bins) {
      const to = kept(b.t) ? 1 : 0; b.w = calm ? to : b.w + (to - b.w) * .13; if (Math.abs(to - b.w) < .004) b.w = to; else moving = true;
      const keep = which === 'raw' ? inside(KEEP.story, b.t) : !!to; if (!run || run.keep !== keep) { flush(); run = { x, keep }; }
      if (b.w > .02) marks.push([x, u * b.w, b.v, keep]); x += u * b.w;
    }
    flush();
    for (const [mx, w, v, keep] of marks) { g.fillStyle = keep ? '#8cc6e4' : '#ffb454'; const h = Math.max(2 * d, v * H * .78); g.fillRect(mx, (H - h) / 2, Math.max(.6, w * .56), h); }
  });
  addEventListener('resize', () => moving = true);
  show();
  const once = new IntersectionObserver(l => { if (l[0].isIntersecting) { once.disconnect(); soon = setTimeout(() => { which = 'story'; show(); }, calm ? 0 : 1500); } }, { rootMargin: '0px 0px -30% 0px' });
  once.observe(c);
}

/* ── The film of the chat, with its three notes as chapters ── */
{
  const v = $('#film'), hold = $('#hold'), cues = $$('#cues button'), at = cues.map(b => +b.dataset.at), tall = matchMedia('(max-width:700px)');
  let held = calm; const label = () => { hold.textContent = v.paused ? 'Play' : 'Pause'; hold.ariaLabel = v.paused ? 'Play the film' : 'Pause the film'; };
  const load = () => { const n = tall.matches ? 'notes-tall' : 'notes', t = v.currentTime; v.poster = MEDIA + n + '.jpg'; v.src = MEDIA + n + '.mp4'; if (t) v.currentTime = t; };
  load(); tall.onchange = load; v.loop = true;
  const s = watch(v, on => { if (on && !held) v.play().catch(() => {}); if (!on) v.pause(); });
  const flip = () => { held = !v.paused; held ? v.pause() : v.play().catch(() => {}); };
  hold.onclick = v.onclick = flip; v.onplay = v.onpause = label; label();
  cues.forEach((b, i) => b.onclick = () => { held = false; v.currentTime = at[i] + .01; v.play().catch(() => {}); const r = v.getBoundingClientRect(); if (r.top < 0 || r.bottom - r.height * .4 > innerHeight) v.scrollIntoView({ block: 'center', behavior: calm ? 'auto' : 'smooth' }); });
  ticks.push(() => { if (!s.on) return; const t = v.currentTime, end = v.duration || 40.07; cues.forEach((b, i) => { const a = at[i], z = at[i + 1] ?? end, on = t >= a && t < z && (t > 0 || !v.paused); b.style.setProperty('--p', t >= z ? 1 : clamp((t - a) / (z - a), 0, 1)); b.toggleAttribute('aria-current', on); if (on) b.setAttribute('aria-current', 'true'); }); });
}

/* ── The editor, one part at a time ── */
{
  const VIEWS = {
    script: ['Delete words and the video follows. The flagged line is waiting for a decision about twelve days or fourteen.', 'The Script panel lists what was said. Lines that were cut are struck through, with their reasons. One is marked Check this', '0 0'],
    colour: ['Effects are shown on your own shot before you pick one. Wheels, curves and scopes are on the right.', 'A panel of effects shown on the shot, a graded picture of a hooded figure in a desert, and three colour wheels', '100% 0'],
    mixer: ['A channel for each kind of sound. This mix was matched to YouTube’s loudness.', 'The sound library, and the mixer with faders, EQ, compression, gate and de-esser for the voice and the music', '0 100%'],
    capt: ['Every caption is a line you can retype, split, join or restyle.', 'The Captions panel with timed lines, and a caption lit up word by word over the desert', '0 0'],
  };
  const tabs = $$('#views button'), view = $('#view'), img = $('img', view), cap = $('figcaption', view);
  function show(b, focus) {
    const [text, alt, at] = VIEWS[b.dataset.v]; tabs.forEach(o => { o.setAttribute('aria-selected', o === b); o.tabIndex = o === b ? 0 : -1; });
    img.src = `${MEDIA}app-${b.dataset.v}.webp`; img.alt = alt; img.style.setProperty('--at', at); cap.textContent = text; view.setAttribute('aria-labelledby', b.id); if (focus) b.focus();
  }
  tabs.forEach((b, i) => { b.onclick = () => show(b); b.onkeydown = e => { const n = { ArrowRight: i + 1, ArrowLeft: i - 1, Home: 0, End: tabs.length - 1 }[e.key]; if (n != null) { e.preventDefault(); show(tabs[(n + tabs.length) % tabs.length], true); } }; });
  show(tabs[0]);
  const near = watch(view, on => { if (on) { near.change = null; for (const k in VIEWS) new Image().src = `${MEDIA}app-${k}.webp`; } });
}

/* ── Clips that play while you can see them ── */
autoplay($('#short')); autoplay($('#last'));

/* ── Wear it: one video holds both versions, so they can't drift apart ── */
{
  const box = $('#wipe'), c = $('#face'), g = c.getContext('2d'), v = el('video'); Object.assign(v, { muted: true, loop: true, playsInline: true, preload: 'none' });
  let to = .5, x = .5, touched = false;
  const s = watch(box, on => { if (!on) return v.pause(); if (!v.src) { v.src = MEDIA + 'explorer.mp4'; if (calm) { v.preload = 'auto'; v.currentTime = 4; } } if (!calm) v.play().catch(() => {}); });
  const move = e => { touched = true; const r = box.getBoundingClientRect(); to = clamp((e.clientX - r.left) / r.width, 0, 1); }; box.onpointermove = move; box.onpointerdown = move;
  ticks.push(t => {
    if (!s.on || v.readyState < 2) return;
    const d = Math.min(devicePixelRatio, 2), W = Math.round(box.clientWidth * d), H = Math.round(box.clientHeight * d); if (c.width !== W || c.height !== H) { c.width = W; c.height = H; }
    if (!touched && !calm) to = .5 + Math.sin(t / 1500) * .2; x += (to - x) * (calm ? 1 : .14);
    const vw = 1280, vh = 720, k = Math.max(W / vw, H / vh), sw = W / k, sh = H / k, sx = (vw - sw) / 2, sy = (vh - sh) * .2, lean = H * .16, X = x * (W + lean * 2) - lean;
    g.drawImage(v, sx, sy, sw, sh, 0, 0, W, H);
    g.save(); g.beginPath(); g.moveTo(X + lean, 0); g.lineTo(W + 9, 0); g.lineTo(W + 9, H); g.lineTo(X - lean, H); g.clip(); g.drawImage(v, sx, vh + sy, sw, sh, 0, 0, W, H); g.restore();
    g.strokeStyle = '#ffb454'; g.lineWidth = 4 * d; g.beginPath(); g.moveTo(X + lean, 0); g.lineTo(X - lean, H); g.stroke();
  });
}

/* ── Small things ── */
{
  const d = $('#cinema'), v = $('video', d);
  $$('[data-trailer]').forEach(b => b.onclick = () => { d.showModal(); v.currentTime = 0; v.play().catch(() => {}); });
  $('[data-close]').onclick = () => d.close(); d.onclick = e => { if (e.target === d) d.close(); }; d.onclose = () => v.pause();
  $$('[data-copy]').forEach(b => b.onclick = async () => { const t = $('code', b.parentElement).textContent; try { await navigator.clipboard.writeText(t); b.textContent = 'Copied'; } catch { getSelection().selectAllChildren($('code', b.parentElement)); b.textContent = 'Selected. Press ⌘C'; } setTimeout(() => b.textContent = 'Copy', 1800); });
}
