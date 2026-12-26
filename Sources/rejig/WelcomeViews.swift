import AppKit
import ServiceManagement
import SwiftUI
import TileCore

var reducedMotion: Bool { NSWorkspace.shared.accessibilityDisplayShouldReduceMotion }

let navy = Color(red: 0.05, green: 0.06, blue: 0.1)

struct WelcomeView: View {
  @ObservedObject var o: Onboarding

  var body: some View {
    Group {
      switch o.step {
      case .hello: Hello(o: o)
      case .setup: Setup(o: o)
      case .keys: Keys(o: o)
      case .play: Play(o: o)
      case .done: Done(o: o)
      case .deep: Deep(o: o)
      }
    }
    .id(o.step)
    .transition(reducedMotion ? .opacity : .opacity.combined(with: .offset(y: 14)))
    .frame(maxWidth: .infinity, maxHeight: .infinity)
    .clipped()
    // In the background so that it doesn't affect the window's size.
    .background { Backdrop().ignoresSafeArea() }
    .animation(.easeInOut(duration: 0.4), value: o.step)
    .foregroundStyle(.white)
    .preferredColorScheme(.dark)
  }
}

private struct Backdrop: View {
  var body: some View {
    TimelineView(.animation(minimumInterval: 1 / 30, paused: reducedMotion)) { time in
      let t = time.date.timeIntervalSinceReferenceDate / 6
      ZStack {
        navy
        Circle().fill(Color(red: 0.42, green: 0.36, blue: 0.98)).frame(width: 420)
          .offset(x: cos(t) * 170, y: sin(t * 1.3) * 90 - 60)
        Circle().fill(Color(red: 0.1, green: 0.55, blue: 0.95)).frame(width: 340)
          .offset(x: -cos(t * 0.8) * 190, y: sin(t) * 110 + 90)
      }
      .blur(radius: 110)
      .overlay(navy.opacity(0.45))
    }
    .ignoresSafeArea()
  }
}

/// Drawn in code so that the tiles can animate.
private struct Logo: View {
  var assembled = true
  var size: CGFloat = 132

  var body: some View {
    let (x, y) = (size * 0.182, size * 0.17)
    let (w, h, gap) = (size - 2 * x, size - 2 * y, size * 0.044)
    let (stem, arm) = (w * 0.42, h * 0.42)
    let bright = LinearGradient(colors: [.white, Color(red: 0.8, green: 0.82, blue: 0.87)], startPoint: .top, endPoint: .bottom)
    ZStack(alignment: .topLeading) {
      RoundedRectangle(cornerRadius: size * 0.225, style: .continuous)
        .fill(
          LinearGradient(
            colors: [Color(red: 0.21, green: 0.23, blue: 0.33), Color(red: 0.06, green: 0.07, blue: 0.1)],
            startPoint: .top, endPoint: .bottom)
        )
        .overlay(RoundedRectangle(cornerRadius: size * 0.225, style: .continuous).strokeBorder(.white.opacity(0.16)))
        .shadow(color: .black.opacity(0.5), radius: size * 0.12, y: size * 0.06)
        .scaleEffect(assembled ? 1 : 0.7)
        .opacity(assembled ? 1 : 0)
        .animation(reducedMotion ? nil : .spring(response: 0.6, dampingFraction: 0.7), value: assembled)
      tile(Color(red: 0.32, green: 0.34, blue: 0.46), w - stem - gap, h - arm - gap, x + stem + gap, y + arm + gap)
        .opacity(assembled ? 1 : 0)
        .animation(reducedMotion ? nil : .easeOut(duration: 0.5).delay(0.75), value: assembled)
      tile(bright, stem, h, x, y).shadow(color: .black.opacity(0.4), radius: size * 0.04, y: size * 0.02)
        .offset(x: assembled ? 0 : -size * 0.5)
        .opacity(assembled ? 1 : 0)
        .animation(reducedMotion ? nil : .spring(response: 0.55, dampingFraction: 0.72).delay(0.3), value: assembled)
      tile(bright, w - stem - gap, arm, x + stem + gap, y).shadow(color: .black.opacity(0.4), radius: size * 0.04, y: size * 0.02)
        .offset(y: assembled ? 0 : -size * 0.5)
        .opacity(assembled ? 1 : 0)
        .animation(reducedMotion ? nil : .spring(response: 0.55, dampingFraction: 0.72).delay(0.5), value: assembled)
    }
    .frame(width: size, height: size)
  }

  private func tile<S: ShapeStyle>(_ fill: S, _ w: CGFloat, _ h: CGFloat, _ x: CGFloat, _ y: CGFloat) -> some View {
    RoundedRectangle(cornerRadius: size * 0.055, style: .continuous).fill(fill).frame(width: w, height: h)
      .padding(.leading, x).padding(.top, y)
  }
}

private struct Hello: View {
  let o: Onboarding
  @State private var assembled = false
  @State private var words = false

  var body: some View {
    VStack(spacing: 18) {
      Logo(assembled: assembled, size: 148)
      Group {
        Text("Rejig").font(.system(size: 52, weight: .bold, design: .rounded))
        Text("Every window in its place.").font(.title3).foregroundStyle(.white.opacity(0.7))
        Button("Get Started") { o.next() }.controlSize(.large).keyboardShortcut(.defaultAction).padding(.top, 14)
      }
      .opacity(words ? 1 : 0)
      .offset(y: words ? 0 : 16)
    }
    .onAppear {
      assembled = true
      withAnimation(reducedMotion ? nil : .easeOut(duration: 0.6).delay(1.1)) { words = true }
    }
  }
}

private struct Setup: View {
  @ObservedObject var o: Onboarding
  @State private var bob = false

  var body: some View {
    VStack(spacing: 16) {
      DragApp().frame(width: 112, height: 112)
        .offset(y: o.nudging && !o.trusted && !Access.added && !reducedMotion && bob ? -10 : 0)
        .animation(o.nudging && !reducedMotion ? .easeInOut(duration: 0.45).repeatForever(autoreverses: true) : .default, value: bob)
        .onChange(of: o.nudging) { bob = $0 }
      Text(Access.steps)
        .multilineTextAlignment(.center)
        .font(.system(size: 13, weight: o.nudging ? .semibold : .regular))
        .foregroundStyle(o.nudging ? Color.accentColor : .white.opacity(0.6))
        .opacity(o.trusted ? 0 : 1)
      VStack(spacing: 1) {
        row(o.trusted, Access.name, "Grant Access", o.requestAccessibility)
        row(o.shortcutsOn, "Desktop shortcuts", "Turn On", o.enableShortcuts)
      }
      .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
      .frame(width: 380)
    }
  }

  private func row(_ done: Bool, _ title: String, _ button: String, _ action: @escaping () -> Void) -> some View {
    HStack(spacing: 10) {
      Image(systemName: done ? "checkmark.circle.fill" : "circle")
        .foregroundStyle(done ? Color.green : .white.opacity(0.35))
        .font(.system(size: 17))
      Text(title)
      Spacer()
      if !done { Button(button, action: action) }
    }
    .padding(.horizontal, 14)
    .frame(height: 46)
    .background(.white.opacity(0.08))
    .animation(.default, value: done)
  }
}

private struct Keys: View {
  @ObservedObject var o: Onboarding
  @State private var query = ""

  var body: some View {
    if o.allPresets { list } else { cards }
  }

  private var cards: some View {
    VStack(spacing: 18) {
      Text("Pick your keys").font(.system(size: 30, weight: .bold, design: .rounded))
      HStack(spacing: 16) {
        card("macos", "macOS", ["⌃", "⌥", "←", "→"], "Control-Option and the arrows")
        card("vim", "Vim", ["⌥", "H", "J", "K", "L"], "Option and the home row")
      }
      Button {
        withAnimation { o.allPresets = true }
      } label: {
        HStack(spacing: 4) {
          Text(["macos", "vim"].contains(o.keys) ? "More" : "More: \(name(o.keys))")
          Image(systemName: "chevron.right").font(.caption.weight(.semibold))
        }
        .foregroundStyle(.white.opacity(0.6))
      }
      .buttonStyle(.plain)
      Text("Every key can be changed later in Settings.").font(.callout).foregroundStyle(.white.opacity(0.5))
      Button("Continue") { o.next() }.controlSize(.large).keyboardShortcut(.defaultAction).padding(.top, 6)
    }
  }

  private func name(_ preset: String) -> String { ["macos": "macOS", "vim": "Vim", "rex": "Rex"][preset] ?? preset }

  /// Shows each preset's keys for focus right and workspace 1.
  private var list: some View {
    let all = ["macos", "vim", "rex"] + manager.config.presets.keys.sorted()
    let shown = FuzzyQuery(query).rank(all) { Searchable(name($0)) }
    return VStack(spacing: 14) {
      Text("All presets").font(.system(size: 30, weight: .bold, design: .rounded))
      TextField("Search", text: $query).textFieldStyle(.roundedBorder).frame(width: 440)
      ScrollView {
        VStack(spacing: 1) {
          ForEach(shown, id: \.self) { preset in
            let main = Config.defaultModes(preset, manager.config.presets)["main"] ?? [:]
            Button {
              o.choose(preset)
              o.next()
            } label: {
              HStack(spacing: 10) {
                Image(systemName: "checkmark").opacity(o.keys == preset ? 1 : 0)
                Text(name(preset))
                Spacer()
                ForEach(["focus right", "workspace 1"], id: \.self) { command in
                  HStack(spacing: 3) {
                    ForEach(Array(keys(main.first { $0.value == [command] }?.key).enumerated()), id: \.offset) {
                      Keycap(text: $0.element, height: 26)
                    }
                  }
                }
              }
              .padding(.horizontal, 14).frame(height: 46)
              .background(.white.opacity(o.keys == preset ? 0.16 : 0.08))
              .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(name(preset))
            .accessibilityAddTraits(o.keys == preset ? .isSelected : [])
          }
          if shown.isEmpty { Text("No preset by that name").foregroundStyle(.white.opacity(0.5)).padding(.top, 12) }
        }
        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
      }
      .frame(width: 440, height: 200)
      Button {
        withAnimation { o.allPresets = false }
      } label: {
        HStack(spacing: 4) {
          Image(systemName: "chevron.left").font(.caption.weight(.semibold))
          Text("Back")
        }
        .foregroundStyle(.white.opacity(0.6))
      }
      .buttonStyle(.plain)
    }
  }

  private func card(_ preset: String, _ title: String, _ caps: [String], _ detail: String) -> some View {
    let chosen = o.keys == preset
    // A button, for keyboard navigation and VoiceOver.
    return Button { o.choose(preset) } label: { face(chosen, title, caps, detail) }
      .buttonStyle(.plain)
      .accessibilityLabel("\(title) keys: \(detail)")
      .accessibilityAddTraits(chosen ? .isSelected : [])
      .animation(.default, value: chosen)
  }

  private func face(_ chosen: Bool, _ title: String, _ caps: [String], _ detail: String) -> some View {
    VStack(spacing: 12) {
      Text(title).font(.system(size: 19, weight: .semibold, design: .rounded))
      HStack(spacing: 5) { ForEach(caps, id: \.self) { Keycap(text: $0, height: 34) } }
      Text(detail).font(.callout).foregroundStyle(.white.opacity(0.6))
    }
    .frame(width: 250, height: 150)
    .background(.white.opacity(chosen ? 0.16 : 0.07), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
    .overlay(
      RoundedRectangle(cornerRadius: 16, style: .continuous)
        .strokeBorder(chosen ? Color.accentColor : .white.opacity(0.15), lineWidth: chosen ? 2 : 1)
    )
    .contentShape(Rectangle())
  }
}

private struct Play: View {
  @ObservedObject var o: Onboarding

  var body: some View {
    let focused = o.done.contains("focus")
    VStack(spacing: 16) {
      Text("The basics").font(.system(size: 30, weight: .bold, design: .rounded))
      Text("Only this window and the practice one respond. Yours stay put.").foregroundStyle(.white.opacity(0.65))
      VStack(spacing: 1) {
        row("focus", "Focus the practice window", "focus left")
        row("move", "Move it to the left of the screen", "move left").opacity(focused ? 1 : 0.45)
        row("back", "Come back to this window", "focus right").opacity(o.done.contains("move") ? 1 : 0.45)
      }
      .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
      .frame(width: 440)
      .padding(.vertical, 6)
      Button(o.done.contains("back") ? "Continue" : "Skip") { o.next() }
        .controlSize(.large).keyboardShortcut(.defaultAction)
      Button {
        o.step = .keys
      } label: {
        HStack(spacing: 4) {
          Image(systemName: "chevron.left").font(.caption.weight(.semibold))
          Text("Change keys")
        }
        .foregroundStyle(.white.opacity(0.6))
      }
      .buttonStyle(.plain)
    }
    .animation(.default, value: o.done)
  }

  private func row(_ kind: String, _ title: String, _ command: String) -> some View {
    Check(o: o, kind: kind, title: title, command: command, cap: 32)
      .padding(.horizontal, 14).frame(height: 52).background(.white.opacity(0.08))
  }
}

/// The long practice, or a tip.
private struct Deep: View {
  @ObservedObject var o: Onboarding

  var body: some View {
    let tasks =
      o.tip.map { tip in tip.steps.indices.map { ("\($0)", tip.steps[$0].title, tip.steps[$0].command, tip.steps[$0].typed, tip.steps[$0].pad) } }
      ?? [
        ("snap", "Snap to a corner", "snap top-left", false, []), ("fullscreen", "Fill the screen", "fullscreen", false, []),
        ("layout", "Float or tile", "layout floating tiling", false, []), ("split", "Split it", "split right", false, []),
        ("resize", "Grow a tile", "resize smart +50", false, []),
      ]
    let finished = o.tip != nil && o.done.count == tasks.count
    VStack(alignment: .leading, spacing: 13) {
      Text(o.tip?.title ?? "Practice").font(.system(size: 22, weight: .bold, design: .rounded))
      Text(o.tip?.blurb ?? "On any window, yours or a practice one.").font(.callout).foregroundStyle(.white.opacity(0.6))
        .fixedSize(horizontal: false, vertical: true)
      ForEach(tasks, id: \.0) { Check(o: o, kind: $0.0, title: $0.1, command: $0.2, cap: 26, typed: $0.3, pad: $0.4) }
      if finished {
        Label("That's all of it", systemImage: "checkmark.seal.fill").foregroundStyle(.green).font(.headline)
      }
      HStack {
        Button("Done") { o.close() }.keyboardShortcut(finished ? .defaultAction : nil)
        if finished, let tip = o.tip { Button("Again") { o.start(tip) } }
        Spacer()
        if o.tip?.windows ?? 1 > 0 {
          Button("Practice Window") {
            o.addPractice()
            o.ran("practice open")
          }.help("Opens another spare window")
        }
      }
      .padding(.top, 6)
    }
    .padding(.horizontal, 22)
    .padding(.top, 30)
    .animation(.default, value: o.done)
  }
}

/// A checklist row. Shows the command's keys, or the command itself if it is meant to be typed.
private struct Check: View {
  @ObservedObject var o: Onboarding
  let kind: String
  let title: String
  let command: String
  let cap: CGFloat
  var typed = false
  var pad: [[String]] = []

  var body: some View {
    let ticked = o.done.contains(kind)
    VStack(alignment: .leading, spacing: 4) {
      HStack(spacing: 8) {
        Image(systemName: ticked ? "checkmark.circle.fill" : "circle")
          .foregroundStyle(ticked ? Color.green : .white.opacity(0.35))
        Text(title)
        Spacer()
        if !typed && pad.isEmpty {
          HStack(spacing: 3) {
            ForEach(Array(path(command).enumerated()), id: \.offset) { Keycap(text: $0.element, height: cap) }
          }
        }
      }
      if !pad.isEmpty { padView }
      if typed {
        // Fill in the ids of the practice windows.
        Text((1...2).reduce(command) { c, n in c.replacingOccurrences(of: "ID\(n)", with: o.numbers[n].map { String($0) } ?? "ID") })
          .font(.system(size: 11, design: .monospaced)).foregroundStyle(.white.opacity(0.75))
          .textSelection(.enabled).padding(.leading, 26)
      }
    }
  }

  /// The modifiers shared by all commands, then a grid of their last keys. Each lights up once used.
  private var padView: some View {
    let all = pad.joined().map(path)
    // The longest common prefix, leaving at least one key each.
    var shared = all.first.map { Array($0.dropLast()) } ?? []
    for p in all { shared = Array(zip(shared, p.dropLast()).prefix { $0 == $1 }.map(\.0)) }
    return HStack(spacing: 6) {
      HStack(spacing: 3) { ForEach(Array(shared.enumerated()), id: \.offset) { Keycap(text: $0.element, height: cap) } }
      Text("+").foregroundStyle(.white.opacity(0.5))
      VStack(spacing: 4) {
        ForEach(Array(pad.enumerated()), id: \.offset) { row in
          HStack(spacing: 4) {
            ForEach(row.element, id: \.self) { command in
              Keycap(text: path(command).dropFirst(shared.count).joined(), height: cap)
                .overlay(RoundedRectangle(cornerRadius: 6).stroke(Color.green, lineWidth: o.seen.contains(command) ? 2 : 0))
                .opacity(o.seen.contains(command) ? 1 : 0.6)
            }
          }
        }
      }
    }
    .padding(.leading, 26)
  }

  /// The keys for a command, going through service mode if that's where it is bound.
  private func path(_ command: String) -> [String] {
    let modes = manager.config.modes
    let main = modes["main"] ?? [:]
    if let k = main.first(where: { $0.value == [command] })?.key { return keys(k) }
    if let app = Tip.appKeys[command] { return app }
    if main.first(where: { $0.value == ["mode service"] }) != nil,
      let k = (modes["service"] ?? [:]).first(where: { $0.value.first == command })?.key
    {
      return [serviceGlyph] + keys(k)
    }
    return []
  }
}

struct PracticeView: View {
  @ObservedObject var o: Onboarding
  let n: Int
  let guide: Bool  // list things to try
  var basics = false  // show the current step of the basics
  @Environment(\.controlActiveState) private var active

  var body: some View {
    let hue = [0.72, 0.58, 0.45, 0.08, 0.92, 0.3][(n - 1) % 6]
    let main = manager.config.modes["main"] ?? [:]
    let tries = [
      ("Snap me to a side", "move right"), ("Top-left quarter", "snap top-left"), ("Fill the screen", "fullscreen"),
      ("Put me in the layout", "layout floating tiling"), ("Then split me", "split right"),
    ]
    VStack(spacing: guide ? 9 : 6) {
      if guide {
        Text("Try these on me").font(.system(size: 20, weight: .bold, design: .rounded)).padding(.bottom, 4)
        ForEach(tries, id: \.1) { title, command in
          HStack(spacing: 8) {
            Text(title)
            Spacer()
            HStack(spacing: 3) {
              ForEach(Array(keys(main.first { $0.value == [command] }?.key).enumerated()), id: \.offset) {
                Keycap(text: $0.element, height: 24)
              }
            }
          }
          .frame(width: 300)
        }
      } else if basics {
        let (say, command) =
          !o.done.contains("focus")
          ? ("Focus this window", "focus left")
          : !o.done.contains("move")
            ? ("Move me to the left of the screen", "move left") : ("Now go back to the tutorial", "focus right")
        Text(say).font(.system(size: 22, weight: .bold, design: .rounded))
        HStack(spacing: 4) {
          ForEach(Array(keys(main.first { $0.value == [command] }?.key).enumerated()), id: \.offset) {
            Keycap(text: $0.element, height: 38)
          }
        }
        .padding(.vertical, 8)
        Button("Skip") { o.next() }
      } else {
        Text("\(n)").font(.system(size: 84, weight: .bold, design: .rounded))
        Text(active == .key ? "Focused" : "Practice window").font(.title3).opacity(0.7)
        if let id = o.numbers[n] {
          Text("id \(String(id))").font(.system(size: 13, design: .monospaced)).opacity(0.5).textSelection(.enabled)
        }
      }
    }
    .foregroundStyle(.white)
    .opacity(active == .key || basics ? 1 : 0.55)
    .animation(.default, value: o.done)
    .frame(minWidth: 200, maxWidth: .infinity, minHeight: 140, maxHeight: .infinity)
    .background(
      LinearGradient(
        colors: [Color(hue: hue, saturation: 0.55, brightness: 0.55), Color(hue: hue, saturation: 0.7, brightness: 0.25)],
        startPoint: .topLeading, endPoint: .bottomTrailing)
    )
    .clipped()
    .ignoresSafeArea()
    .preferredColorScheme(.dark)
  }
}

private struct Keycap: View {
  let text: String
  var height: CGFloat = 40

  var body: some View {
    Text(text).font(.system(size: height * 0.44, weight: .medium, design: .rounded))
      .frame(minWidth: height * 0.5).padding(.horizontal, height * 0.22).frame(height: height)
      .background(.white.opacity(0.14), in: RoundedRectangle(cornerRadius: height * 0.24, style: .continuous))
      .overlay(RoundedRectangle(cornerRadius: height * 0.24, style: .continuous).strokeBorder(.white.opacity(0.22)))
  }
}

private struct Done: View {
  let o: Onboarding
  @State private var login = SMAppService.mainApp.status == .enabled

  var body: some View {
    VStack(spacing: 16) {
      Logo(size: 96)
      Text("You're set").font(.system(size: 34, weight: .bold, design: .rounded))
      Text("Rejig lives in the menu bar, showing each display's workspace.").foregroundStyle(.white.opacity(0.65))
      Toggle("Start at login", isOn: $login).toggleStyle(.checkbox)
        .onChange(of: login) { on in
          let service = SMAppService.mainApp
          do { try on ? service.register() : service.unregister() } catch { login = service.status == .enabled }
        }
      HStack(spacing: 12) {
        Button("Change Keys…") {
          o.close()
          o.openSettings()
        }
        Button("Keep Practicing") { o.step = .deep }.help("Snaps, splits and layouts, on your own windows")
        Button("Done") { o.close() }.keyboardShortcut(.defaultAction)
      }
      .controlSize(.large)
      .padding(.top, 8)
    }
  }
}

private struct DragApp: NSViewRepresentable {
  func makeNSView(context _: Context) -> DragIcon {
    let image = NSWorkspace.shared.icon(forFile: Bundle.main.bundlePath)
    image.size = NSSize(width: 112, height: 112)  // defaults to 32 pt
    let icon = DragIcon(image: image)
    icon.toolTip = Access.added ? nil : "Drag me into the list"
    return icon
  }

  func updateNSView(_: DragIcon, context _: Context) {}
}

/// Dragging this drags the app bundle, for dropping into System Settings.
private final class DragIcon: NSImageView, NSDraggingSource {
  override var mouseDownCanMoveWindow: Bool { false }

  override func mouseDown(with event: NSEvent) {
    let item = NSDraggingItem(pasteboardWriter: Bundle.main.bundleURL as NSURL)
    item.setDraggingFrame(bounds, contents: image)
    beginDraggingSession(with: [item], event: event, source: self)
  }

  func draggingSession(_: NSDraggingSession, sourceOperationMaskFor _: NSDraggingContext) -> NSDragOperation {
    .copy
  }
}
