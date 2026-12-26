// Pictures of parts of a page, each alone and unturned, one for every change: node plates.mjs page.html parts.json out/
import { chromium } from "playwright";
import { mkdirSync, rmSync, writeFileSync, readFileSync } from "node:fs";
import { resolve } from "node:path";

const [page_, parts_, out] = process.argv.slice(2);
const { from, to, fps, scale, parts, watch = [] } = JSON.parse(readFileSync(parts_));
rmSync(out, { recursive: true, force: true }); mkdirSync(out, { recursive: true });
const b = await chromium.launch(), p = await b.newPage({ viewport: { width: 1920, height: 1080 }, deviceScaleFactor: scale });
p.on("pageerror", e => { throw e; });
await p.goto("file://" + resolve(page_)); await p.evaluate(async () => { await document.fonts.ready; });
await p.addStyleTag({ content: `.alone *{visibility:hidden!important}.alone .plate,.alone .plate *{visibility:visible!important}
html.alone,.alone body,.alone #root{background:transparent!important}.alone .on-path{transform:none!important;opacity:1!important;overflow:visible!important}
.alone .plate{transform:none!important;opacity:1!important;position:fixed!important;left:var(--l)!important;top:var(--t)!important;margin:0!important;box-shadow:none!important}` });
const seek = t => p.evaluate(t => { window.__timelines.root.seek(t); }, t);
const N = Math.round((to - from) * fps), book = { from, fps, frames: N + 1, parts: {}, watch: {} };
for (const w of watch) book.watch[w.name] = [];
for (let i = 0; watch.length && i <= N; i++) {  // where things are on the flat page, frame by frame
  await seek(from + i / fps);
  const r = await p.evaluate(ws => ws.map(w => { const e = [...document.querySelectorAll(w.pick)].filter(e => !w.shown || getComputedStyle(e).opacity !== "0").at(-1); if (!e) return null; const r = e.getBoundingClientRect(); return [r.x, r.y, r.width, r.height].map(v => +v.toFixed(2)); }), watch);
  watch.forEach((w, k) => book.watch[w.name].push(r[k]));
}
for (const part of parts) {
  const list = []; let was = null, n = 0;
  const a = Math.max(0, Math.round(((part.from ?? from) - from) * fps)), z = Math.min(N, Math.round(((part.to ?? to) - from) * fps));
  for (let i = a; i <= z; i++) {
    await seek(from + i / fps);
    const [now, w, h] = await p.evaluate(pick => {
      document.documentElement.classList.remove("alone"); document.querySelectorAll(".plate,.on-path").forEach(e => e.classList.remove("plate", "on-path"));
      const e = document.querySelectorAll(pick.pick)[pick.nth || 0]; e.classList.add("plate"); const [l, t, r, b] = pick.pad || [0, 0, 0, 0]; e.style.setProperty("--l", l + "px"); e.style.setProperty("--t", t + "px"); document.documentElement.classList.add("alone");
      for (let q = e.parentElement; q && q !== document.body; q = q.parentElement) q.classList.add("on-path");
      return [e.innerHTML + e.style.width + e.style.height, e.offsetWidth + l + r, e.offsetHeight + t + b];
    }, part);
    if (now === was) continue;
    was = now; const file = `${part.name}-${String(n++).padStart(3, "0")}.png`;
    await p.screenshot({ path: `${out}/${file}`, clip: { x: 0, y: 0, width: w, height: h }, omitBackground: true });
    list.push([i, file, w, h]);
  }
  book.parts[part.name] = list; console.log(part.name, list.length, "pictures");
}
writeFileSync(`${out}/book.json`, JSON.stringify(book)); await b.close();
