// Film a scene: node shoot.mjs scene.js plates/ out.mp4 [from to] | node shoot.mjs scene.js plates/ stills/ t1,t2,...
import { chromium } from "playwright";
import { createServer } from "node:http";
import { spawn } from "node:child_process";
import { readFileSync, writeFileSync, mkdirSync } from "node:fs";
import { dirname, extname, join, resolve, normalize } from "node:path";
import { fileURLToPath } from "node:url";

const here = process.env.LENS || dirname(fileURLToPath(import.meta.url)), [scene, plates, out, a, z] = process.argv.slice(2), book = JSON.parse(readFileSync(join(plates, "book.json")));
const type = { ".js": "text/javascript", ".html": "text/html", ".json": "application/json", ".png": "image/png" };
const web = createServer((q, r) => {
  const path = normalize(decodeURIComponent(q.url.split("?")[0])), file = path.startsWith("/plates/") ? join(resolve(plates), path.slice(8)) : join(here, path);
  try { const body = readFileSync(file); r.writeHead(200, { "content-type": type[extname(file)] || "" }).end(body); } catch { r.writeHead(404).end(); }
}).listen(0, "127.0.0.1");
await new Promise(k => web.once("listening", k));
const b = await chromium.launch(), p = await b.newPage({ viewport: { width: 1920, height: 1080 } });
p.on("pageerror", e => { console.error(e.message); process.exit(1); });
await p.goto(`http://127.0.0.1:${web.address().port}/stage.html?plates=plates&scene=${scene}`); await p.waitForFunction("window.ready");
const shot = async t => Buffer.from((await p.evaluate(async t => { await film(t); return document.querySelector("#film").toDataURL("image/jpeg", .97); }, t)).split(",")[1], "base64");
if (a && !z) { mkdirSync(out, { recursive: true }); for (const t of a.split(",").map(Number)) writeFileSync(`${out}/${t.toFixed(2)}.jpg`, await shot(t)); }
else {
  const from = +(a ?? book.from), to = +(z ?? book.from + (book.frames - 1) / book.fps), n = Math.round((to - from) * book.fps);
  const ff = spawn("ffmpeg", ["-v", "error", "-y", "-f", "image2pipe", "-c:v", "mjpeg", "-framerate", book.fps, "-i", "-", "-vf", "scale=out_color_matrix=bt709:out_range=tv,format=yuv420p", "-c:v", "libx264", "-crf", "12", "-preset", "medium", "-colorspace", "bt709", "-color_primaries", "bt709", "-color_trc", "bt709", "-g", "30", out], { stdio: ["pipe", "inherit", "inherit"] });
  for (let i = 0; i < n; i++) if (!ff.stdin.write(await shot(from + i / book.fps))) await new Promise(k => ff.stdin.once("drain", k));
  ff.stdin.end(); await new Promise(k => ff.on("close", k));
}
await b.close(); web.close();
