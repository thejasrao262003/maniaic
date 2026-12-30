const $ = (s, r = document) => r.querySelector(s), $$ = (s, r = document) => [...r.querySelectorAll(s)];
const calm = matchMedia('(prefers-reduced-motion:reduce)').matches;
const clamp = (v, a, b) => Math.min(b, Math.max(a, v));
const wait = ms => new Promise(r => setTimeout(r, calm ? 0 : ms));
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
  const hero = $('#hero'), sheet = $('.sheet'), box = $('.pieces'), blade = $('.blade'), tape = $('#tape'), hint = $('.hint');
  let W, H, pieces = [], cuts = 0, gone = false, seed = 0;
  autoplay($('.under'));

  // Stretch each line to the full width, the way a clip is stretched on a timeline.
  function set() {
    W = hero.clientWidth; H = hero.clientHeight;
    sheet.innerHTML = (W < H * .85 ? ['You', 'film.', 'It cuts.'] : ['You film.', 'It cuts.']).map(l => `<span class="ln">${l}</span>`).join(' ');
    const foot = $('.foot').offsetHeight, top = 92, lines = $$('.ln', sheet), room = H - foot - top - 24, x = parseFloat(getComputedStyle(lines[0]).left), wide = W - x * 2;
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
    hint.innerHTML = '<b>This page is footage.</b> Drag across it to cut it open.';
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
    cuts++; tape.hidden = false;
    if (cuts > 6) return fall();
    hint.innerHTML = cuts === 1 ? '<b>One cut.</b> Keep going.' : `<b>${cuts} cuts.</b> ${7 - cuts} more and it falls apart.`;
  }
  function fall() {
    gone = true; hint.innerHTML = '<b>Nailed it.</b> One take.';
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
  const angles = [[0, .16, 1, .62], [.28, 0, .52, 1], [0, .5, 1, .3], [.86, 0, .6, 1], [0, .82, 1, .5], [.1, 0, .3, 1]];
  $('#slice').onclick = () => { stop(); if (gone) heal(); const g = angles[seed++ % angles.length]; cut([g[0] * W, g[1] * H], [g[2] * W, g[3] * H]); };
  tape.onclick = () => { stop(); heal(); };
  document.fonts.load('900 100px Anybody').finally(() => {
    set(); hero.classList.add('live'); heal();
    first = setTimeout(() => cut([0, H * .74], [W, H * .2]), calm ? 0 : 900);
    let w = W, h = H; addEventListener('resize', () => { if (hero.clientWidth === w && Math.abs(hero.clientHeight - h) < 90) return; w = hero.clientWidth; h = hero.clientHeight; const was = cuts; set(); heal(); if (was) cut([0, H * .74], [W, H * .2]); });
  });
}

/* ── Headlines are trimmed wider as they come in ── */
const flex = $$('h2.flex').map(h => ({ h, s: watch(h), most: 150 }));
const trim = (h, w) => { h.style.setProperty('--w', w + '%'); h.style.setProperty('--ls', (-.035 * (w - 50) / 100).toFixed(4) + 'em'); };
function roomy() { // The widest each headline can go before it runs out of page.
  for (const f of flex) { const p = f.h.parentElement, c = getComputedStyle(p), wide = p.clientWidth - parseFloat(c.paddingLeft) - parseFloat(c.paddingRight); let lo = 50, hi = 150; trim(f.h, 150); if (f.h.offsetWidth > wide) { for (let i = 0; i < 8; i++) { const m = (lo + hi) / 2; trim(f.h, m); f.h.offsetWidth > wide ? hi = m : lo = m; } f.most = Math.floor(lo); } else f.most = 150; f.h.dataset.w = ''; trim(f.h, Math.min(f.most, 110)); }
}
document.fonts.load('900 100px Anybody').finally(roomy); addEventListener('resize', roomy);
function widen() {
  for (const { h, s, most } of flex) if (s.on) {
    const top = h.getBoundingClientRect().top / innerHeight, w = calm ? Math.min(110, most) : Math.round(most - (most - 50) * clamp((top - .12) / .8, 0, 1));
    if (h.dataset.w != w) { h.dataset.w = w; trim(h, w); }
  }
}

/* ── Cut it: this section edits itself ── */
{
  const S = 'story', T = 'tight', N = 'natural';
  const lines = [
    ['Hi, I’m, umm… hi.', 3, 'False start'],
    ['MANIAIC is a free, uhh, video edit… sorry.', 4, 'Repeated later'],
    ['Wait. Can we start again?', 3, 'Not for the viewer'],
    ['You film the way everybody films: badly, forty times.', 4, 0, [T, S, N]],
    ['MANIAIC finds the takes that worked.', 3, 0, [T, S, N]],
    ['It finds the, the good ones. The ones that worked.', 4, 'Said again in other words'],
    ['Umm.', 1, 'Filler word'],
    ['It cuts the rest: the false starts, the repeats, the silence.', 5, 0, [S, N]],
    ['Is the red light on?', 2, 'Not for the viewer'],
    ['Then it hands you a real timeline to finish on.', 4, 0, [T, S, N]],
    ['Take thirty-seven, by the way.', 3, 'Only in Natural', [N]],
    ['Was that okay? That felt okay.', 6, 'Not for the viewer'],
  ];
  const list = $('#script'), bar = $('#bar'), clock = $('#clock'), form = $('#cutform'), put = new Set();
  let which = S, done = false, busy = false, shown = 42;
  const rows = lines.map(([text, d, why, keep = []], i) => {
    const li = el('li', why ? 'bad' : ''), box = el('div'), p = el('p'), small = el('small'), back = el('button', '', 'Put back'), tick = el('i', why ? 'bad' : '');
    p.append(el('span', '', text)); small.append(el('b', '', why || 'Kept'), back); box.append(p, small); li.append(box); list.append(li);
    tick.style.setProperty('--d', d); bar.append(tick);
    back.onclick = () => { put.has(i) ? put.delete(i) : put.add(i); show(); };
    return { li, tick, d, why, keep, back };
  });
  const kept = (r, i) => put.has(i) || r.keep.includes(which);
  function count(to) {
    const a = shown, t0 = performance.now(); shown = to;
    if (calm) { clock.textContent = time(to); return; }
    (function f(t) { if (shown !== to) return; const k = clamp((t - t0) / 700, 0, 1); clock.textContent = time(a + (to - a) * (1 - (1 - k) ** 3)); if (k < 1) requestAnimationFrame(f); })(t0);
  }
  function show() {
    const why = $('#why').checked; let sum = 0;
    rows.forEach((r, i) => {
      const k = kept(r, i); if (k) sum += r.d;
      r.li.classList.toggle('bad', !k || put.has(i)); r.li.classList.toggle('struck', !k); r.li.classList.toggle('gone', !k && !why); r.li.inert = !k && !why;
      r.tick.classList.toggle('gone', !k); r.back.textContent = put.has(i) ? 'Cut it again' : 'Put back';
      if (r.li.querySelector('b').textContent === 'Kept' && !k) r.li.querySelector('b').textContent = 'Left out of Tight';
    });
    $('#script').parentElement.classList.toggle('why', why);
    $$('#cuts button').forEach(b => b.setAttribute('aria-pressed', b.dataset.cut === which));
    count(sum);
  }
  async function run() {
    if (busy || done) return; busy = true; form.classList.remove('idle');
    for (const r of rows) if (!r.keep.includes(S)) { r.li.classList.add('struck'); await wait(130); }
    await wait(420);
    done = true; show();
    $('#clocknote').textContent = 'after the cut'; $('#cuts').hidden = $('#whybox').hidden = false; $('#cutsay').value = 'Done. 8 lines out.'; $('button', form).textContent = '↺'; $('button', form).ariaLabel = 'Bring back the raw recording';
    busy = false;
  }
  function raw() {
    done = false; put.clear(); which = S; $('#why').checked = false;
    rows.forEach(r => { r.li.className = r.why ? 'bad' : ''; r.li.inert = false; r.tick.classList.remove('gone'); });
    list.parentElement.classList.remove('why'); count(42); $('#clocknote').textContent = 'raw recording'; $('#cuts').hidden = $('#whybox').hidden = true; $('#cutsay').value = 'Cut every bad take'; $('button', form).textContent = '↑'; $('button', form).ariaLabel = 'Send'; form.classList.add('idle');
  }
  form.classList.add('idle');
  form.onsubmit = e => { e.preventDefault(); done ? raw() : run(); };
  $('#why').onchange = show;
  $('#cuts').onclick = e => { const b = e.target.closest('button'); if (b) { which = b.dataset.cut; show(); } };
  // If you only scroll, it cuts itself once you've had time to read the start.
  const once = new IntersectionObserver(l => { if (l[0].isIntersecting) { once.disconnect(); setTimeout(run, 1900); } }, { rootMargin: '0px 0px -55% 0px' });
  once.observe(list);
}

/* ── A video with a colour grade, drawn by the graphics chip ── */
const FRAG = `precision highp float;varying vec2 p;uniform sampler2D t;uniform vec2 fit;uniform vec3 tint;uniform float light,sat,night,snow,flip,time,warm,grain,ratio;
float h(vec2 q){return fract(sin(dot(q,vec2(127.1,311.7)))*43758.5453);}
void main(){vec2 u=p-.5;u.x*=mix(1.,-1.,flip);vec3 c=texture2D(t,u*fit+.5).rgb;float l=dot(c,vec3(.3,.59,.11));
c=mix(vec3(l),c,sat);c*=1.+tint;c=pow(max(c,0.),vec3(exp2(-light)));
vec3 n=mix(vec3(.004,.015,.09),vec3(.55,.8,1.),pow(l,1.25));n=mix(n,vec3(0.02,.16,.75)*(.35+l),.42);c=mix(c,n,night);
c=mix(c,c*vec3(1.16,.98,.72)+vec3(.05,.015,0.),warm);
if(snow>.01){vec2 s=vec2((p.x-.5)*ratio,p.y);for(int i=0;i<4;i++){float k=float(i),z=5.+k*4.;vec2 g=s*z;g.y+=time*(1.1+.35*k);g.x+=sin(time*.6+k*2.+floor(g.y)*1.7)*.22;vec2 id=floor(g),f=fract(g)-.5;f+=(vec2(h(id+k),h(id+k+7.))-.5)*.62;float r=.045+.07*h(id+k+3.);c=mix(c,vec3(1.),smoothstep(r,r*.45,length(f))*step(.45,h(id+k+11.))*snow*(.95-.14*k));}}
c+=(h(p*917.+fract(time))-.5)*grain;gl_FragColor=vec4(c,1.);}`;
function grader(canvas, src, poster) {
  const gl = canvas.getContext('webgl', { antialias: false, preserveDrawingBuffer: true });
  const v = el('video'); Object.assign(v, { muted: true, loop: true, playsInline: true, preload: 'auto', crossOrigin: 'anonymous' });
  const g = { v, canvas, want: {}, now: {}, draw() {}, load() { if (!v.src) { v.src = MEDIA + src; v.load(); } } };
  if (!gl) return g;
  const sh = (k, s) => { const x = gl.createShader(k); gl.shaderSource(x, s); gl.compileShader(x); if (!gl.getShaderParameter(x, gl.COMPILE_STATUS)) console.error(gl.getShaderInfoLog(x)); return x; };
  const pr = gl.createProgram(); gl.attachShader(pr, sh(gl.VERTEX_SHADER, 'attribute vec2 a;varying vec2 p;void main(){p=a*.5+.5;gl_Position=vec4(a,0.,1.);}')); gl.attachShader(pr, sh(gl.FRAGMENT_SHADER, FRAG)); gl.linkProgram(pr); gl.useProgram(pr);
  gl.bindBuffer(gl.ARRAY_BUFFER, gl.createBuffer()); gl.bufferData(gl.ARRAY_BUFFER, new Float32Array([-1, -1, 3, -1, -1, 3]), gl.STATIC_DRAW); gl.enableVertexAttribArray(0); gl.bindAttribLocation(pr, 0, 'a'); const a = gl.getAttribLocation(pr, 'a'); gl.enableVertexAttribArray(a); gl.vertexAttribPointer(a, 2, gl.FLOAT, false, 0, 0);
  gl.bindTexture(gl.TEXTURE_2D, gl.createTexture()); gl.pixelStorei(gl.UNPACK_FLIP_Y_WEBGL, true);
  for (const [k, x] of [[gl.TEXTURE_WRAP_S, gl.CLAMP_TO_EDGE], [gl.TEXTURE_WRAP_T, gl.CLAMP_TO_EDGE], [gl.TEXTURE_MIN_FILTER, gl.LINEAR], [gl.TEXTURE_MAG_FILTER, gl.LINEAR]]) gl.texParameteri(gl.TEXTURE_2D, k, x);
  const U = {}, u = n => U[n] ??= gl.getUniformLocation(pr, n), base = { light: 0, sat: 1, night: 0, snow: 0, flip: 0, warm: 0, grain: .025, r: 0, g: 0, b: 0 };
  let ready = false, still;
  if (poster) { still = new Image(); still.onload = () => { if (!ready) { gl.texImage2D(gl.TEXTURE_2D, 0, gl.RGB, gl.RGB, gl.UNSIGNED_BYTE, still); ready = true; } }; still.src = MEDIA + poster; }
  g.draw = (t, quick) => {
    const d = Math.min(devicePixelRatio, 2), w = Math.round(canvas.clientWidth * d), h = Math.round(canvas.clientHeight * d); if (!w || !h) return;
    if (canvas.width !== w || canvas.height !== h) { canvas.width = w; canvas.height = h; gl.viewport(0, 0, w, h); }
    if (v.readyState > 1 && !v.seeking) { gl.texImage2D(gl.TEXTURE_2D, 0, gl.RGB, gl.RGB, gl.UNSIGNED_BYTE, v); ready = true; }
    if (!ready) return;
    const r = w / h, s = 16 / 9; gl.uniform2f(u('fit'), r < s ? r / s : 1, r < s ? 1 : s / r);
    for (const k in base) { const to = g.want[k] ?? base[k], c = g.now[k] ?? base[k]; g.now[k] = calm || quick ? to : c + (to - c) * .09; if (k.length > 1) gl.uniform1f(u(k), g.now[k]); }
    gl.uniform3f(u('tint'), g.now.r, g.now.g, g.now.b); gl.uniform1f(u('time'), calm ? 1 : t / 1000); gl.uniform1f(u('ratio'), r);
    gl.drawArrays(gl.TRIANGLES, 0, 3);
  };
  return g;
}

/* ── Say it: a chat that really changes the shot ── */
{
  const shot = grader($('#shot'), 'gate.mp4', 'gate.jpg'), frame = $('#frame'), title = $('#ftitle'), log = $('#log'), form = $('#chatform'), say = $('#chatsay');
  const s = watch(frame, on => { if (!on) return shot.v.pause(); shot.load(); if (!calm) shot.v.play().catch(() => {}); });
  ticks.push(t => s.on && shot.draw(t));
  let state = { look: {}, title: '', size: 14, r: 1.7778, speed: 1 };
  const past = [], chips = ['Turn this into a freezing blue night. And title it THE GATE, huge', 'Make it vertical', 'Black and white', 'Slow it down', 'Flip it'];
  function show(anim) {
    shot.want = state.look; shot.v.playbackRate = state.speed; frame.style.setProperty('--r', state.r);
    if (title.textContent !== state.title || anim) { title.textContent = state.title; title.classList.remove('in'); title.offsetWidth; if (state.title) title.classList.add('in'); }
    const long = Math.max(4, ...state.title.split(/\s+/).map(w => w.length)), whole = Math.max(4, state.title.length);
    title.style.setProperty('--s', state.r < 1.2 ? Math.min(state.size * 1.9, 104 / long) : Math.min(state.size, 104 / whole * (whole > 16 ? 2 : 1)));
  }
  function edit(text) {
    const q = text.toLowerCase(), n = structuredClone(state), did = []; let m;
    const sized = state.title && q.match(/\b(bigger|larger|smaller|tinier)\b/), named = !sized && text.match(/\b(?:title|call|name)\b(?:\s+(?:it|this|that|the shot))?(?:\s+(?:as|to|saying|says|that says|called))?\s*[:“"']?\s*(.*)$/i);
    const rest = named ? text.slice(0, named.index).toLowerCase() : q, has = r => r.test(rest);
    if (has(/original|reset|start over|undo everything/)) { Object.assign(n, { look: {}, title: '', r: 1.7778, speed: 1 }); did.push('Put everything back to how it was filmed'); }
    if (has(/night|moon|cold|freez|blue|winter|ice|icy/)) { Object.assign(n.look, { night: 1, warm: 0, sat: 1 }); did.push('Graded the shot to a cold blue night'); if (has(/freez|snow|winter|ice|icy/)) { n.look.snow = 1; did.push('Added falling snow'); } }
    else if (has(/no snow|stop the snow|remove the snow/)) { n.look.snow = 0; did.push('Took the snow out'); }
    else if (has(/snow/)) { n.look.snow = 1; did.push('Added falling snow'); }
    if (has(/black.?(and|&|n).?white|b&w|\bbw\b|mono|noir|gr[ae]y/)) { Object.assign(n.look, { sat: 0, night: 0, warm: 0, light: -.25 }); did.push('Took the colour out and deepened the blacks'); }
    if (has(/warm|sunset|golden|hot|summer|day\b/)) { Object.assign(n.look, { warm: 1, night: 0, snow: 0, sat: 1.12 }); did.push('Warmed the shot up'); }
    if (has(/bright|light(er)?\b/)) { n.look.light = .5; did.push('Lifted the exposure'); } else if (has(/dark|moody|dramatic/)) { n.look.light = -.6; did.push('Brought the exposure down'); }
    if (has(/old|vintage|film|grain/)) { Object.assign(n.look, { grain: .2, sat: .55, warm: .7 }); did.push('Faded the colour and added film grain'); }
    if (has(/vertical|portrait|tall|tiktok|reel|short\b|shorts|phone|9:16/)) { n.r = .5625; did.push('Reframed to 9:16 and kept the traveller in shot'); } else if (has(/square|1:1|instagram/)) { n.r = 1; did.push('Reframed to a square'); } else if (has(/wide|horizontal|landscape|16:9|youtube/)) { n.r = 1.7778; did.push('Back to 16:9'); }
    if (has(/slow/)) { n.speed = .4; did.push('Slowed the clip to 40%'); } else if (has(/fast|quick|speed/)) { n.speed = 2; did.push('Sped the clip up to 200%'); }
    if (has(/flip|mirror/)) { n.look.flip = n.look.flip ? 0 : 1; did.push('Flipped the picture left to right'); }
    if (has(/\b(no|remove|delete|lose|drop|without)\b.{0,8}$/) && named) { n.title = ''; did.push('Took the title off'); }
    else if (named) {
      let w = named[1]; const big = /\b(huge|big|massive|large|giant)\b/i.test(w); w = w.replace(/[,.\s]*\b(in )?(huge|big|massive|large|giant)\b.*$/i, '').replace(/[”"'.!\s]+$/, '').replace(/^[“"']/, '').slice(0, 40).toUpperCase();
      if (w) { n.title = w; n.size = big ? 17 : 11; did.push(`Added a title, “${w}”${big ? ', huge' : ''}`); }
    } else if (sized && /bigger|larger/.test(sized[1])) { n.size = Math.min(22, state.size * 1.4); did.push('Made the title bigger'); } else if (sized) { n.size = state.size * .7; did.push('Made the title smaller'); }
    return { n, did };
  }
  const down = () => log.scrollTop = log.scrollHeight;
  let busy = false;
  async function ask(text) {
    text = text.trim(); if (!text || busy) return; busy = true; say.value = '';
    log.append(el('p', 'me', text)); const a = el('div', 'it'); a.append(el('p', '', 'Looking at the timeline…')); log.append(a); down();
    await wait(620); a.textContent = '';
    if (/^\s*undo\b/i.test(text)) { const last = past.filter(p => !p.b.disabled).pop(); a.append(el('p', '', last ? 'Undone.' : 'There’s nothing to undo yet.')); last?.b.click(); }
    else {
      const { n, did } = edit(text);
      if (!did.length) a.append(el('p', '', /cut|take|umm?\b/i.test(text) ? 'This shot has no bad takes. The section above had plenty.' : /caption|subtitle/i.test(text) ? 'Nobody speaks in this shot, so there’s nothing to caption. The app writes captions from what’s said.' : 'That one needs the real app. Here I can do night, snow, warm, black and white, film grain, speed, shape, flips and titles.'));
      else {
        const ul = el('ul'), b = el('button', '', 'Undo'), before = structuredClone(state), entry = { b }; did.forEach(d => ul.append(el('li', '', d))); a.append(ul, b); past.push(entry);
        b.onclick = () => { state = before; b.disabled = true; b.textContent = 'Undone'; show(); };
        const retitled = n.title !== state.title; state = n; show(retitled);
      }
    }
    down(); busy = false;
  }
  chips.forEach(c => { const b = el('button', '', c); b.type = 'button'; b.onclick = async () => { if (busy) return; if (!calm && c.length < 80) { say.value = ''; for (let i = 1; i <= c.length; i += 2) { say.value = c.slice(0, i + 1); await wait(12); } await wait(160); } ask(c); }; $('#chips').append(b); });
  form.onsubmit = e => { e.preventDefault(); ask(say.value); };
  log.append(el('p', '', 'Pick one below, or type your own.')); show();
}

/* ── Draw it: the title goes where you scribble ── */
{
  const pad = $('#pad'), ink = $('#ink'), g = ink.getContext('2d'), mover = $('#mover'), word = $('span', mover), bubble = $('#bubble');
  let pts = null, box = [.05, .1, .42, .2], job = 0;
  function size() { const d = Math.min(devicePixelRatio, 2); ink.width = pad.clientWidth * d; ink.height = pad.clientHeight * d; g.setTransform(d, 0, 0, d, 0, 0); g.strokeStyle = '#ff2619'; g.lineWidth = 6; g.lineCap = g.lineJoin = 'round'; }
  // The letters widen or narrow to suit the box before they're scaled to fill it.
  function fit() {
    const W = pad.clientWidth, H = pad.clientHeight, w = box[2] * W, h = box[3] * H, want = w / h;
    const shape = two => { word.textContent = two ? 'Draw\nit.' : 'Draw it.'; mover.style.whiteSpace = two ? 'pre' : 'nowrap'; let lo = 50, hi = 150; for (let i = 0; i < 9; i++) { const m = (lo + hi) / 2; mover.style.fontStretch = m + '%'; mover.offsetWidth / mover.offsetHeight > want ? hi = m : lo = m; } return Math.min(w / mover.offsetWidth, h / mover.offsetHeight); };
    if (shape(true) < shape(false)) shape(false); else shape(true);
    const k = Math.min(w / mover.offsetWidth, h / mover.offsetHeight);
    mover.style.transform = `translate(${box[0] * W + (w - mover.offsetWidth * k) / 2}px,${box[1] * H + (h - mover.offsetHeight * k) / 2}px) scale(${k})`;
  }
  function stroke(list) { g.clearRect(0, 0, ink.width, ink.height); g.beginPath(); list.forEach((p, i) => i ? g.lineTo(...p) : g.moveTo(...p)); g.stroke(); }
  async function type(text, id) { bubble.classList.add('typing'); for (let i = 1; i <= text.length; i++) { if (id !== job) return; bubble.textContent = text.slice(0, i); await wait(24); } bubble.classList.remove('typing'); }
  async function go(list) {
    const xs = list.map(p => p[0]), ys = list.map(p => p[1]), W = pad.clientWidth, H = pad.clientHeight, x = clamp(Math.min(...xs), 0, W), y = clamp(Math.min(...ys), 0, H), w = Math.min(W, Math.max(...xs)) - x, h = Math.min(H, Math.max(...ys)) - y, id = ++job;
    if (w < 40 || h < 24) { stroke([]); bubble.textContent = 'A bit bigger. Drag out a box.'; return; }
    await type('Move the title here', id); if (id !== job) return; await wait(260);
    box = [x / W, y / H, w / W, h / H]; fit(); await wait(700); if (id !== job) return;
    stroke([]); bubble.textContent = 'Moved it. Try a silly shape.';
  }
  const at = e => { const r = pad.getBoundingClientRect(); return [e.clientX - r.left, e.clientY - r.top]; };
  pad.onpointerdown = e => { if (e.button) return; job++; pts = [at(e)]; pad.setPointerCapture(e.pointerId); bubble.classList.remove('typing'); };
  pad.onpointermove = e => { if (pts) { pts.push(at(e)); stroke(pts); } };
  pad.onpointerup = pad.onpointercancel = () => { if (pts) { const p = pts; pts = null; go(p); } };
  const spots = [[.55, .08, .4, .5], [.04, .66, .9, .16], [.72, .06, .16, .6], [.05, .1, .42, .2]]; let n = 0;
  $('#drawone').onclick = async () => {
    const [x, y, w, h] = spots[n++ % spots.length], W = pad.clientWidth, H = pad.clientHeight, c = [[x, y], [x + w, y + .01], [x + w + .008, y + h], [x - .006, y + h - .01], [x + .004, y - .02]].map(p => [p[0] * W, p[1] * H]), l = [], id = ++job;
    pad.scrollIntoView({ block: 'nearest', behavior: calm ? 'auto' : 'smooth' });
    for (let i = 0; i < 4; i++) for (let k = 0; k <= 9; k++) { if (id !== job) return; l.push([c[i][0] + (c[i + 1][0] - c[i][0]) * k / 9, c[i][1] + (c[i + 1][1] - c[i][1]) * k / 9 + Math.sin(i * 9 + k) * 1.6]); stroke(l); await wait(13); }
    go(l);
  };
  const reset = () => { size(); mover.style.transition = 'none'; fit(); mover.offsetWidth; mover.style.transition = ''; };
  document.fonts.load('900 100px Anybody').finally(reset); addEventListener('resize', reset);
}

/* ── Drive it: a small working timeline ── */
{
  const app = $('#app'), tilt = $('.tilt'), sees = watch(tilt, on => { if (calm) return; on ? app.play().catch(() => {}) : app.pause(); });
  ticks.push(() => { if (sees.on && !calm) { const r = tilt.getBoundingClientRect(); app.style.setProperty('--k', clamp((r.top - innerHeight * .12) / (innerHeight * .8), 0, 1).toFixed(3)); } });

  const NAMES = ['The gate', 'The crossing', 'Dusk', 'Black hole', 'City'], LEN = 4, FPS = 30;
  const reel = grader($('#mon'), 'reel.mp4', 'hero.jpg'), v = reel.v, lane = $('#lane'), row = $('#clips'), head = $('#head'), wheel = $('#wheel'), puck = $('i', wheel);
  v.loop = false; let id = 0;
  const clip = (src, a, b, g = {}) => ({ id: id++, src, a, b, g: { x: 0, y: 0, light: 0, sat: 0, ...g } });
  let clips = [clip(0, .4, 3.4), clip(1, .5, 3.2), clip(3, .3, 3.8), clip(2, .6, 2.8)], sel = clips[2].id, T = 0, playing = false, past = [], pps = 60;
  const total = () => clips.reduce((s, c) => s + c.b - c.a, 0), start = c => clips.slice(0, clips.indexOf(c)).reduce((s, k) => s + k.b - k.a, 0);
  const at = t => { let s = 0; for (const c of clips) { const d = c.b - c.a; if (t < s + d - 1e-4) return [c, t - s + c.a]; s += d; } const c = clips.at(-1); return c && [c, c.b - .04]; };
  const keep = () => { past.push(JSON.stringify([clips, sel])); if (past.length > 60) past.shift(); };
  const chosen = () => clips.find(c => c.id === sel);
  function draw() {
    pps = lane.clientWidth / Math.max(16, Math.ceil(total() + 1)); row.textContent = '';
    for (const c of clips) {
      const e = el('div', 'cl'), film = el('div', 'film'); e.dataset.id = c.id; e.tabIndex = 0; e.setAttribute('role', 'button'); e.setAttribute('aria-pressed', c.id === sel); e.setAttribute('aria-label', `${NAMES[c.src]}, ${(c.b - c.a).toFixed(1)} seconds`);
      e.style.width = (c.b - c.a) * pps + 'px'; Object.assign(film.style, { backgroundSize: `${LEN * pps}px 500%`, backgroundPosition: `${-c.a * pps}px ${c.src * 25}%` });
      e.append(film, el('b', '', NAMES[c.src]), el('u'), el('u')); row.append(e);
    }
    grade(); seek(T);
  }
  function grade() {
    const c = chosen(); $('#gradename').textContent = c ? `Colour of “${NAMES[c.src]}”` : 'Pick a clip to colour it';
    const g = c?.g || { x: 0, y: 0, light: 0, sat: 0 }; puck.style.transform = `translate(${g.x * wheel.clientWidth * .42}px,${g.y * wheel.clientWidth * .42}px)`; $('#light').value = g.light * 100; $('#colour').value = g.sat * 100; wheel.ariaValueNow = Math.round(Math.hypot(g.x, g.y) * 100);
  }
  function look(c) { // The wheel's colour, pushed into the picture without changing its brightness.
    const { x, y, light, sat } = c.g, a = Math.atan2(y, x), s = Math.hypot(x, y) * .6, h = k => Math.cos(a + k * 2.0944), r = h(0), gg = h(1), b = h(-1);
    return { r: r * s, g: gg * s, b: b * s, light, sat: 1 + sat, grain: .012 };
  }
  function seek(t) { T = clamp(t, 0, Math.max(0, total() - .001)); const p = at(T); if (p && v.readyState) { const want = p[0].src * LEN + p[1]; if (Math.abs(v.currentTime - want) > .02) v.currentTime = want; } }
  function play(on) { playing = on && clips.length > 0; $('#play').textContent = playing ? '❚❚' : '▶'; $('#play').ariaLabel = playing ? 'Pause' : 'Play'; if (playing) { if (T >= total() - .06) seek(0); v.play().catch(() => play(false)); } else v.pause(); }
  const s = watch($('#nle'), on => { if (on) reel.load(); else if (playing) play(false); });
  v.addEventListener('loadeddata', () => seek(T));
  v.addEventListener('ended', () => { if (playing) { const c = clips.at(-1); if (at(T)?.[0] === c) { seek(0); v.play().catch(() => {}); } } });
  let was = null, hold = 0;
  ticks.push(t => {
    if (!s.on) return;
    const p = clips.length && at(T);
    if (playing && p && !v.seeking) {
      const [c] = p, here = v.currentTime - c.src * LEN;
      if (here >= c.b - .02 || v.ended) { const n = start(c) + c.b - c.a + .001; seek(n >= total() - .01 ? 0 : n); if (v.paused) v.play().catch(() => {}); hold = t; }
      else if (here >= c.a - .15) T = start(c) + Math.max(0, here - c.a);
    }
    const c = clips.length ? at(T)[0] : null;
    if (c) { reel.want = look(c); reel.draw(t, c !== was); was = c; } $('#mon').style.visibility = c ? '' : 'hidden';
    head.style.transform = `translateX(${T * pps}px)`; $('#tc').textContent = `${time(T)}.${Math.floor(T % 1 * 10)}`;
  });
  const split = () => { if (!clips.length) return; const [c, x] = at(T); if (x - c.a < .15 || c.b - x < .15) return; keep(); const n = clip(c.src, x, c.b, c.g); c.b = x; clips.splice(clips.indexOf(c) + 1, 0, n); sel = n.id; draw(); };
  const drop = () => { const c = chosen(); if (!c) return; keep(); const i = clips.indexOf(c); clips.splice(i, 1); sel = (clips[i] || clips[i - 1])?.id; draw(); if (!clips.length) play(false); };
  const undo = () => { const p = past.pop(); if (p) { [clips, sel] = JSON.parse(p); draw(); } };
  $('#play').onclick = () => play(!playing); $('#splitb').onclick = split; $('#del').onclick = drop; $('#undo').onclick = undo;
  $('#nle').addEventListener('keydown', e => {
    if (e.metaKey || e.ctrlKey || e.altKey || e.target.matches('input')) return; const k = e.key.toLowerCase(), c = e.target.closest?.('.cl');
    const f = { s: split, backspace: drop, delete: drop, z: undo, ' ': e.target.matches('button') ? null : () => play(!playing) }[k];
    if (f) { e.preventDefault(); f(); if (c) (row.querySelector('[aria-pressed=true]') || row.firstChild)?.focus(); }
    else if (c && (k === 'arrowleft' || k === 'arrowright')) { const n = k === 'arrowleft' ? c.previousSibling : c.nextSibling; if (n) { sel = +n.dataset.id; draw(); row.querySelector('[aria-pressed=true]').focus(); } e.preventDefault(); }
    else if (c && k === 'enter') { sel = +c.dataset.id; draw(); row.querySelector('[aria-pressed=true]').focus(); }
  });
  let drag = null;
  lane.addEventListener('pointerdown', e => {
    if (e.button) return; const n = e.target.closest('.cl'), x = e.clientX - lane.getBoundingClientRect().left;
    if (!n) { play(false); seek(x / pps); drag = { kind: 'head' }; }
    else { const c = clips.find(k => k.id === +n.dataset.id); sel = c.id; const edge = e.target.matches('u') ? (e.target === n.querySelector('u') ? 'a' : 'b') : null; drag = { kind: edge || 'move', c, x: e.clientX, from: edge && c[edge], tap: x / pps, moved: false }; draw(); }
    lane.setPointerCapture(e.pointerId);
  });
  lane.addEventListener('pointermove', e => {
    if (!drag) return; const x = e.clientX - lane.getBoundingClientRect().left;
    if (drag.kind === 'head') return seek(x / pps);
    const dx = e.clientX - drag.x; if (!drag.moved) { if (Math.abs(dx) < 5) return; drag.moved = true; keep(); play(false); }
    const c = drag.c;
    if (drag.kind !== 'move') { const t = drag.from + dx / pps; if (drag.kind === 'a') c.a = clamp(t, 0, c.b - .3); else c.b = clamp(t, c.a + .3, LEN - .05); draw(); seek(start(c) + (drag.kind === 'a' ? 0 : c.b - c.a - .04)); return; }
    const i = clips.indexOf(c); let s = 0, to = 0; for (const k of clips) { if (k !== c && x / pps > s + (k.b - k.a) / 2) to++; s += k.b - k.a; }
    if (to !== i) { clips.splice(i, 1); clips.splice(to, 0, c); draw(); } row.querySelector(`[data-id="${c.id}"]`).classList.add('lift');
  });
  const end = () => { if (!drag) return; if (drag.kind === 'move' && !drag.moved) seek(drag.tap); $$('.lift', row).forEach(e => e.classList.remove('lift')); drag = null; }; lane.addEventListener('pointerup', end); lane.addEventListener('pointercancel', end);
  // colour
  const tint = e => { const c = chosen(); if (!c) return; const r = wheel.getBoundingClientRect(); let x = (e.clientX - r.left - r.width / 2) / (r.width * .42), y = (e.clientY - r.top - r.height / 2) / (r.width * .42); const l = Math.hypot(x, y); if (l > 1) { x /= l; y /= l; } Object.assign(c.g, { x, y }); grade(); };
  const onto = () => { const c = chosen(); if (c && at(T)?.[0] !== c) { play(false); seek(start(c) + Math.min(1, (c.b - c.a) / 2)); } };
  wheel.onpointerdown = e => { if (!chosen()) return; keep(); onto(); wheel.setPointerCapture(e.pointerId); tint(e); wheel.onpointermove = tint; }; wheel.onpointerup = wheel.onpointercancel = () => wheel.onpointermove = null;
  wheel.ondblclick = () => { const c = chosen(); if (c) { Object.assign(c.g, { x: 0, y: 0 }); grade(); } };
  wheel.onkeydown = e => { const c = chosen(), d = { ArrowLeft: [-.08, 0], ArrowRight: [.08, 0], ArrowUp: [0, -.08], ArrowDown: [0, .08] }[e.key]; if (!c || !d && e.key !== 'Escape') return; e.preventDefault(); onto(); if (d) { const x = c.g.x + d[0], y = c.g.y + d[1]; if (Math.hypot(x, y) <= 1) Object.assign(c.g, { x, y }); } else Object.assign(c.g, { x: 0, y: 0 }); grade(); };
  for (const [i, k] of [['#light', 'light'], ['#colour', 'sat']]) { $(i).onpointerdown = () => chosen() && keep(); $(i).oninput = e => { const c = chosen(); if (c) { onto(); c.g[k] = e.target.value / 100; } }; }
  draw(); new ResizeObserver(() => draw()).observe(lane);
}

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
  // The 3D viewer loads only when you get near it.
  const turn = $('.turn'); let view, model = 'hat', made = 'own';
  const near = watch(turn, async on => { if (on && !view) { view = import('./models.js').then(m => m.viewer($('#prop'), MEDIA, calm)).catch(e => { console.error(e); $('.spin').textContent = 'Your browser can’t show 3D here.'; }); (await view)?.show(model, made); } });
  ticks.push(async t => { if (near.on && view) (await view)?.draw(t); });
  const pick = (g, key, f) => $(g).onclick = async e => { const b = e.target.closest('button'); if (!b) return; $$('button', $(g)).forEach(o => o.setAttribute('aria-pressed', o === b)); f(b.dataset[key]); (await view)?.show(model, made); };
  pick('#models', 'm', m => model = m); pick('#mats', 'k', k => made = k);
}

/* ── The page's own timeline ── */
{
  const dock = $('#dock'), row = $('.dclips'), head = $('.dhead'), out = $('output', head), parts = $$('[data-clip]').map(s => { const a = el('a', '', s.dataset.clip), c = s.dataset.c; a.href = '#' + s.id; a.style.setProperty('--c', c); const n = parseInt(c.slice(1), 16); a.style.setProperty('--t', (n >> 16) * .3 + (n >> 8 & 255) * .59 + (n & 255) * .11 > 140 ? '#0c0b0e' : '#fff'); a.draggable = false; row.append(a); return { s, a }; });
  const max = () => document.documentElement.scrollHeight - innerHeight, LONG = 68;
  const measure = () => { for (const { s, a } of parts) a.style.setProperty('--d', Math.max(s.offsetHeight, 1)); };
  measure(); const ro = new ResizeObserver(measure); parts.forEach(p => ro.observe(p.s));
  // Playhead: where the middle of the window is, measured clip by clip so it lines up with the names.
  let last = -1;
  function place() {
    const mid = scrollY / Math.max(1, max()) * innerHeight; let x = 8, cur = parts[0];
    for (const p of parts) { const r = p.s.getBoundingClientRect(); if (r.top <= mid) { cur = p; const k = clamp((mid - r.top) / r.height, 0, 1); x = p.a.offsetLeft + p.a.offsetWidth * k; } }
    if (Math.abs(x - last) > .1) { last = x; head.style.transform = `translateX(${x - 1}px)`; out.textContent = time(scrollY / Math.max(1, max()) * LONG); out.style.setProperty('--e', x < 40 ? '0%' : x > innerWidth - 40 ? '-100%' : '-50%'); parts.forEach(p => p === cur ? p.a.setAttribute('aria-current', 'true') : p.a.removeAttribute('aria-current')); }
  }
  ticks.push(() => { place(); widen(); });
  let down = null;
  const scrub = e => { const x = e.clientX; for (const { s, a } of parts) { const r = a.getBoundingClientRect(); if (x <= r.right + 2 || s === parts.at(-1).s) { const k = clamp((x - r.left) / r.width, 0, 1), y = s.getBoundingClientRect().top + scrollY + k * s.offsetHeight; scrollTo({ top: y / document.documentElement.scrollHeight * max(), behavior: 'instant' }); return; } } };
  dock.addEventListener('pointerdown', e => { if (!e.button) { down = { x: e.clientX, on: false }; } });
  addEventListener('pointermove', e => { if (down && (down.on || Math.abs(e.clientX - down.x) > 4)) { if (!down.on) { down.on = true; dock.setPointerCapture(e.pointerId); } scrub(e); } });
  addEventListener('pointerup', () => { if (down?.on) dock.addEventListener('click', e => { e.preventDefault(); e.stopPropagation(); }, { capture: true, once: true }); setTimeout(() => down = null); });
  row.onclick = e => { const a = e.target.closest('a'); if (a) { e.preventDefault(); $(a.hash).scrollIntoView({ behavior: calm ? 'auto' : 'smooth' }); history.replaceState(null, '', a.hash); } };
}

/* ── Small things ── */
{
  const d = $('#cinema'), v = $('video', d);
  $$('[data-trailer]').forEach(b => b.onclick = () => { d.showModal(); v.currentTime = 0; v.play().catch(() => {}); });
  $('[data-close]').onclick = () => d.close(); d.onclick = e => { if (e.target === d) d.close(); }; d.onclose = () => v.pause();
  $$('[data-copy]').forEach(b => b.onclick = async () => { const t = $('code', b.parentElement).textContent; try { await navigator.clipboard.writeText(t); b.textContent = 'Copied'; } catch { getSelection().selectAllChildren($('code', b.parentElement)); b.textContent = 'Selected. Press ⌘C'; } setTimeout(() => b.textContent = 'Copy', 1800); });
}
