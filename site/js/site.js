// Boopnook's web page. No libraries, nothing stored, nothing sent.
const $ = (id) => document.getElementById(id);
const still = matchMedia('(prefers-reduced-motion: reduce)');
const FPS = 20, W = 216, H = 232, ACROSS = 12;
// Where each movement is in a pet's sheet: first frame, and how many.
const PETS = {
  cat: { name: 'Mochi', kind: 'the cat', trick: 'kneads a cushion', walk: [40, 17], wave: [57, 36], dance: [93, 24], fall: [117, 1], nap: [118, 14] },
  dog: { name: 'Biscuit', kind: 'the dog', trick: 'digs a hole', walk: [40, 17], wave: [57, 36], dance: [93, 24], fall: [117, 1], nap: [118, 14] },
  bunny: { name: 'Pudding', kind: 'the bunny', trick: 'leaps for joy', walk: [40, 17], wave: [57, 36], dance: [93, 24], fall: [117, 1], nap: [118, 14] },
  fox: { name: 'Maple', kind: 'the fox', trick: 'dives into snow', walk: [40, 17], wave: [57, 36], dance: [93, 24], fall: [117, 1], nap: [118, 14] },
  panda: { name: 'Dumpling', kind: 'the panda', trick: 'sneezes, and is startled', walk: [40, 17], wave: [57, 36], dance: [93, 24], fall: [117, 1], nap: [118, 14] },
  hamster: { name: 'Peanut', kind: 'the hamster', trick: 'runs in a wheel', walk: [40, 16], wave: [56, 36], dance: [92, 24], fall: [116, 1], nap: [117, 14] },
  axolotl: { name: 'Bubbles', kind: 'the axolotl', trick: 'blows bubbles', walk: [40, 16], wave: [56, 36], dance: [92, 25], fall: [117, 1], nap: [118, 14] },
};
for (const pet of Object.values(PETS)) { pet.sit = [0, 40]; pet.special = [0, 72]; }
const THEMES = {
  aurora: ['Aurora', 'stars', 1], ember: ['Ember', 'sparks', 0], lagoon: ['Lagoon', 'bubbles', 0], lullaby: ['Lullaby', 'stars', 1], graphite: ['Graphite', '', 1],
  sakura: ['Sakura', 'petals', 0], matcha: ['Matcha', 'leaves', 0], honey: ['Honey', 'hearts', 0], candy: ['Cotton Candy', 'clouds', 0], snowday: ['Snow Day', 'snow', 0],
};

// Each picture is unpacked in the background, one at a time, before anything draws it, so that scrolling never waits for one.
const sheets = new Map();
let queue = Promise.resolve();
function sheet(name) {
  if (!sheets.has(name)) {
    const image = new Image();
    image.src = `/art/${name}.webp`;
    sheets.set(name, image);
    queue = queue.then(() => image.decode()).then(() => { image.ready = true; }, () => {});
  }
  return sheets.get(name);
}

/** One pet on one canvas. */
class Sprite {
  constructor(canvas, kind) {
    this.canvas = canvas;
    this.pen = canvas.getContext('2d');
    this.kind = kind;
    this.facing = 1;
    this.visible = false;
    this.play('sit');
  }
  play(act, then) {
    [this.act, this.then, this.clock, this.drawn] = [act, then, 0, ''];
    if (this.visible) sheet(act === 'special' ? `${this.kind}-trick` : this.kind);
  }
  step(seconds) {
    const art = sheet(this.act === 'special' ? `${this.kind}-trick` : this.kind);
    if (!art.ready) return;
    const [first, count] = PETS[this.kind][this.act];
    this.clock += seconds;
    let frame = Math.floor(this.clock * FPS);
    if (frame >= count) {
      if (this.then) { const next = this.then; this.then = null; next(); return; }
      frame %= count;
    }
    if (still.matches && !this.then) frame = 0;
    const key = `${this.kind}${this.act}${frame}${this.facing}`;
    if (key === this.drawn) return;
    this.drawn = key;
    const at = first + frame, { pen } = this;
    pen.setTransform(1, 0, 0, 1, 0, 0);
    pen.clearRect(0, 0, W, H);
    if (this.facing < 0) pen.setTransform(-1, 0, 0, 1, W, 0);
    pen.drawImage(art, (at % ACROSS) * W, Math.floor(at / ACROSS) * H, W, H, 0, 0, W, H);
  }
}

const sprites = [], movers = [];
const seen = new IntersectionObserver((entries) => {
  for (const { target, isIntersecting } of entries) {
    for (const thing of [...sprites, ...movers]) if (thing.canvas === target) thing.visible = isIntersecting;
  }
  wake();
}, { rootMargin: '200px' });
function add(canvas, kind) {
  canvas.width = W; canvas.height = H;
  const sprite = new Sprite(canvas, kind);
  sprites.push(sprite);
  seen.observe(canvas);
  return sprite;
}

// One clock for everything, asleep when nothing it draws can be seen.
let last = 0, ticking = 0;
function tick(now) {
  const seconds = Math.min(0.05, (now - last) / 1000);
  last = now;
  let busy = false;
  for (const thing of [...movers, ...sprites]) if (thing.visible) { thing.step(seconds); busy = true; }
  ticking = busy && !document.hidden ? requestAnimationFrame(tick) : 0;
}
function wake() { if (!ticking && !document.hidden) { last = performance.now(); ticking = requestAnimationFrame(tick); } }
document.addEventListener('visibilitychange', wake);

// The pet that lives in the hero.
const hero = $('hero'), handle = $('roamer');
/** Where paws and yarn come to rest: on the hill, and never on the words below. */
const floor = () => Math.min(hero.clientHeight * 0.925, $('hint').parentElement.offsetTop - 4);
const roamer = add(handle.firstElementChild, 'cat');
const body = {
  canvas: hero, visible: true, x: 0, y: -40, vx: 40, vy: 0, goal: null, held: false, wait: 0, placed: false,
  get w() { return handle.offsetWidth; }, get h() { return handle.offsetHeight; },
  get ground() { return floor() - this.h; },
  step(seconds) {
    if (!this.placed) { this.x = hero.clientWidth / 2 - this.w / 2; this.placed = true; if (still.matches) this.y = this.ground; else roamer.play('fall'); }
    const width = hero.clientWidth - this.w;
    if (!this.held) {
      if (this.y < this.ground - 0.5 || this.vy < 0) {
        this.vy += 2300 * seconds;
        this.y += this.vy * seconds;
        this.x += this.vx * seconds;
        if (this.x < 0 || this.x > width) this.vx *= -0.6;
        if (this.y >= this.ground) {
          this.y = this.ground;
          if (this.vy > 420) this.vy *= -0.34;
          else { this.vy = this.vx = 0; if (ball.out) roamer.play('walk'); else roamer.play('wave', () => roamer.play('sit')); this.wait = 3; }
        }
      } else {
        this.y = this.ground;
        if (ball.out && !roamer.then) this.chase();
        if (this.goal !== null) {
          const way = Math.sign(this.goal - this.x), pace = (ball.out ? 330 : 92) * seconds;
          if (Math.abs(this.goal - this.x) <= pace) { this.x = this.goal; this.goal = null; roamer.play('sit'); this.wait = 1.5 + Math.random() * 2; }
          else { roamer.facing = way; this.x += way * pace; }
        } else if (!roamer.then && !still.matches && (this.wait -= seconds) <= 0) this.think(width);
      }
    }
    this.x = Math.max(0, Math.min(width, this.x));
    handle.style.transform = `translate(${this.x}px, ${this.y}px)`;
  },
  think(width) {
    const dice = Math.random(), sit = () => { roamer.play('sit'); this.wait = 1.5 + Math.random() * 2; };
    if (dice < 0.6) this.go(Math.random() * width);
    else if (dice < 0.75) roamer.play('wave', sit);
    else if (dice < 0.9) roamer.play('special', sit);
    else { roamer.play('nap'); this.wait = 6; }
  },
  chase() {
    const reach = this.w * 0.42, middle = this.x + this.w / 2, gap = ball.x - middle;
    if (Math.abs(gap) > reach) { if (roamer.act !== 'walk') roamer.play('walk'); this.goal = ball.x - this.w / 2 - Math.sign(gap) * reach * 0.6; return; }
    this.goal = null;
    if (ball.y < ball.ground - 70) { if (roamer.act !== 'sit') roamer.play('sit'); return; }
    // Got it. Bat it away, a few times, then be proud.
    const way = ball.x < 120 ? 1 : ball.x > hero.clientWidth - 120 ? -1 : Math.random() < 0.7 ? Math.sign(gap) || 1 : -Math.sign(gap) || 1;
    [ball.vx, ball.vy, roamer.facing] = [way * (260 + Math.random() * 320), -520 - Math.random() * 420, Math.sign(gap) || 1];
    this.vy = -260;
    if (--ball.goes <= 0) {
      ball.away();
      this.vy = 0;
      roamer.play('dance');
      this.wait = 2.4;
      for (let i = 0; i < 6; i++) heart(this.x + this.w * Math.random(), this.y + this.h * 0.3, i * 90);
    } else roamer.play('fall');
  },
  go(x) { this.goal = Math.max(0, Math.min(hero.clientWidth - this.w, x)); roamer.play('walk'); },
  trick() {
    this.goal = null;
    ball.away();
    roamer.play(Math.random() < 0.5 && !still.matches ? 'dance' : 'special');
    const act = roamer.act;
    if (act === 'dance') { roamer.then = null; this.wait = 2.6; }
    else roamer.play('special', () => { roamer.play('sit'); this.wait = 2; });
    for (let i = 0; i < 4; i++) heart(this.x + this.w * (0.25 + Math.random() * 0.5), this.y + this.h * 0.25, i * 110);
  },
};
movers.push(body);
seen.observe(hero);
function heart(x, y, delay) {
  if (still.matches) return;
  const NS = 'http://www.w3.org/2000/svg', svg = document.createElementNS(NS, 'svg'), path = document.createElementNS(NS, 'path');
  svg.setAttribute('viewBox', '0 0 24 24');
  svg.setAttribute('class', 'heart');
  svg.setAttribute('aria-hidden', 'true');
  path.setAttribute('d', 'M12 21C5 15 2 11.500 2 7.700A5.200 5.200 0 0 1 12 5.500 5.200 5.200 0 0 1 22 7.700C22 11.500 19 15 12 21Z');
  svg.append(path);
  svg.style.left = `${x}px`; svg.style.top = `${y}px`; svg.style.animationDelay = `${delay}ms`;
  svg.addEventListener('animationend', () => svg.remove());
  hero.append(svg);
}
// A ball for it.
const yarn = $('ball'), ball = {
  canvas: hero, x: 0, y: 0, vx: 0, vy: 0, turn: 0, goes: 0, out: false, visible: true,
  get ground() { return floor() - yarn.clientHeight; },
  throw() {
    [this.x, this.y, this.vx, this.vy, this.goes, this.out] = [hero.clientWidth * (0.15 + Math.random() * 0.7), -50, (Math.random() - 0.5) * 700, 0, 6, true];
    yarn.classList.add('out');
    body.goal = null;
    if (roamer.act !== 'fall') { roamer.then = null; roamer.play('sit'); }
  },
  away() { this.out = false; yarn.classList.remove('out'); },
  step(seconds) {
    if (!this.out) return;
    const half = yarn.clientWidth / 2, edge = hero.clientWidth - half;
    this.vy += 1500 * seconds;
    this.x += this.vx * seconds;
    this.y += this.vy * seconds;
    if (this.x < half || this.x > edge) { this.x = Math.max(half, Math.min(edge, this.x)); this.vx *= -0.8; }
    if (this.y > this.ground) { this.y = this.ground; this.vy *= -0.62; this.vx *= 0.86; if (Math.abs(this.vy) < 60) this.vy = 0; }
    this.turn += this.vx * seconds / half;
    yarn.style.transform = `translate(${this.x - half}px, ${this.y}px) rotate(${this.turn}rad)`;
  },
};
movers.push(ball);
$('throw').addEventListener('click', () => { if (still.matches) body.trick(); else ball.throw(); });

let grip = null;
handle.addEventListener('pointerdown', (event) => {
  if (event.button) return;
  handle.setPointerCapture(event.pointerId);
  grip = { dx: event.clientX - body.x, dy: event.clientY - body.y, x: event.clientX, y: event.clientY, time: event.timeStamp, moved: false, vx: 0, vy: 0 };
});
handle.addEventListener('pointermove', (event) => {
  if (!grip) return;
  if (!grip.moved && Math.hypot(event.clientX - grip.x, event.clientY - grip.y) < 6) return;
  if (!grip.moved) { grip.moved = true; body.held = true; body.goal = null; roamer.play('fall'); ball.away(); }
  const gap = Math.max(8, event.timeStamp - grip.time) / 1000;
  grip.vx = 0.5 * grip.vx + 0.5 * (event.clientX - grip.x) / gap;
  grip.vy = 0.5 * grip.vy + 0.5 * (event.clientY - grip.y) / gap;
  [grip.x, grip.y, grip.time] = [event.clientX, event.clientY, event.timeStamp];
  body.x = event.clientX - grip.dx;
  body.y = Math.min(body.ground, Math.max(0, event.clientY - grip.dy));
});
function release(event) {
  if (!grip) return;
  if (grip.moved) {
    const limit = (v) => Math.max(-1100, Math.min(1100, v));
    [body.held, body.vx, body.vy, dragged] = [false, limit(grip.vx) * 0.6, limit(grip.vy) * 0.7, true];
    if (body.y >= body.ground - 1 && body.vy >= 0) body.vy = -200;
    if (still.matches) { body.vx = body.vy = 0; body.y = body.ground; roamer.play('sit'); }
  }
  grip = null;
}
let dragged = false;
handle.addEventListener('pointerup', release);
handle.addEventListener('pointercancel', release);
handle.addEventListener('click', () => { if (dragged) dragged = false; else body.trick(); });
hero.addEventListener('click', (event) => {
  if (event.target.closest('a, button') || still.matches) return;
  const box = hero.getBoundingClientRect();
  if (event.clientY - box.top > box.height * 0.72 && body.y >= body.ground - 1) body.go(event.clientX - box.left - body.w / 2);
});

// What drifts through each theme.
const sky = {
  canvas: $('drift'), visible: true, bits: [], kind: '', colours: ['#fff', '#fff'],
  fill() {
    const { clientWidth: w, clientHeight: h } = this.canvas, scale = Math.min(2, devicePixelRatio || 1);
    [this.w, this.h] = [w, h];
    this.canvas.width = w * scale; this.canvas.height = h * scale;
    this.pen = this.canvas.getContext('2d');
    this.pen.scale(scale, scale);
    const look = getComputedStyle(document.documentElement);
    this.colours = [look.getPropertyValue('--a').trim(), look.getPropertyValue('--b').trim()];
    const count = this.kind === 'clouds' ? 5 : this.kind ? Math.min(46, Math.round(w / 26)) : 0;
    this.bits = Array.from({ length: count }, (_, i) => ({
      x: Math.random() * w, y: Math.random() * h * (this.kind === 'clouds' ? 0.5 : 0.85), size: 0.6 + Math.random() * 0.8, turn: Math.random() * 6.28,
      speed: 0.6 + Math.random() * 0.8, colour: this.colours[i % 2],
    }));
    this.draw(0);
  },
  step(seconds) { if (this.w !== this.canvas.clientWidth) this.fill(); if (!still.matches && this.bits.length) this.draw(seconds); },
  draw(seconds) {
    const { pen, w, h, kind } = this;
    pen.clearRect(0, 0, w, h);
    for (const bit of this.bits) {
      bit.turn += seconds * bit.speed;
      const up = kind === 'sparks' || kind === 'bubbles' || kind === 'hearts';
      if (kind === 'clouds') bit.x += seconds * 9 * bit.speed;
      else if (kind !== 'stars') { bit.y += seconds * (up ? -26 : 34) * bit.speed; bit.x += Math.sin(bit.turn) * seconds * 16; }
      if (bit.x > w + 90) bit.x = -90;
      if (bit.y > h + 20) bit.y = -20;
      if (bit.y < -20) bit.y = h + 20;
      const r = 5 * bit.size;
      pen.save();
      pen.translate(bit.x, bit.y);
      pen.fillStyle = bit.colour;
      pen.globalAlpha = 0.75;
      pen.beginPath();
      if (kind === 'stars') { pen.globalAlpha = 0.35 + 0.4 * Math.sin(bit.turn * 1.4); pen.fillStyle = '#fff'; pen.globalAlpha = Math.max(0.08, pen.globalAlpha); pen.arc(0, 0, r * 0.32, 0, 7); }
      else if (kind === 'sparks') pen.arc(0, 0, r * 0.5, 0, 7);
      else if (kind === 'snow') { pen.fillStyle = '#fff'; pen.globalAlpha = 0.95; pen.arc(0, 0, r * 0.7, 0, 7); }
      else if (kind === 'bubbles') { pen.strokeStyle = 'rgb(255 255 255 / .7)'; pen.lineWidth = 1.4; pen.arc(0, 0, r * 1.5, 0, 7); pen.stroke(); pen.beginPath(); }
      else if (kind === 'clouds') { pen.fillStyle = '#fff'; pen.globalAlpha = 0.85; const s = 12 * bit.size; pen.arc(-s * 1.5, 0, s, 0, 7); pen.arc(0, -s * 0.7, s * 1.35, 0, 7); pen.arc(s * 1.6, 0, s, 0, 7); pen.rect(-s * 1.5, -s * 0.1, s * 3.1, s * 1.1); }
      else if (kind === 'hearts') { pen.scale(r / 9, r / 9); pen.moveTo(0, 9); pen.bezierCurveTo(-14, -2, -7, -12, 0, -5); pen.bezierCurveTo(7, -12, 14, -2, 0, 9); }
      else { pen.rotate(bit.turn); pen.ellipse(0, 0, r * 1.25, r * (kind === 'leaves' ? 0.5 : 0.75), 0, 0, 7); }
      pen.fill();
      pen.restore();
    }
  },
};
movers.push(sky);
seen.observe(sky.canvas);

// Choosing: one group of round buttons, arrow keys included.
function group(box, choose) {
  const all = () => [...box.children];
  const pick = (button) => {
    for (const other of all()) { const on = other === button; other.setAttribute('aria-checked', on); other.tabIndex = on ? 0 : -1; }
    choose(button.dataset.id);
  };
  box.addEventListener('click', (event) => { const button = event.target.closest('button'); if (button) pick(button); });
  box.addEventListener('keydown', (event) => {
    const way = { ArrowRight: 1, ArrowDown: 1, ArrowLeft: -1, ArrowUp: -1 }[event.key];
    if (!way) return;
    event.preventDefault();
    const list = all(), next = list[(list.indexOf(document.activeElement) + way + list.length) % list.length];
    next.focus();
    pick(next);
  });
  return (id) => pick(all().find((button) => button.dataset.id === id));
}
function choice(id, ...inside) {
  const button = document.createElement('button');
  button.type = 'button';
  button.dataset.id = id;
  button.setAttribute('role', 'radio');
  button.append(...inside);
  return button;
}
const tag = (name, text) => { const made = document.createElement(name); if (text) made.textContent = text; return made; };

// The pet's face, in the island.
const face = {
  canvas: $('face'), visible: true, drawn: '', run: 0, clock: 0, way: 1,
  /** Its face while you read, and its walk while you scroll. */
  step(seconds) {
    const kind = roamer.kind, art = sheet(kind);
    if (!art.ready) return;
    this.run = Math.max(0, this.run - seconds);
    this.clock += seconds;
    const [first, count] = this.run > 0 && !still.matches ? PETS[kind].walk : [0, 1], at = first + Math.floor(this.clock * FPS) % count;
    const key = `${kind}${at}${this.way}`;
    if (key === this.drawn) return;
    this.drawn = key;
    const pen = this.canvas.getContext('2d'), low = kind === 'bunny' ? 48 : 66;
    pen.setTransform(this.way, 0, 0, 1, this.way < 0 ? 112 : 0, 0);
    pen.clearRect(0, 0, 112, 112);
    pen.drawImage(art, at % ACROSS * W + 30, Math.floor(at / ACROSS) * H + low, 156, 156, 0, 0, 112, 112);
  },
};
movers.push(face);
seen.observe(face.canvas);

const friends = $('friend-row'), family = $('family');
for (const [id, pet] of Object.entries(PETS)) {
  const canvas = tag('canvas'), sprite = add(canvas, id);
  const button = choice(id, canvas, tag('b', pet.name), tag('small', `${pet.kind} ${pet.trick}`));
  button.className = 'friend';
  const trick = () => { if (sprite.act !== 'special') sprite.play('special', () => sprite.play('sit')); };
  button.addEventListener('pointerenter', trick);
  button.addEventListener('focus', trick);
  button.addEventListener('click', trick);
  friends.append(button);
  const small = tag('canvas');
  family.append(small);
  add(small, id).play(['wave', 'dance', 'sit', 'dance', 'wave', 'dance', 'wave'][family.children.length - 1]);
}
group(friends, (id) => {
  roamer.kind = id;
  roamer.drawn = '';
  const { name, kind } = PETS[id];
  handle.setAttribute('aria-label', `Pet ${name} ${kind}`);
  $('worker').textContent = kind.replace('the ', id === 'axolotl' ? 'an ' : 'a ');
  wake();
})('cat');

const root = document.documentElement;
let from = null;
$('moods').addEventListener('click', (event) => { from = [event.clientX, event.clientY]; }, true);
const mood = group($('moods'), (id) => {
  const spot = from;
  from = null;
  if (!spot || still.matches || !document.startViewTransition || root.dataset.theme === id) return wear(id);
  const [x, y] = spot[0] || spot[1] ? spot : [innerWidth / 2, innerHeight / 2], far = Math.hypot(Math.max(x, innerWidth - x), Math.max(y, innerHeight - y));
  document.startViewTransition(() => wear(id)).ready.then(() => {
    root.animate({ clipPath: [`circle(0 at ${x}px ${y}px)`, `circle(${far}px at ${x}px ${y}px)`] },
      { duration: 750, easing: 'cubic-bezier(.4, 0, .2, 1)', pseudoElement: '::view-transition-new(root)' });
  }).catch(() => {});
});
function wear(id) {
  root.dataset.theme = id;
  root.classList.toggle('moon', !!THEMES[id][2]);
  sky.kind = THEMES[id][1];
  sky.fill();
  document.querySelector('meta[name="theme-color"]').content = getComputedStyle(root).getPropertyValue('--s1').trim();
  wake();
}
for (const [id, [name]] of Object.entries(THEMES)) {
  const picture = tag('span'), NS = 'http://www.w3.org/2000/svg', svg = document.createElementNS(NS, 'svg'), use = document.createElementNS(NS, 'use');
  svg.setAttribute('class', 'land');
  use.setAttribute('href', '#hills');
  svg.append(use);
  picture.dataset.theme = id;
  picture.append(svg);
  const button = choice(id, picture, tag('div', name));
  button.className = 'mood';
  $('moods').append(button);
}
// Night or day, as the visitor's own Mac is.
mood(matchMedia('(prefers-color-scheme: light)').matches ? 'sakura' : 'aurora');

// The island opens like the real one: rest on it, or press it.
const island = $('island'), menu = $('island-button');
let later = 0;
const open = (on) => { clearTimeout(later); island.classList.toggle('open', on); menu.setAttribute('aria-expanded', on); };
island.addEventListener('pointerenter', (event) => { if (event.pointerType === 'mouse') { clearTimeout(later); later = setTimeout(open, 140, true); } });
island.addEventListener('pointerleave', (event) => { if (event.pointerType === 'mouse') { clearTimeout(later); later = setTimeout(open, 260, false); } });
let pressed = '';
menu.addEventListener('pointerdown', (event) => { pressed = event.pointerType; });
menu.addEventListener('click', () => { open(pressed === 'mouse' ? true : !island.classList.contains('open')); pressed = ''; });
island.addEventListener('focusout', (event) => { if (!island.contains(event.relatedTarget)) open(false); });
$('island-menu').addEventListener('click', (event) => { if (event.target.closest('a')) open(false); });
document.addEventListener('pointerdown', (event) => { if (!island.contains(event.target)) open(false); });
document.addEventListener('keydown', (event) => { if (event.key === 'Escape') open(false); });

// What the island shows.
const PAGES = {
  home: ['Pause, skip or go back ten seconds without hunting for the tab. Works with Music, Spotify and your browser.', 'The open island with a song, its progress and playback buttons'],
  today: ['Join the next call, tick off a to-do or jot a note without leaving what you are doing. ⌃⌥⌘T opens it ready to type.', 'The open island with three meetings and four to-dos'],
  jump: ['Pick up where you were: recent apps, your AI tools, and your last Claude Code and Codex sessions, one click away.', 'The open island with recent apps, AI tools and coding sessions'],
  sound: ['Turn the music down and leave the call alone: a slider for every app, and a quick switch between headphones and speakers.', 'The open island with two outputs and a volume slider each for Music and Browser'],
  clips: ['Get back what you copied before the last thing. Kept in memory only, and off until you turn it on.', 'The open island with two pieces of copied text'],
  volume: ['Volume, brightness and power peek out for a moment, then tuck themselves away.', 'The island showing a volume bar at 65'],
};
const tabs = [...$('tabs').children], shot = $('shot');
// How wide and high the island is on each page, as parts of the picture's width.
const SIZES = { home: [86.67, 32], today: [86.67, 38], jump: [86.67, 45.67], sound: [86.67, 26.67], clips: [86.67, 19], volume: [58.33, 13.33] };
function show(tab) {
  if (tab.getAttribute('aria-selected') === 'true') return;
  for (const other of tabs) { const on = other === tab; other.setAttribute('aria-selected', on); other.tabIndex = on ? 0 : -1; }
  const page = tab.dataset.art, [wide, high] = SIZES[page], blob = $('blob');
  blob.style.setProperty('--w', `${wide}cqw`);
  blob.style.setProperty('--h', `${high}cqw`);
  [$('shot-words').textContent, shot.alt] = PAGES[page];
  shot.src = `/art/island-${page}.webp`;
  $('screen').setAttribute('aria-labelledby', tab.id);
  shot.classList.remove('drop');
  void shot.offsetWidth;
  shot.classList.add('drop');
}
for (const page of Object.keys(PAGES)) new Image().src = `/art/island-${page}.webp`;
const useful = $('useful'), stick = useful.querySelector('.stick'), pins = matchMedia('(min-width: 861px) and (min-height: 700px) and (prefers-reduced-motion: no-preference)');
const pin = () => useful.classList.toggle('pinned', pins.matches);
pins.addEventListener('change', pin);
pin();
const length = () => (stick.offsetHeight - innerHeight) / tabs.length;
/** Where to scroll for a page, when scrolling is what turns them. */
const turn = (tab) => {
  if (!pins.matches) return show(tab);
  const top = stick.getBoundingClientRect().top + scrollY;
  scrollTo({ top: top + (tabs.indexOf(tab) + 0.5) * length(), behavior: 'smooth' });
};
for (const tab of tabs) tab.addEventListener('click', () => turn(tab));
$('tabs').addEventListener('keydown', (event) => {
  const way = { ArrowRight: 1, ArrowDown: 1, ArrowLeft: -1, ArrowUp: -1 }[event.key];
  if (!way) return;
  event.preventDefault();
  const next = tabs[(tabs.indexOf(document.activeElement) + way + tabs.length) % tabs.length];
  next.focus({ preventScroll: true });
  turn(next);
});

// What scrolling does: turns the pages, walks the pet in the island, and says where you are.
const places = [...document.querySelectorAll('main > section')], NAMES = { hero: 'Boopnook', film: 'The film', friends: 'Friends', useful: 'What it does', safe: 'Is it safe?', get: 'Get Boopnook' };
let before = scrollY, asked = false;
function scrolled() {
  asked = false;
  const moved = scrollY - before;
  before = scrollY;
  if (moved) { face.run = 0.28; face.way = moved > 0 ? 1 : -1; wake(); }
  if (pins.matches) {
    const into = -stick.getBoundingClientRect().top / length();
    if (into > -1 && into < tabs.length + 1) show(tabs[Math.max(0, Math.min(tabs.length - 1, Math.floor(into)))]);
  }
  const here = places.findLast((place) => place.getBoundingClientRect().top < innerHeight * 0.45) ?? places[0], now = $('now');
  if (now.textContent !== NAMES[here.id]) {
    now.textContent = NAMES[here.id];
    now.classList.remove('swap');
    void now.offsetWidth;
    now.classList.add('swap');
  }
}
addEventListener('scroll', () => { if (!asked) { asked = true; requestAnimationFrame(scrolled); } }, { passive: true });

// The friends drop in when they are first seen.
if (!still.matches) {
  friends.classList.add('waiting');
  new IntersectionObserver((entries, watch) => {
    if (!entries.some((entry) => entry.isIntersecting)) return;
    friends.classList.replace('waiting', 'landed');
    watch.disconnect();
  }, { threshold: 0.35 }).observe(friends);
}

$('copy').addEventListener('click', async (event) => {
  const button = event.currentTarget;
  try { await navigator.clipboard.writeText($('sum').textContent); button.textContent = 'Copied'; }
  catch { getSelection().selectAllChildren($('sum')); button.textContent = 'Selected: press Command C'; }
  setTimeout(() => { button.textContent = 'Copy the line'; }, 2500);
});
wake();
