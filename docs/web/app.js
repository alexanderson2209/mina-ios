import { makeFilters } from "./filters.js";
const all = (selector, inside = document) => [...inside.querySelectorAll(selector)];
const calm = matchMedia("(prefers-reduced-motion: reduce)");
document.documentElement.classList.add("js");

// --- Pictures of the game, 256 x 180 pixels each, through the app's filters ---
const pictures = {};
const picture = name => pictures[name] ??= new Promise((done, failed) => {
  const image = new Image();
  image.onload = () => done(image); image.onerror = failed; image.src = new URL(name + ".png", import.meta.url);
});
let draw = null;
try { draw = makeFilters(); } catch (e) { console.warn("No filters here:", e.message); }
// Without WebGL 2: the plain picture, and photos of the filters from the phone
if (!draw) {
  document.documentElement.classList.add("plain");
  const photo = new Image();
  photo.src = new URL("../images/filters-closeup.jpg", import.meta.url); photo.alt = "The picture without a filter and with CRT, HD and LCD, up close";
  document.querySelector(".closeups").replaceWith(photo);
}
const paint = (image, filter, canvas, view = {}) => {
  try { if (draw) return draw(image, filter, canvas, view); } catch (e) { console.warn(e.message); draw = null; }
  const c = canvas.getContext("2d"), n = view.columns ?? image.width;
  c.imageSmoothingEnabled = false;
  c.drawImage(image, view.x ?? 0, view.y ?? 0, n, n * canvas.height / canvas.width, 0, 0, canvas.width, canvas.height);
};
const sharp = element => Math.min(Math.round(element.clientWidth * Math.min(devicePixelRatio, 3)), 2400);

// --- Two pictures with a line to drag between them ---
const hero = document.querySelector(".phone .compare");
for (const box of all(".compare")) {
  const canvas = box.querySelector("canvas"), input = box.querySelector("input"), left = document.createElement("canvas"), right = document.createElement("canvas");
  let at = +box.dataset.at, ready = false;
  const compose = () => {
    if (!ready) return;
    const c = canvas.getContext("2d"), x = Math.round(canvas.width * at / 100);
    c.drawImage(right, 0, 0);
    if (x > 0) c.drawImage(left, 0, 0, x, canvas.height, 0, 0, x, canvas.height);
  };
  const move = to => { at = Math.max(0, Math.min(100, to)); box.style.setProperty("--at", at); input.value = at; compose(); };
  const render = async () => {
    const [a, b] = await Promise.all([picture(box.dataset.left), picture(box.dataset.right)]), w = sharp(box);
    if (!w) return;
    for (const c of [left, right, canvas]) { c.width = w; c.height = Math.round(w * 180 / 256); }
    paint(a, "off", left); paint(b, box.dataset.filter ?? "off", right);
    ready = true; compose();
  };
  const follow = e => { const r = box.getBoundingClientRect(); move((e.clientX - r.left) / r.width * 100); };
  box.addEventListener("pointerdown", e => {
    if (!draw && box === hero) return;
    box.touched = true; box.setPointerCapture(e.pointerId); follow(e); e.preventDefault(); });
  box.addEventListener("pointermove", e => { if (box.hasPointerCapture(e.pointerId)) follow(e); });
  input.addEventListener("input", () => { box.touched = true; move(+input.value); });
  new ResizeObserver(render).observe(box);
  Object.assign(box, { move, render });
  move(at);
}

// Each one shows by itself, once, what the line does: the first at the start, the other when it comes into view
if (!calm.matches) for (const box of all(".compare")) {
  if (!draw && box === hero) continue;
  const from = 96, to = +box.dataset.at;
  box.move(from);
  const seen = new Promise(done => new IntersectionObserver((entries, watch) => {
    if (entries.some(e => e.isIntersecting)) { watch.disconnect(); done(); }
  }, { threshold: .7 }).observe(box));
  Promise.all([seen, box.render()]).then(() => {
    const start = performance.now() + 500, slide = now => {
      if (box.touched) return;
      const t = Math.max(0, Math.min(1, (now - start) / 1300));
      box.move(to + (from - to) * (1 - t) ** 3);
      if (t < 1) requestAnimationFrame(slide);
    };
    requestAnimationFrame(slide);
  });
}
const choices = all(".choices button");
for (const button of choices) button.addEventListener("click", () => {
  for (const b of choices) b.setAttribute("aria-pressed", b === button);
  hero.dataset.filter = button.dataset.filter;
  document.getElementById("chosen").textContent = button.textContent;
  hero.render();
});

// --- Up close ---
for (const canvas of all("[data-close]")) new ResizeObserver(async () => {
  const image = await picture("close");
  canvas.width = canvas.height = sharp(canvas);
  if (canvas.width) paint(image, canvas.dataset.close, canvas, { x: 104, y: 98, columns: 46 });
}).observe(canvas);

// --- The sea: rows of short waves on a coarse grid, moving a few times a second while it can be seen ---
{
  const sea = document.getElementById("sea"), c = sea.getContext("2d"), CELL = 4;
  const waves = [];
  let width = 0, height = 0, step = 0, seen = true, seed = 7;
  const chance = () => (seed = seed * 16807 % 2147483647) / 2147483647;
  const lay = () => {
    width = Math.ceil(sea.clientWidth / CELL); height = Math.ceil(sea.clientHeight / CELL);
    sea.width = width; sea.height = height; waves.length = 0; seed = 7;
    for (let y = 2; y < height; y += 7) for (let x = -20 * chance(); x < width + 20; x += 16 + 34 * chance()) waves.push([x, y + Math.round(2 * chance()), 4 + Math.round(9 * chance()), chance() < .5 ? 1 : -1, chance()]);
    paintSea();
  };
  const paintSea = () => {
    c.fillStyle = "#0f2733"; c.fillRect(0, 0, width, height);
    for (const [x, y, long, way, phase] of waves) {
      const sway = Math.round(3 * Math.sin(step / 9 + phase * 6.28)), left = Math.round(x) + sway, crest = Math.max(2, Math.round(long / 2));
      c.fillStyle = "#173d49"; c.fillRect(left, y, long, 1); c.fillRect(left + (way > 0 ? long - 1 : 1 - crest), y + way * -1, crest, 1);
      if (phase > .93 && Math.sin(step / 6 + phase * 90) > .5) { c.fillStyle = "#3d8796"; c.fillRect(left + 1, y, 2, 1); }
    }
  };
  new ResizeObserver(lay).observe(sea);
  new IntersectionObserver(([e]) => seen = e.isIntersecting).observe(sea);
  setInterval(() => { if (seen && !document.hidden && !calm.matches) { step++; paintSea(); } }, 140);
}

// --- Install: the visitor's own system first ---
{
  const tabs = all(".tabs button"), select = (tab, focus) => {
    for (const t of tabs) { const on = t === tab; t.setAttribute("aria-selected", on); t.tabIndex = on ? 0 : -1; document.getElementById(t.getAttribute("aria-controls")).hidden = !on; }
    if (focus) tab.focus();
  };
  const system = navigator.userAgentData?.platform ?? navigator.platform ?? "";
  select(tabs[/mac|iphone|ipad/i.test(system) ? 1 : /linux/i.test(system) && !/android/i.test(navigator.userAgent) ? 2 : 0]);
  tabs.forEach((tab, i) => {
    tab.addEventListener("click", () => select(tab));
    tab.addEventListener("keydown", e => { const by = { ArrowRight: 1, ArrowLeft: -1 }[e.key]; if (by) select(tabs[(i + by + tabs.length) % tabs.length], true); });
  });
}
for (const pre of all("pre")) {
  const button = document.createElement("button"), text = pre.textContent;
  button.type = "button"; button.textContent = "Copy"; button.setAttribute("aria-label", "Copy " + text);
  button.addEventListener("click", async () => {
    try { await navigator.clipboard.writeText(text); button.textContent = "Copied"; } catch { getSelection().selectAllChildren(pre.querySelector("code")); button.textContent = "Selected"; }
    setTimeout(() => button.textContent = "Copy", 1600);
  });
  pre.append(button);
}
