// What is on the screens: plain made-up windows, drawn in HTML so they reflow as real ones do.
const bar = t => `<div class="tb"><i></i><i></i><i></i><span>${t}</span></div>`;
const code = [
  "<u>struct</u> <em>Layout</em> {", "  <u>var</u> gap = <q>5</q>", "",
  "  <u>func</u> <em>tiles</em>(_ n: Int, in r: Rect)", "    -> [Rect] {",
  "    <u>let</u> w = (r.w - gap * (n - 1)) / n", "    <u>return</u> (0..&lt;n).map { i in",
  "      Rect(x: r.x + i * (w + gap),", "           y: r.y, w: w, h: r.h)", "    }", "  }", "}", "",
];
const typed = ["// thirds, for the wide display", "let wide = Layout(gap: 8)", "let rects = wide.tiles(3, in: screen)", "rects.forEach(place)"];
const issue = (n, t, k = "") => `<div class="row ${k}"><div class="o"><div class="tick"><svg width="13" height="13" viewBox="0 0 13 13"><path d="M2.5 7l3 3 5-6.5" fill="none" stroke="#fff" stroke-width="2.2" stroke-linecap="round" stroke-linejoin="round"/></svg></div></div><span>${n}</span>${t}</div>`;
const inside = {
  ed: bar("Layout.swift") + `<div class="body"><pre>${code.map((l, i) => `<s>${i + 1}</s>${l}`).join("\n")}\n${typed.map((l, i) => `<s>${i + 14}</s><span class="ty ty${i}">${l}</span>`).join("\n")}</pre></div>`,
  br: `<div class="tb"><i></i><i></i><i></i><div class="url">fieldnotes.example</div></div><div class="body"><div class="hero"></div><h3>A week in the Dolomites</h3><p>Four huts, three passes and one very long lunch. The route starts at the lake and climbs through larch before the first ridge.</p><p>Pack light, book the huts early, and carry more water than you think.</p><p>Day one is the gentlest: nine kilometres, most of it in the shade.</p></div>`,
  is: bar("Issues") + `<div class="body"><div class="g">This week</div>${issue(42, "Resize is one point off", "r0")}${issue(45, "Test on two displays", "r1")}${issue(47, "Tidy the settings page", "r2")}${issue(48, "Write release notes", "r3")}${issue(51, "Update the screenshots", "r4")}${issue(53, "Check dark mode", "r5")}</div>`,
  te: bar("Terminal") + `<div class="body"><pre><b>~/layout</b> swift test\n<i>Building for debugging…</i>\nTest Suite 'All tests' passed\n  gaps            <b>ok</b>\n  thirds          <b>ok</b>\n  two displays    <b>ok</b>\n<b>~/layout</b> </pre></div>`,
  ca: bar("Calendar") + `<div class="body"><div class="hr">9 AM</div><div class="hr">10 AM</div><div class="hr">11 AM</div><div class="hr">12 PM</div><div class="hr">1 PM</div><div class="hr">2 PM</div><div class="hr">3 PM</div><div class="hr">4 PM</div><div class="hr">5 PM</div><div class="hr">6 PM</div><div class="hr">7 PM</div><div class="hr">8 PM</div><div class="hr">9 PM</div><div class="hr">10 PM</div><div class="ev" style="top:6px;height:40px;background:#d9e8ff;color:#1c5fc0">Stand-up</div><div class="ev" style="top:84px;height:94px;background:#dff5e3;color:#23803c">Design review</div><div class="ev" style="top:240px;height:66px;background:#ffe5d6;color:#bb5514">Lunch with Sam</div><div class="ev" style="top:370px;height:92px;background:#eadfff;color:#6a3cc4">Focus time</div></div>`,
  mu: bar("Music") + `<div class="body"><div class="art"></div><div class="tx">Slow Morning<small>Paper Lanterns</small></div><div class="pr"></div></div>`,
};
const makeWin = (kind, r) => {
  const e = document.createElement("div");
  e.className = "win " + kind;
  e.innerHTML = `<div class="in">${inside[kind]}</div><div class="ring"></div>`;
  if (r) Object.assign(e.style, { left: r[0] + "px", top: r[1] + "px", width: r[2] + "px", height: r[3] + "px" });
  return e;
};
