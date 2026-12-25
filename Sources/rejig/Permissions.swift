import AppKit
import Combine
import ServiceManagement
import SwiftUI
import TileCore

/// The permission to move other apps' windows. Its place in System Settings has had three names.
enum Access {
  /// From macOS 27.3 it can be given for chosen apps only, and AXIsProcessTrusted is true of that too. These
  /// ask about every app; looked up by name, since the SDK of an older Xcode has not got them.
  private static let everyApp: [String: Any] = {
    func constant(_ name: String) -> String? {
      dlsym(UnsafeMutableRawPointer(bitPattern: -2), name)?  // RTLD_DEFAULT
        .assumingMemoryBound(to: Unmanaged<CFString>.self).pointee.takeUnretainedValue() as String?
    }
    guard let target = constant("kAXTrustedCheckOptionTargetBundleIdentifier"),
      let all = constant("kAXTrustedCheckTargetAllApplications")
    else { return [:] }  // without them the answer is AXIsProcessTrusted's
    return [target: all]
  }()

  /// Whether Rejig may move every app's windows. A window manager with some of them is no use.
  static var granted: Bool { AXIsProcessTrustedWithOptions(everyApp as CFDictionary) }
  /// Allowed, but only for some apps.
  static var partial: Bool { !granted && AXIsProcessTrusted() }
  /// Has macOS ask for it: for every app, or it would have nothing to ask someone who allowed a few.
  static func request() {
    let prompt = kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String
    _ = AXIsProcessTrustedWithOptions(everyApp.merging([prompt: true]) { $1 } as CFDictionary)
  }

  /// macOS 27.3 and later: added with the + under the list, which no longer takes a dropped icon.
  static let added = ProcessInfo.processInfo.isOperatingSystemAtLeast(.init(majorVersion: 27, minorVersion: 3, patchVersion: 0))
  static let name =
    added
    ? "System & App Protection Override"
    : ProcessInfo.processInfo.operatingSystemVersion.majorVersion >= 27 ? "Device Control and Data Access" : "Accessibility"

  /// Where macOS's file picker will find Rejig: Homebrew and `make install` put it in different places.
  private static var folder: String {
    let at = Bundle.main.bundleURL.deletingLastPathComponent().path
    return at == "/Applications" ? "Applications" : (at as NSString).abbreviatingWithTildeInPath
  }

  static var steps: String {
    if !added { return "Grant Access, then switch Rejig on in the list" }
    return partial
      ? "Rejig is limited to chosen apps. Remove it with −, then\nadd it with + and choose Override System Protections, not Choose Apps"
      : "Grant Access, click + and choose Rejig from \(folder). Then Override System Protections,\nOK beside each item, Allow System & App Protection Override, and Modify Settings"
  }
}

/// The first-run welcome and the setup it leads into: a hello, the two things
/// Rejig needs (Accessibility, to move windows; macOS's "Switch to Desktop"
/// shortcuts, to change workspace), a choice of keys, three basics to try, and
/// a goodbye that offers a longer practice. Later on
/// the same window opens at the setup step whenever one of the two goes missing,
/// and closes by itself once both are back.
final class Onboarding: ObservableObject {
  enum Step: Int { case hello, setup, keys, play, done, deep }
  @Published var step = Step.hello { didSet { if step != oldValue { arrange() } } }
  @Published var seen = Set<String>()  // a tip's commands run so far, lighting its pads' keys
  @Published var done = Set<String>()  // the kinds of command tried on the practice windows
  private var practice: [NSWindow] = []
  @Published var numbers: [Int: Int] = [:]  // practice window n's window number, the id scripts use
  @Published var trusted = Access.granted
  @Published var shortcutsOn = true
  @Published var nudging = false  // Settings was opened: point at the drag
  @Published var keys = manager.config.keys
  @Published var allPresets = false  // the keys step is showing its full list
  @Published var tip: Tip?  // the tip the corner checklist is playing, if any
  private var settingUp = false  // our own commands, laying out a tip's windows: nothing to tick
  var openSettings: () -> Void = {}
  private var touring = false
  private var window: NSWindow?
  private let spaces: Spaces
  private let granted: () -> Void
  private let changed: () -> Void

  init(_ spaces: Spaces, granted: @escaping () -> Void, changed: @escaping () -> Void) {
    self.spaces = spaces
    self.granted = granted
    self.changed = changed
    // as in any app: Cmd-N opens another practice window, Cmd-W closes the one in front, this one too
    NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [unowned self] e in
      guard manager.practising, e.modifierFlags.intersection(.deviceIndependentFlagsMask) == .command else { return e }
      switch e.charactersIgnoringModifiers {
      case "n":
        self.addPractice()
        self.ran("practice open")
      case "w" where self.practice.contains { $0 === e.window }:
        e.window?.close()
        self.ran("practice close")
      case "w" where e.window === self.window: e.window?.close()
      default: return e
      }
      return nil
    }
    // macOS posts this whenever the Accessibility list changes: no polling
    DistributedNotificationCenter.default().addObserver(
      forName: Notification.Name("com.apple.accessibility.api"), object: nil, queue: .main
    ) { [unowned self] _ in
      // the trust flag flips a beat after the notification
      self.after(0.5) { self.check() }
    }
  }

  /// Desktops whose "Switch to Desktop N" shortcut is off.
  var missing: [Int] { (1...max(spaces.desktops, 1)).prefix(9).filter { spaces.shortcut($0) == nil } }

  func check() {
    trusted = Access.granted
    shortcutsOn = missing.isEmpty
    if trusted { granted() }
    let ready = trusted && shortcutsOn
    if shortcutsOn { UserDefaults.standard.removeObject(forKey: Onboarding.without) }
    if window == nil {
      if !UserDefaults.standard.bool(forKey: "welcomed") {
        show(.hello)
      } else if !trusted || !shortcutsOn && !UserDefaults.standard.bool(forKey: Onboarding.without) {
        show(.setup)
      }
    } else if ready, step == .setup {
      // a beat to see both ticks
      after(0.8) { if self.step == .setup { self.touring ? self.next() : self.close() } }
    }
    changed()
  }

  /// The setup was closed with nothing but a desktop shortcut missing: the user's choice, not asked about again
  /// until a workspace key needs it. The menu keeps "Finish Setup…".
  private static let without = "withoutDesktopShortcuts"

  /// Plays a tip: its steps in the corner, on practice windows of its own.
  func start(_ t: Tip) {
    endPractice()
    tip = t
    show(.deep)
  }

  /// `.hello` plays the whole welcome; `.setup` is only the two rows.
  func show(_ at: Step = .setup) {
    if at != .deep { tip = nil }
    touring = at == .hello
    keys = manager.config.keys
    allPresets = false
    nudging = false
    let arranged = window != nil && step != at  // by the change of step itself
    step = at
    if window == nil {
      let host = NSHostingController(rootView: WelcomeView(o: self))
      host.sizingOptions = []  // `arrange` sizes the window: small beside the practice windows, full otherwise
      let w = NSWindow(contentViewController: host)
      w.styleMask = [.titled, .closable, .fullSizeContentView]
      w.titlebarAppearsTransparent = true
      w.titleVisibility = .hidden
      w.isMovableByWindowBackground = true
      w.isReleasedWhenClosed = false
      w.level = .floating  // stays beside System Settings while you work in it
      w.collectionBehavior = [.canJoinAllSpaces]  // and comes along when a workspace key is tried
      w.setContentSize(NSSize(width: 680, height: 480))
      w.center()
      NotificationCenter.default.addObserver(forName: NSWindow.willCloseNotification, object: w, queue: .main) {
        [unowned self] _ in
        UserDefaults.standard.set(true, forKey: "welcomed")
        if Access.granted, !self.missing.isEmpty { UserDefaults.standard.set(true, forKey: Onboarding.without) }
        self.window = nil
        self.tip = nil
        self.endPractice()
        manager.giveBack()
      }
      window = w
    }
    NSApp.activate(ignoringOtherApps: true)
    window?.makeKeyAndOrderFront(nil)
    if !arranged { arrange() }
  }

  func next() {
    guard step.rawValue < Step.done.rawValue, let following = Step(rawValue: step.rawValue + 1) else { return close() }
    // nothing to set up: straight to the keys
    step = following == .setup && trusted && shortcutsOn ? .keys : following
  }

  func close() { window?.close() }

  /// Every step is the full window, except the optional longer practice at the
  /// end, which shrinks it to a checklist in the corner over the user's windows.
  private func arrange() {
    guard let w = window, let v = (w.screen ?? NSScreen.main)?.visibleFrame else { return }
    if step != .play || !practice.isEmpty { endPractice() }
    if step == .deep {
      // title and blurb, a line per step and a row per pad, then the buttons
      let h = CGFloat(tip.map { 230 + $0.steps.reduce(0) { $0 + 39 + $1.pad.count * 34 } } ?? 400)
      w.setFrame(CGRect(x: v.maxX - 360, y: v.maxY - h - 20, width: 340, height: h), display: true, animate: !still)
      done = []
      seen = []
      // a split needs something to fill its new half: here a practice window, not the launcher
      manager.onSplit = { [unowned self] in self.fillSplit() }
      let windows = (0..<(tip?.windows ?? 1)).compactMap { _ in addPractice() }
      if tip?.tiled == true {
        // into the layout, one after another, once Rejig has met them
        settingUp = true
        func tile(_ rest: ArraySlice<NSWindow>) {
          guard let w = rest.first else {
            settingUp = false
            return
          }
          manager.run("layout floating tiling --window-id \(w.windowNumber)") { _, _ in
            DispatchQueue.main.async { tile(rest.dropFirst()) }
          }
        }
        after(0.4) { tile(windows[...]) }
      }
      return
    }
    if w.frame.width != 680 {
      w.setFrame(CGRect(x: v.midX - 340, y: v.midY - 240, width: 680, height: 480), display: true, animate: !still)
    }
    if step == .play {
      done = []
      addPractice()  // one window beside the welcome, to try the basics on
      w.makeKeyAndOrderFront(nil)  // focus starts here: moving it across is the first thing to try
    }
  }

  /// A spare window to try things on: it floats over the layout until asked into it.
  @discardableResult func addPractice(on screen: NSScreen? = nil) -> NSWindow? {
    practice.removeAll { !$0.isVisible && !$0.isMiniaturized }
    guard practice.count < 6, let v = (screen ?? window?.screen ?? NSScreen.main)?.visibleFrame else { return nil }
    // the first number going spare: two alike would open on the same spot and not be told apart
    let n = (0..<6).first { i in !practice.contains { $0.title == "Practice \(i + 1)" } } ?? 0
    let guide = step == .deep && window != nil && n == 0 && tip == nil  // the longer practice's first one says what to try on it
    let w = NSWindow(
      // left of the welcome while it is full size, so the two don't cover each other
      contentRect: CGRect(
        x: (step == .play ? max(v.minX + 20, v.midX - 830) : v.midX - 300) + CGFloat(n) * 36,
        y: v.midY - 120 - CGFloat(n) * 36, width: 460, height: guide ? 360 : 300),
      styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView], backing: .buffered,
      defer: false)
    w.title = "Practice \(n + 1)"
    w.titlebarAppearsTransparent = true
    w.isReleasedWhenClosed = false
    w.contentViewController = NSHostingController(
      rootView: PracticeView(o: self, n: n + 1, guide: guide, basics: step == .play && window != nil && n == 0))
    w.setContentSize(NSSize(width: 460, height: guide ? 360 : 300))
    practice.append(w)
    numbers[n + 1] = w.windowNumber
    // a window of ours is kept after closing, so Accessibility never calls it destroyed: we say so ourselves
    NotificationCenter.default.addObserver(forName: NSWindow.willCloseNotification, object: w, queue: .main) { _ in
      DispatchQueue.main.async {
        manager.dirty.insert(getpid())
        manager.schedule()
      }
    }
    manager.practising = true
    // one opened on another screen, for a script, must not take the keyboard from whoever is typing
    if screen == nil { w.makeKeyAndOrderFront(nil) } else { w.orderFrontRegardless() }
    return w
  }

  /// In place of the launcher: the new half goes to a practice window, picked from
  /// the spare ones by number, or to a new one. Escape gives the half back.
  private func fillSplit() {
    guard let s = manager.armed else { return }
    let tiled = Set(s.tree.windows.compactMap { manager.numbers[$0].map { Int($0) } })
    let spare = practice.filter { $0.isVisible && !tiled.contains($0.windowNumber) }
    manager.picking = true  // coming forward for the menu gives one of ours the focus: not the pick
    resume = { manager.armed = (s.beside, s.tree, s.axis, Date()) }
    let menu = NSMenu()
    for w in spare + [nil] {
      let item = NSMenuItem(
        title: w?.title ?? "New Practice Window", action: #selector(pick(_:)),
        keyEquivalent: w.map { String($0.title.suffix(1)) } ?? "n")
      item.keyEquivalentModifierMask = []
      item.target = self
      item.representedObject = w
      menu.addItem(item)
    }
    let f = manager.wins[s.beside]?.frame ?? .zero  // top-left origin: turned over for AppKit
    let at = CGPoint(x: f.midX, y: (NSScreen.screens.first?.frame.height ?? 0) - f.midY)
    // the menu holds the main thread while it is up: opened once the split command has returned
    DispatchQueue.main.async {
      NSApp.activate(ignoringOtherApps: true)
      let picked = menu.popUp(positioning: nil, at: at, in: nil)
      manager.picking = false
      if !picked { manager.cancelSplit() }
    }
  }

  private var resume: (() -> Void)?

  @objc private func pick(_ item: NSMenuItem) {
    resume?()
    resume = nil
    if let w = item.representedObject as? NSWindow {
      w.makeKeyAndOrderFront(nil)
      DispatchQueue.main.async { manager.focusChanged() }  // it may have been key already: no event then
    } else {
      addPractice()
    }
  }

  func endPractice() {
    manager.onSplit = nil
    guard manager.practising else { return }
    practice.forEach { $0.close() }
    numbers = [:]
    practice = []
    manager.practising = false
  }

  /// During the basics the keys reach only the welcome and its practice window, a
  /// workspace of their own: focus moves between the two, and nothing of the
  /// user's is focused, moved or switched away. True when the command stops here.
  func take(_ command: String) -> Bool {
    guard step == .play, let welcome = window, !command.contains("--") else { return false }
    let a = command.split(separator: " ").map(String.init)
    // queries and housekeeping touch no window
    if ["list-windows", "list-workspaces", "reload-config", "mode", "status", "diagnostics", "enable-desktop-shortcuts"].contains(a.first) {
      return false
    }
    let mine = practice.filter(\.isVisible)
    let key = NSApp.isActive ? NSApp.keyWindow : nil
    if a.first == "focus" {
      let all = [welcome] + mine
      // top-left origin, as `nearest` expects
      let frames = Dictionary(
        uniqueKeysWithValues: all.indices.map { i -> (Int, CGRect) in
          let f = all[i].frame
          return (i, CGRect(x: f.minX, y: -f.maxY, width: f.width, height: f.height))
        })
      let from = all.firstIndex { $0 == key } ?? 0
      if let dir = a.last.flatMap(Direction.init), let to = nearest(from: frames[from]!, dir, in: frames), to != from {
        NSApp.activate(ignoringOtherApps: true)
        all[to].makeKeyAndOrderFront(nil)
        if to != 0 { done.insert("focus") } else if done.contains("move") { done.insert("back") }
      }
      return true
    }
    guard let key, mine.contains(key) else { return true }
    if a.first == "move" { done.insert("move") }
    return false  // on to the practice window, for real
  }

  /// A command just ran: tick it off the practice checklist.
  func ran(_ command: String) {
    guard step == .deep, window != nil, !settingUp, let word = command.split(separator: " ").first else { return }
    if let tip {
      // the first step not yet done that this command makes
      seen.insert(command)
      // a pad is done once each of its keys has run; any other step, by the first not yet done this command makes
      let pads = tip.steps.indices.filter { !tip.steps[$0].pad.isEmpty && Set(tip.steps[$0].pad.joined()).isSubset(of: seen) }
      if let i = tip.steps.indices.first(where: {
        !done.contains("\($0)") && tip.steps[$0].pad.isEmpty && command.hasPrefix(tip.steps[$0].match ?? tip.steps[$0].command)
      }) {
        done.insert("\(i)")
      }
      done.formUnion(pads.map { "\($0)" })
      if done.count == tip.steps.count { Tips.finished.insert(tip.id) }
      return
    }
    done.insert(word == "workspace-back-and-forth" ? "workspace" : String(word))
  }

  /// A keybinding preset, as Settings would choose it.
  func choose(_ preset: String) {
    guard preset != keys, Config.edit({
      $0["keys"] = preset
      $0["modes"] = nil
    })
    else { return }
    manager.reload()
    keys = preset
  }

  /// Asks for Accessibility, then opens the pane. The prompt call registers Rejig in the
  /// Accessibility list bound to the build's current signature — on recent macOS it often shows
  /// no dialog at all, so the pane is opened too: either way the user has a switch to flip. A
  /// stale entry from an older signature can't sit "on" without trusting this binary.
  func requestAccessibility() {
    Access.request()
    trusted = Access.granted
    if trusted {
      granted()
    } else {
      openAccessibility()
    }
  }

  /// The address kept its old name: on 27.3 it opens System & App Protection Override.
  func openAccessibility() {
    NSWorkspace.shared.open(
      URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility")!)
    nudging = true
    // out of the way of the list the icon is dragged into
    if let w = window, let v = w.screen?.visibleFrame {
      w.setFrame(
        CGRect(origin: CGPoint(x: v.maxX - w.frame.width - 40, y: v.midY - w.frame.height / 2), size: w.frame.size),
        display: true, animate: !still)
    }
  }

  func enableShortcuts() {
    spaces.enableShortcuts()
    // macOS takes a moment to apply them
    after(0.5) { self.check() }
  }

  private func after(_ seconds: Double, _ work: @escaping () -> Void) {
    DispatchQueue.main.asyncAfter(deadline: .now() + seconds, execute: work)
  }
}

/// Reduce Motion is on: windows and pictures go straight to where they end.
private var still: Bool { NSWorkspace.shared.accessibilityDisplayShouldReduceMotion }

let navy = Color(red: 0.05, green: 0.06, blue: 0.1)

private struct WelcomeView: View {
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
    .transition(still ? .opacity : .opacity.combined(with: .offset(y: 14)))
    .frame(maxWidth: .infinity, maxHeight: .infinity)
    .clipped()
    // behind, so its wide lights don't set the window's size; and up under the title bar
    .background { Backdrop().ignoresSafeArea() }
    .animation(.easeInOut(duration: 0.4), value: o.step)
    .foregroundStyle(.white)
    .preferredColorScheme(.dark)
  }
}

/// Two soft lights drifting behind everything.
private struct Backdrop: View {
  var body: some View {
    TimelineView(.animation(minimumInterval: 1 / 30, paused: still)) { time in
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

/// The icon, drawn live so its tiles can slide into place.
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
        .animation(still ? nil : .spring(response: 0.6, dampingFraction: 0.7), value: assembled)
      tile(Color(red: 0.32, green: 0.34, blue: 0.46), w - stem - gap, h - arm - gap, x + stem + gap, y + arm + gap)
        .opacity(assembled ? 1 : 0)
        .animation(still ? nil : .easeOut(duration: 0.5).delay(0.75), value: assembled)
      tile(bright, stem, h, x, y).shadow(color: .black.opacity(0.4), radius: size * 0.04, y: size * 0.02)
        .offset(x: assembled ? 0 : -size * 0.5)
        .opacity(assembled ? 1 : 0)
        .animation(still ? nil : .spring(response: 0.55, dampingFraction: 0.72).delay(0.3), value: assembled)
      tile(bright, w - stem - gap, arm, x + stem + gap, y).shadow(color: .black.opacity(0.4), radius: size * 0.04, y: size * 0.02)
        .offset(y: assembled ? 0 : -size * 0.5)
        .opacity(assembled ? 1 : 0)
        .animation(still ? nil : .spring(response: 0.55, dampingFraction: 0.72).delay(0.5), value: assembled)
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
      // the logo builds first, then the words rise under it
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
      withAnimation(still ? nil : .easeOut(duration: 0.6).delay(1.1)) { words = true }
    }
  }
}

private struct Setup: View {
  @ObservedObject var o: Onboarding
  @State private var bob = false

  var body: some View {
    VStack(spacing: 16) {
      DragApp().frame(width: 112, height: 112)
        .offset(y: o.nudging && !o.trusted && !Access.added && !still && bob ? -10 : 0)
        .animation(o.nudging && !still ? .easeInOut(duration: 0.45).repeatForever(autoreverses: true) : .default, value: bob)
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
      // the rest stay out of the way: a quiet "More" turns this screen into the whole list, to search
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

  /// Every preset, with the two keys that show its shape: focus right, and the first workspace.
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
            // picking one is the answer: on to the next step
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
    // a button, so that it can be reached with Tab and VoiceOver too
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

/// Three basics, in the welcome itself, on one practice window beside it.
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
      // the keys were only just chosen: a way back to choose again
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

/// The optional longer practice, or a tip: a checklist in the corner, over real windows.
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

/// One line of a checklist: ticked once that kind of command has run. It shows
/// the keys that run the command (through service mode if that is where it is
/// bound), or the command itself to type.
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
        // the practice windows' own ids in place of ID1, ID2: a command that runs as shown
        Text((1...2).reduce(command) { c, n in c.replacingOccurrences(of: "ID\(n)", with: o.numbers[n].map { String($0) } ?? "ID") })
          .font(.system(size: 11, design: .monospaced)).foregroundStyle(.white.opacity(0.75))
          .textSelection(.enabled).padding(.leading, 26)
      }
    }
  }

  /// The pad: the keys the commands share, once, then a grid of the last key of each,
  /// lit once its command has run.
  private var padView: some View {
    let all = pad.joined().map(path)
    // the longest run of keys every one starts with, leaving each at least its own last key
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

  /// The keys to press: in the main mode, or service mode's key then its own.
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

/// A window with nothing in it to lose: something to move. Each has its own
/// colour and number; the tour's first one lists what to try on it.
private struct PracticeView: View {
  @ObservedObject var o: Onboarding
  let n: Int
  let guide: Bool  // the longer practice's list of things to try
  var basics = false  // the tutorial's: says what to do next, one step at a time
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
    image.size = NSSize(width: 112, height: 112)  // it comes at 32 pt and an image view won't scale it up
    let icon = DragIcon(image: image)
    icon.toolTip = Access.added ? nil : "Drag me into the list"
    return icon
  }

  func updateNSView(_: DragIcon, context _: Context) {}
}

/// The app's icon, draggable as the app itself, for dropping into the Settings list.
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
