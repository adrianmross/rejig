// The film: 120 beats a minute, so everything lands on a half second. assets/film.m4a is cut to the same times.
const $ = s => document.querySelector(s);
const tl = gsap.timeline({ paused: true });
const add = (p, html) => { const d = document.createElement("div"); d.innerHTML = html; const e = d.firstElementChild; p.appendChild(e); return e; };

// every move is written from where the last one left off, so any frame can be drawn alone
const last = new Map();
const init = (e, p) => { gsap.set(e, p); last.set(e, { ...(last.get(e) || {}), ...p }); };
const an = (e, t, d, p, ease = "power3.out") => {
  const was = last.get(e), from = {};
  for (const k in p) from[k] = was[k];
  tl.fromTo(e, from, { ...p, duration: d, ease, immediateRender: false }, t);
  Object.assign(was, p);
};
const box = r => ({ x: r[0], y: r[1], width: r[2], height: r[3] });

// ---- the screens
const mine = $("#mine"), agents = $("#agents");
const HOME = { x: 288, y: 40, scale: 1.05 };
const d1 = add(mine, `<div class="desk d1"></div>`), d2 = add(mine, `<div class="desk d2"></div>`);
const mc = add(mine, `<div id="mc"><div class="veil"></div></div>`);
add(mine, `<div class="bar"><b>Finder</b><span>File</span><span>Edit</span><span>View</span><span>Window</span><div class="r"><svg width="18" height="18" viewBox="0 0 18 18"><rect x="1.5" y="1.5" width="6" height="15" rx="1.6" fill="#fff"/><rect x="9" y="1.5" width="7.5" height="6" rx="1.6" fill="#fff"/><rect x="9" y="9" width="7.5" height="7.5" rx="1.6" fill="#fff" opacity=".5"/></svg><div class="n"><i id="n1">1</i><i id="n2">2</i></div><span class="clock">9:41</span></div></div>`);
add(agents, `<div class="desk da"></div>`); add(agents, `<div class="bar"><b>Issues</b><span>File</span><span>Edit</span><span>View</span></div>`);
init(mine, HOME); init(agents, { x: 1960, y: 176, scale: .672, opacity: 0 });
init(d1, { x: 0 }); init(d2, { x: 1280 }); init(mc, { opacity: 0 });
init($("#n1"), { opacity: 1 }); init($("#n2"), { opacity: 0 });
init($("#lights"), { x: -60, y: 30 }); an($("#lights"), 0, 46, { x: 80, y: -40 }, "none");

// ---- the windows, in the screen's points
const STEM = [10, 38, 525, 752], ARM = [545, 38, 725, 312], DIM = [545, 360, 725, 430];
const mess = { br: [470, 92, 690, 470], is: [150, 250, 560, 420], ca: [720, 300, 470, 440], mu: [330, 470, 420, 230], ed: [70, 70, 620, 470] };
const W = {};
let z = 1;
const win = (k, r, desk = d1) => { const e = makeWin(k); desk.appendChild(e); init(e, { ...box(r), scale: 1, opacity: 0, zIndex: z++ }); init(e.querySelector(".ring"), { opacity: 0 }); return e; };
const pop = (e, t) => { an(e, t, .08, { opacity: 1 }, "none"); const r = last.get(e), x = r.x, y = r.y; init(e, { scale: .86, x: x + r.width * .07, y: y + r.height * .07 }); an(e, t, .3, { scale: 1, x, y }, "back.out(1.7)"); };
const go = (e, t, r, d = .34) => an(e, t, d, box(r), "power4.out");
let ringed = null;
const focus = (e, t) => { if (ringed) an(ringed.querySelector(".ring"), t, .1, { opacity: 0 }, "none"); ringed = e; if (e) an(e.querySelector(".ring"), t, .1, { opacity: 1 }, "none"); };
const show = (e, t, on) => { tl.set(e, { opacity: on }, t); last.get(e).opacity = on; };

// ---- words and keys
let capOn = null;
const cap = (t, text, mid) => {
  if (capOn) an(capOn, t - .22, .18, { opacity: 0, y: -14 }, "power2.in");
  capOn = null;
  if (!text) return;
  capOn = add($("#caps"), `<div class="cap ${mid ? "mid" : ""}">${text}</div>`);
  init(capOn, { opacity: 0, y: 22 }); an(capOn, t, .38, { opacity: 1, y: 0 });
};
const svg = p => `<svg width="38" height="38" viewBox="0 0 24 24" fill="none" stroke="#1b1e30" stroke-width="2.6" stroke-linecap="round" stroke-linejoin="round"><path d="${p}"/></svg>`;
const glyph = {
  ctrl: svg("M5 14l7-7 7 7") + "<small>control</small>", opt: svg("M3 6h5l8 12h5M14 6h7") + "<small>option</small>", shift: svg("M12 4l8 8h-4v7H8v-7H4z") + "<small>shift</small>",
  left: svg("M20 12H4M10 6l-6 6 6 6"), right: svg("M4 12h16M14 6l6 6-6 6"), up: svg("M12 20V4M6 10l6-6 6 6"), down: svg("M12 4v16M6 14l6 6 6-6"),
};
const presses = [];
const press = (t, keys, until = t + .42) => {
  const c = add($("#keys"), `<div class="combo">${keys.split(" ").map(k => `<div class="key">${glyph[k] || k}</div>`).join("")}</div>`);
  init(c, { opacity: 0 }); an(c, t - .2, .08, { opacity: 1 }, "none"); an(c, until, .07, { opacity: 0 }, "none");
  c.querySelectorAll(".key").forEach((k, i) => { init(k, { y: 0 }); an(k, t - .06, .06, { y: 7 }, "power2.in"); an(k, t + .13, .16, { y: 0 }); });
  presses.push(t);
};
// typed text: each letter appears, with the caret after it, as its key goes down (typing.js)
const type = (e, { at }, from = 0, until = 99) => {
  const walk = n => [...n.childNodes].forEach(c => { if (c.nodeType === 3) { const f = document.createDocumentFragment(); [...c.data].forEach(x => { const s = document.createElement("span"); s.className = "ch"; s.innerHTML = "<i></i>"; s.prepend(x); f.appendChild(s); }); c.replaceWith(f); } else walk(c); });
  walk(e);
  const all = [...e.querySelectorAll(".ch")];
  all.forEach((s, i) => { tl.set(s, { opacity: 1 }, at[from + i]); tl.set(s.querySelector("i"), { opacity: 0 }, i < all.length - 1 ? at[from + i + 1] : until); });
};

// ---- the logo, from and to three windows
const logo = { base: $("#base"), stem: $("#stem"), arm: $("#arm"), dim: $("#dim") };
const S = 340, LX = 790, LY = 236;
const tileAt = (x, y, w, h) => ({ x: LX + x * S, y: LY + y * S, width: w * S, height: h * S, borderRadius: .055 * S });
const small = { stem: tileAt(.182, .17, .2671, .66), arm: tileAt(.4931, .17, .3249, .2772), dim: tileAt(.4931, .4912, .3249, .3388) };
const big = { stem: STEM, arm: ARM, dim: DIM };
const onStage = r => ({ x: HOME.x + r[0] * HOME.scale, y: HOME.y + r[1] * HOME.scale, width: r[2] * HOME.scale, height: r[3] * HOME.scale, borderRadius: 13 });
gsap.set(logo.base, { left: LX, top: LY, width: S, height: S, borderRadius: S * .225 });
init(logo.base, { opacity: 0, scale: .7 });
for (const k in big) init(logo[k], { ...onStage(big[k]), opacity: 0 });
init($("#name"), { opacity: 0, y: 30 }); init($("#what"), { opacity: 0, y: 30 }); init($("#get"), { opacity: 0, y: 30 });
init($("#root"), {}); last.get(mine).opacity = 1;
const gather = t => {  // windows become the tiles of the icon
  for (const k in big) { an(logo[k], t, .18, { opacity: 1 }, "none"); an(logo[k], t + .15, .6, small[k], "power4.inOut"); }
  an(mine, t + .18, .3, { opacity: 0 }, "none");
  an(logo.base, t + .4, .1, { opacity: 1 }, "none"); an(logo.base, t + .4, .45, { scale: 1 }, "back.out(1.5)");
  an($("#name"), t + .75, .45, { opacity: 1, y: 0 });
};
const scatter = t => {  // and the tiles become windows again
  an($("#name"), t - .1, .2, { opacity: 0, y: -20 }, "power2.in");
  an(logo.base, t, .25, { opacity: 0, scale: .8 }, "power2.in");
  for (const k in big) { an(logo[k], t, .5, onStage(big[k]), "power4.inOut"); an(logo[k], t + .45, .2, { opacity: 0 }, "none"); }
  an(mine, t + .25, .22, { opacity: 1 }, "none");
};

// ==== 0  a mess, and one shortcut that ends it
const { ed, br, is } = Object.assign(W, { br: win("br", mess.br), is: win("is", mess.is), ed: win("ed", mess.ed) });
const ca = win("ca", mess.ca), mu = win("mu", mess.mu);
init(br, { zIndex: 1 }); init(ed, { zIndex: 2 }); init(ca, { zIndex: 3 }); init(is, { zIndex: 4 }); init(mu, { zIndex: 5 });
show(br, 0, 1);
[[ed, .5], [ca, 1], [is, 1.5], [mu, 2]].forEach(([e, t]) => pop(e, t));
cap(.15, "Windows pile up.");
cap(3, "Rejig puts every window\nin its place.");
press(4, "ctrl opt T", 5.4);
[[ed, STEM], [br, ARM], [is, [545, 360, 357, 430]], [ca, [912, 360, 358, 210]], [mu, [912, 580, 358, 210]]].forEach(([e, r], i) => go(e, 4 + i * .02, r, .42));
focus(mu, 4);

// ==== 6  the name
cap(6.1, "");
gather(6);
an($("#what"), 6.95, .45, { opacity: 1, y: 0 }); an($("#what"), 9.1, .2, { opacity: 0, y: -20 }, "power2.in");
show(ca, 7, 0); show(mu, 7, 0);
focus(ed, 7); tl.set(is, box(DIM), 7); Object.assign(last.get(is), box(DIM));
scatter(9.2);

// ==== 10  the keyboard
cap(10, "Focus, move and resize\nfrom the keyboard.");
press(10.5, "ctrl opt right"); focus(br, 10.5);
press(11.25, "ctrl opt down"); focus(is, 11.25);
press(12, "ctrl opt shift up"); go(is, 12, [545, 38, 725, 430]); go(br, 12, [545, 478, 725, 312]);
press(13, "opt =", 13.3); go(is, 13, [545, 38, 725, 480], .25); go(br, 13, [545, 528, 725, 262], .25);
press(13.5, "opt =", 14); go(is, 13.5, [545, 38, 725, 530], .25); go(br, 13.5, [545, 578, 725, 212], .25);
cap(14.5, "Split a tile. The next\nwindow fills it.");
press(15, "opt D"); const LEFT = [545, 38, 357, 530], SLOT = [912, 38, 358, 530];
go(is, 15, LEFT);
const te = win("te", SLOT); init(te, { zIndex: 9 }); pop(te, 15.5); focus(te, 15.55);

// ==== 17  snapping
cap(17, "Or lift one out\nand snap it anywhere.");
press(17.5, "ctrl opt R"); go(te, 17.5, [433, 38, 837, 752]); go(is, 17.5, [545, 38, 725, 530]);
press(18.25, "ctrl opt U"); go(te, 18.25, [10, 38, 625, 371]);
press(19, "ctrl opt C"); go(te, 19, [327, 228, 625, 371]);
press(20, "ctrl opt F", 20.7); go(te, 20, SLOT); go(is, 20, LEFT);

// ==== 21  real desktops
cap(21, "Real macOS desktops.");
const two = { ca: [10, 38, 415, 752], br: [435, 38, 835, 460], mu: [435, 508, 835, 282] };
const on2 = Object.entries(two).map(([k, r]) => { const e = win(k, r, d2); init(e, { opacity: 1 }); return e; });
init(on2[1].querySelector(".ring"), { opacity: 1 });
const slide = (t, to) => { an(d1, t, .5, { x: to === 1 ? 0 : -1280 }, "power3.inOut"); an(d2, t, .5, { x: to === 1 ? 1280 : 0 }, "power3.inOut"); an($("#n1"), t + .2, .1, { opacity: to === 1 ? 1 : 0 }, "none"); an($("#n2"), t + .2, .1, { opacity: to === 2 ? 1 : 0 }, "none"); };
press(21.75, "ctrl 2"); slide(21.75, 2);
cap(23.1, "Mission Control still works.\nSystem Integrity Protection stays on.");
const thumb = (i, cls, wins) => { const e = add(mc, `<div class="th" style="left:${310 + i * 230}px"><p>Desktop ${i + 1}</p><div class="cut"><div class="desk ${cls}"></div></div><div class="sel"></div></div>`); wins.forEach(([k, r]) => e.querySelector(".desk").appendChild(makeWin(k, r))); return e; };
const th = [thumb(0, "d1", [["ed", STEM], ["is", LEFT], ["br", [545, 578, 725, 212]], ["te", SLOT]]), thumb(1, "d2", Object.entries(two)), thumb(2, "d3", [["te", [330, 150, 620, 460]]])];
th.forEach((e, i) => { init(e, { y: -190 }); init(e.querySelector(".sel"), { opacity: i === 1 ? 1 : 0 }); });
d2.style.zIndex = 0; mc.style.zIndex = 1;
const spread = [[130, 240, .69], [470, 240, .69], [470, 577, .69]];
const t0 = 23.25;
// the windows of the desktop being shown lie above the veil while it is open
const stage2 = add(mc, `<div class="desk"></div>`); const lifted = Object.entries(two).map(([k, r]) => { const e = makeWin(k); stage2.appendChild(e); init(e, { ...box(r), scale: 1 }); return e; });
tl.set(d2.children, { visibility: "hidden" }, t0); an(mc, t0, .01, { opacity: 1 }, "none");
init(mc.querySelector(".veil"), { opacity: 0 }); an(mc.querySelector(".veil"), t0, .4, { opacity: 1 }, "power2.out");
lifted.forEach((e, i) => an(e, t0, .5, { x: spread[i][0], y: spread[i][1], scale: spread[i][2] }, "power3.inOut"));
th.forEach(e => an(e, t0, .5, { y: 0 }, "power3.inOut"));
an(th[1].querySelector(".sel"), 25.25, .1, { opacity: 0 }, "none"); an(th[0].querySelector(".sel"), 25.25, .1, { opacity: 1 }, "none");
// picking desktop 1 goes there
an(d1, 25.75, .01, { x: 0 }, "none"); tl.set(d1, { zIndex: 2, transformOrigin: "0 0" }, 25.75);
init(d1, {}); last.get(d1).scale = 1; last.get(d1).y = 0;
tl.fromTo(d1, { x: 310, y: 66, scale: .15625 }, { x: 0, y: 0, scale: 1, duration: .5, ease: "power3.inOut", immediateRender: false }, 25.76);
an($("#n1"), 26, .1, { opacity: 1 }, "none"); an($("#n2"), 26, .1, { opacity: 0 }, "none");
an(mc, 26.3, .01, { opacity: 0 }, "none");

// ==== 26.5  a screen for the agent
cap(26.75, "Give your agent a screen of its own.", 1);
const K = .672, L = { x: 60, y: 176, scale: K }, R = { x: 1000, y: 176, scale: K };
an(mine, 26.75, .7, L, "power3.inOut"); init(agents, { opacity: 1 }); tl.set(agents, { opacity: 1 }, 26.7); gsap.set(agents, { opacity: 0 }); an(agents, 26.85, .7, { x: R.x }, "power3.inOut");
[["#mine-tag", 60], ["#agents-tag", 1000]].forEach(([s, x]) => { init($(s), { x, y: 116, opacity: 0 }); an($(s), 27.4, .3, { opacity: 1 }, "none"); });
const cmd = (t, typed, text, out, until) => {
  const e = add($("#line"), `<div class="cmd"><div class="box"><span class="tx"><b>$</b> <span class="go">${text}</span></span>${out ? `<div class="out">${out[1]}</div>` : ""}</div></div>`);
  init(e, { opacity: 0, y: 16 }); an(e, t - .3, .25, { opacity: 1, y: 0 }); type(e.querySelector(".go"), typed, 0, typed.at.at(-1)); an(e, until, .2, { opacity: 0 }, "none");
  if (out) { const o = e.querySelector(".out"); init(o, { opacity: 0 }); an(o, out[0], .1, { opacity: 1 }, "none"); }
};
cmd(27.6, TYPING.hold, "rejig hold --window-id 4127 --agent-screen", null, 32.9);
// the window goes across; the tiles left behind close up
const fly = $("#fly"); init(fly, { opacity: 0, scale: K }); const fw = makeWin("is"); fly.appendChild(fw);
const at = (s, r) => ({ x: s.x / K + r[0], y: s.y / K + r[1], width: r[2], height: r[3] });
const THERE = [215, 150, 850, 440];
init(fw, at(L, LEFT)); 
tl.set(fly, { opacity: 1 }, 31.75); show(is, 31.75, 0); an(fw, 31.75, .5, at(R, THERE), "power3.inOut");
go(te, 31.9, [545, 38, 725, 530], .4); focus(ed, 31.75);
cap(33.25, "It works there. You keep your screen,\nyour focus and your keyboard.", 1);
// both at work: ticks there, typing here
const hand = $("#hand"); const spot = i => ({ x: R.x + (THERE[0] + 26) * K - 6, y: R.y + (THERE[1] + 34 + 32 + 44 * i + 22) * K - 4 });
init(hand, { x: 1700, y: 640, opacity: 0 }); an(hand, 32.5, .3, { opacity: 1 }, "none");
[0, 1, 2, 3].forEach(i => { const t = 33.5 + i; an(hand, t - .55, .5, spot(i), "power2.inOut"); an(hand, t, .07, { scale: .85 }, "none"); an(hand, t + .07, .12, { scale: 1 }, "none"); });
document.querySelectorAll(".is").forEach(e => [0, 1, 2, 3].forEach(i => { const k = e.querySelectorAll(".tick")[i]; gsap.set(k, { scale: .3 }); tl.to(k, { opacity: 1, scale: 1, duration: .2, ease: "back.out(2)" }, 33.5 + i); }));
type(ed.querySelector(".ty0"), TYPING.code, 0, TYPING.code.at[26]); type(ed.querySelector(".ty1"), TYPING.code, 26);
// your keyboard, under your screen: a key goes down as its letter appears
const board = $("#board"), row = (y, x, s) => s.split(" ").map(k => { const [id, w = 1, name] = k.split("|"); const at = x; x += +w; return [id, at, y, +w, name]; });
const K_ = s => [...s].map(c => "Key" + c + "|1|" + c).join(" ");
[...row(0, 0, "Backquote|1|` " + [..."1234567890"].map(d => `Digit${d}|1|${d}`).join(" ") + " Minus|1|- Equal|1|= Backspace|2|delete"),
 ...row(1, 0, "Tab|1.5|tab " + K_("QWERTYUIOP") + " BracketLeft|1|[ BracketRight|1|] Backslash|1.5|\\"),
 ...row(2, 0, "Caps|1.75|caps " + K_("ASDFGHJKL") + " Semicolon|1|; Quote|1|' Enter|2.25|return"),
 ...row(3, 0, "ShiftLeft|2.25|shift " + K_("ZXCVBNM") + " Comma|1|, Period|1|. Slash|1|/ ShiftRight|2.75|shift"),
 ...row(4, 0, "Control|1.25|control Option|1.25|option Command|1.5|command Space|6 Command2|1.5|command Option2|1.25|option Control2|2.25|control")]
  .forEach(([id, x, y, w, name = ""]) => add(board, `<div class="k" id="k-${id}" style="left:${x * 44}px;top:${y * 30}px;width:${w * 44 - 4}px">${name}<u></u></div>`));
init(board, { opacity: 0, y: 18 }); an(board, 27.2, .35, { opacity: 1, y: 0 }); an(board, 40.3, .2, { opacity: 0 }, "none");
Object.values(TYPING).flatMap(t => t.keys).sort((a, b) => a[1] - b[1]).forEach(([id, down, up]) => {
  const k = $("#k-" + id), lit = k.querySelector("u");
  tl.set(k, { y: 3 }, down); tl.set(lit, { opacity: 1 }, down);  // down on the frame, up a little softer
  tl.set(k, { y: 0 }, up); tl.set(lit, { opacity: .45 }, up); tl.set(lit, { opacity: 0 }, up + .034);
});
focus(te, 36.8);
cap(37, "And script all of it.", 1);
cmd(36.9, TYPING.list, "rejig list-windows", [38.38, `{ "id": 4127, "app": "Issues",\n  "state": <em>"held"</em>, "display": <em>"Rejig Agents"</em> }`], 40.35);
an(hand, 36.95, .2, { opacity: 0 }, "none");

// ==== 40.5  home again, and the end
cap(40.45, ""); focus(ed, 40.4);
an(fw, 40.5, .5, at(L, DIM), "power3.inOut"); an(te, 40.4, .14, { opacity: 0, scale: .94 }, "power2.in"); go(br, 40.55, ARM, .4);
an(agents, 40.6, .5, { x: 1980 }, "power3.in"); ["#mine-tag", "#agents-tag"].forEach(s => an($(s), 40.4, .2, { opacity: 0 }, "none"));
tl.set(is, box(DIM), 41); Object.assign(last.get(is), box(DIM)); show(is, 41, 1); tl.set(is, { zIndex: 20 }, 41); tl.set(fly, { opacity: 0 }, 41);
an(mine, 41, .5, HOME, "power3.inOut");
gather(41.6);
an($("#get"), 42.6, .5, { opacity: 1, y: 0 });

window.__film = { presses };
window.__timelines = window.__timelines || {};
window.__timelines["root"] = tl;
tl.seek(0);
