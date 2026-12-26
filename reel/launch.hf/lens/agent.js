// The agent's scene, 26.5 to 41.5, through the lens: where the screens hang, and where the camera is. Times match film.js.
import { flat, mix, spot } from "./lens.js";

const E = { lin: k => k, inout: k => k < .5 ? 4 * k ** 3 : 1 - (2 - 2 * k) ** 3 / 2, out: k => 1 - (1 - k) ** 3, soft: k => k * k * (3 - 2 * k) };
const go = (t, a, d, e = "inout") => E[e](Math.min(1, Math.max(0, (t - a) / d)));

export const scene = book => {
  const at = (name, t) => { const r = book.watch[name], f = Math.min(book.frames - 1, Math.max(0, (t - book.from) * book.fps)), i = Math.floor(f), a = r[i], b = r[Math.min(i + 1, r.length - 1)]; return a && b ? mix(a, b, f - i) : a || b; };
  // a caret's place on its own panel, smoothed so the camera glides while the caret jumps
  const caret = (name, on, t, wide = .4) => {
    let sum = [0, 0], w = 0;
    for (let k = -12; k <= 12; k++) { const u = t + k * wide / 12, c = at(name, u), p = at(on, u); if (!c || !p) continue; const s = on === "mine" ? p[2] / 1280 : 1, g = Math.exp(-k * k / 40); sum = [sum[0] + g * (c[0] + c[2] - p[0]) / s, sum[1] + g * (c[1] + c[3] / 2 - p[1]) / s]; w += g; }
    return sum.map(v => v / w);
  };
  const K = .672, away = t => go(t, 26.65, .85) - go(t, 40.25, 1);  // 0: flat on the page, 1: hanging in space
  const mine = t => { const k = away(t), r = at("mine", t); return { name: "mine", at: mix([r[0] + r[2] / 2, r[1] + r[3] / 2, 0], [500, 440, 0], k), size: [r[2], r[3]], pts: [1280, 800], yaw: 20 * k, round: 16 * r[2] / 1280, edge: 3 * r[2] / 1280, shade: 50 }; };
  const agents = t => { const k = go(t, 26.75, .85), out = go(t, 40.25, .7, "soft"); return { name: "agents", at: [mix(2500, 1430, k) + 1100 * out, 440, mix(-300, 0, k)], size: [1280 * K, 800 * K], pts: [1280, 800], yaw: mix(-50, -20, k), round: 11, edge: 2, shade: 50 }; };
  const card = (name, t, a, z) => { const r = at(name, t), k = go(t, a, .45, "out"), o = go(t, z, .25); return { name, at: [960, 800 + 70 * (1 - k), -170], size: [r[2], r[3]], pts: [r[2], r[3]], pitch: -10, round: 18, edge: 2, shade: 40, show: k * (1 - o) }; };
  // the window: on your screen, across, on the agent's, and home
  const LEFT = [545, 38, 357, 530], THERE = [215, 150, 850, 440], DIM = [545, 360, 725, 430];
  const fly = t => {
    const back = t > 39, k = back ? 1 - go(t, 40.25, .5) : go(t, 31.75, .5), here = back ? DIM : LEFT, m = mine(t), a = agents(t), s = [m.size[0] / 1280, K];
    const mid = r => [r[0] + r[2] / 2, r[1] + r[3] / 2], r = mix(here, THERE, k), up = Math.sin(Math.PI * k);
    const p = mix(spot(m, ...mid(here), 1), spot(a, ...mid(THERE), 22), k); p[2] -= 260 * up; p[1] -= 40 * up;
    return { name: "fly", at: p, size: [r[2] * mix(...s, k), r[3] * mix(...s, k)], pts: [r[2], r[3]], yaw: mix(m.yaw, a.yaw, k), pitch: 8 * up, round: 12 * K, edge: 1, shade: 26, show: t >= 31.75 && t < 40.75 ? 1 : 0 };
  };
  const hand = t => { const r = at("hand", t), a = agents(t), k = r[2] / 44, x = (r[0] - 1000 - 18 * k) / K, y = (r[1] - 176 + 27 * k) / K, o = go(t, 32.3, .2, "lin") * (1 - go(t, 36.95, .2, "lin")); const p = spot(a, x, y, 40); return { name: "hand", at: p, size: [k * 164, k * 74], pts: [164, 74], yaw: a.yaw, show: o }; };

  const tag = (name, m, t) => ({ name, at: spot(m, 640, -46, 4), size: [860, 40], pts: [860, 40], yaw: m.yaw, show: go(t, 27.05, .25, "lin") });

  // the camera: a cut where a shot begins, one move inside it
  const row = i => spot(fly(34), 60, 34 + 32 + 44 * i + 22), text = (c, name, t, w) => { const [x, y] = caret(name + "Caret", name === "code" ? "mine" : name, t, w); return spot(c, x, y); };
  const wide = { at: [960, 520, 0], dist: 2230, yaw: 0, pitch: 3, roll: 0, open: 14, look: 1 };
  const between = (a, b, k) => Object.fromEntries(Object.keys(a).map(n => [n, mix(a[n], b[n] ?? a[n], k)]));
  const SHOTS = [
    [26.5, t => { const k = go(t, 26.65, 1, "soft"); return { ...between(flat, { ...wide, yaw: 4 }, k), focus: [960, 440, 0] }; }],
    [27.5, t => {  // close on the command, a caret on the beat; back as it is typed, and up as it is sent
      const c = card("hold", t, 27.1, 32.6), k = go(t, 28, 3.4, "soft"), up = go(t, 31.3, .6), f = text(c, "hold", t, .5);
      const near = { at: spot(c, spot0(c, t, caret("holdCaret", "hold", t)), c.pts[1] / 2), dist: mix(mix(150, 330, go(t, 27.6, 1.2, "soft")), 900, k), yaw: mix(-34, -16, k), pitch: mix(14, 8, k), roll: mix(-5, -1, k), open: mix(22, 20, k), look: 1 };
      return { ...between(near, { ...wide, dist: 2150, yaw: 4 }, up), focus: mix(f, [960, 440, 0], up) }; }],
    [32.5, t => {  // over the agent's shoulder, a row on every beat
      const i = Math.min(3, Math.max(0, t - 32.75)), k = go(t, 32.5, 2.25, "lin"), f = mix(row(0), row(3), i / 3);
      return { at: add(f, [40, 20, 0]), dist: mix(560, 480, k), yaw: mix(18, 8, k), pitch: 6, roll: 2, open: 20, look: 1, focus: f }; }],
    [34.75, t => {  // your code up close, still yours; the agent ticks on behind it
      const m = mine(t), k = go(t, 34.75, 1.75, "lin"), f = text(m, "code", t, .5);
      return { at: add(f, [235, -50, 0]), dist: mix(760, 820, k), yaw: mix(38, 32, k), pitch: 5, roll: -2, open: 24, look: 1, focus: f }; }],
    [36.5, t => {  // the second command, then its answer
      const c = card("list", t, 36.2, 40.1), k = go(t, 38.25, .6), f = text(c, "list", Math.min(t, 38.3), .4), d = go(t, 38.8, 1.4, "lin"), up = go(t, 40, .55);
      const near = { at: spot(c, caret("listCaret", "list", Math.min(t, 38.3))[0] + 40, 40), dist: 390, yaw: 30, pitch: 12, roll: 4, open: 26, look: 1 };
      const read = { at: spot(c, c.pts[0] / 2, c.pts[1] / 2 + 30), dist: 1880 - 70 * d, yaw: 12 - 5 * d, pitch: 6, roll: 1, open: 18, look: 1 };
      return { ...between(between(near, read, k), wide, up), focus: mix(mix(f, spot(c, c.pts[0] / 2, c.pts[1] / 2), k), [960, 440, 0], up) }; }],
    [40.55, t => { const k = go(t, 40.55, .8, "soft"); return { ...between(wide, flat, k), focus: [960, 540, 0] }; }],
  ];
  const add = (a, b) => a.map((v, i) => v + b[i]);
  function spot0(c, t, p) { return mix(p[0], c.pts[0] / 2, go(t, 29.6, 1.9, "soft")); }
  return t => ({
    back: "back", cam: SHOTS.findLast(s => t >= s[0] - 1e-6)[1](t),
    panels: [agents(t), mine(t), ...(t > 27 && t < 32.5 ? [tag("yours", mine(t), t), tag("theirs", agents(t), t)] : []), ...(t >= 31.7 ? [fly(t)] : []), ...(t >= 32.5 && t < 37.3 ? [hand(t)] : []), ...(t >= 27.1 && t < 33.1 ? [card("hold", t, 27.1, 32.6)] : []), ...(t >= 36.2 && t < 40.4 ? [card("list", t, 36.2, 40.1)] : [])],
  });
};
