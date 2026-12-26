import AppKit
import Combine
import SwiftUI
import TileCore

/// The first-run welcome: permissions and desktop shortcuts, a choice of keys, then a short practice. It
/// reopens at the setup step if a permission or shortcut goes missing, and closes when both are back.
final class Onboarding: ObservableObject {
  enum Step: Int { case hello, setup, keys, play, done, deep }
  @Published var step = Step.hello { didSet { if step != oldValue { arrange() } } }
  @Published var seen = Set<String>()  // commands run during the current tip
  @Published var done = Set<String>()  // kinds of command tried so far
  private var practice: [NSWindow] = []
  @Published var numbers: [Int: Int] = [:]  // practice window -> window number
  @Published var trusted = Access.granted
  @Published var shortcutsOn = true
  @Published var nudging = false  // System Settings is open, so animate the icon
  @Published var keys = manager.config.keys
  @Published var allPresets = false
  @Published var tip: Tip?
  private var settingUp = false  // ignore our own commands while laying out a tip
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
    // Command-N and Command-W work on the practice windows.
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
    // Posted whenever the Accessibility list changes.
    DistributedNotificationCenter.default().addObserver(
      forName: Notification.Name("com.apple.accessibility.api"), object: nil, queue: .main
    ) { [unowned self] _ in
      // the trust flag updates slightly later
      self.after(0.5) { self.check() }
    }
  }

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
      // leave time to see both ticks
      after(0.8) { if self.step == .setup { self.touring ? self.next() : self.close() } }
    }
    changed()
  }

  /// Set when the user closes setup with only a desktop shortcut missing, so that we don't ask again.
  private static let without = "withoutDesktopShortcuts"

  func start(_ t: Tip) {
    endPractice()
    tip = t
    show(.deep)
  }

  /// `.hello` runs the whole welcome, `.setup` just the setup step.
  func show(_ at: Step = .setup) {
    if at != .deep { tip = nil }
    touring = at == .hello
    keys = manager.config.keys
    allPresets = false
    nudging = false
    let arranged = window != nil && step != at  // already done by `step.didSet`
    step = at
    if window == nil {
      let host = NSHostingController(rootView: WelcomeView(o: self))
      host.sizingOptions = []  // `arrange` sizes the window
      let w = NSWindow(contentViewController: host)
      w.styleMask = [.titled, .closable, .fullSizeContentView]
      w.titlebarAppearsTransparent = true
      w.titleVisibility = .hidden
      w.isMovableByWindowBackground = true
      w.isReleasedWhenClosed = false
      w.level = .floating  // stay above System Settings
      w.collectionBehavior = [.canJoinAllSpaces]  // follow workspace switches
      w.setContentSize(NSSize(width: 680, height: 480))
      w.center()
      NotificationCenter.default.addObserver(forName: NSWindow.willCloseNotification, object: w, queue: .main) {
        [unowned self] _ in
        UserDefaults.standard.set(true, forKey: "welcomed")
        if Access.granted, !self.missing.isEmpty { UserDefaults.standard.set(true, forKey: Onboarding.without) }
        self.window = nil
        self.tip = nil
        self.endPractice()
        manager.returnFocus()
      }
      window = w
    }
    NSApp.activate(ignoringOtherApps: true)
    window?.makeKeyAndOrderFront(nil)
    if !arranged { arrange() }
  }

  func next() {
    guard step.rawValue < Step.done.rawValue, let following = Step(rawValue: step.rawValue + 1) else { return close() }
    step = following == .setup && trusted && shortcutsOn ? .keys : following
  }

  func close() { window?.close() }

  /// Sizes the window for the current step. The long practice uses a small checklist in the corner.
  private func arrange() {
    guard let w = window, let v = (w.screen ?? NSScreen.main)?.visibleFrame else { return }
    if step != .play || !practice.isEmpty { endPractice() }
    if step == .deep {
      // header, one line per step, one row per pad, buttons
      let h = CGFloat(tip.map { 230 + $0.steps.reduce(0) { $0 + 39 + $1.pad.count * 34 } } ?? 400)
      w.setFrame(CGRect(x: v.maxX - 360, y: v.maxY - h - 20, width: 340, height: h), display: true, animate: !reducedMotion)
      done = []
      seen = []
      // Fill splits with a practice window instead of the launcher.
      manager.onSplit = { [unowned self] in self.fillSplit() }
      let windows = (0..<(tip?.windows ?? 1)).compactMap { _ in addPractice() }
      if tip?.tiled == true {
        // Tile them one at a time.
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
      w.setFrame(CGRect(x: v.midX - 340, y: v.midY - 240, width: 680, height: 480), display: true, animate: !reducedMotion)
    }
    if step == .play {
      done = []
      addPractice()
      w.makeKeyAndOrderFront(nil)  // the first exercise moves focus away from here
    }
  }

  @discardableResult func addPractice(on screen: NSScreen? = nil) -> NSWindow? {
    practice.removeAll { !$0.isVisible && !$0.isMiniaturized }
    guard practice.count < 6, let v = (screen ?? window?.screen ?? NSScreen.main)?.visibleFrame else { return nil }
    // Reuse the lowest free number, so that no two windows open in the same place.
    let n = (0..<6).first { i in !practice.contains { $0.title == "Practice \(i + 1)" } } ?? 0
    let guide = step == .deep && window != nil && n == 0 && tip == nil  // the first one lists things to try
    let w = NSWindow(
      // Keep it clear of the full-size welcome window.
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
    // Our windows outlive their closing, so Accessibility never reports them destroyed.
    NotificationCenter.default.addObserver(forName: NSWindow.willCloseNotification, object: w, queue: .main) { _ in
      DispatchQueue.main.async {
        manager.dirtyApps.insert(getpid())
        manager.schedule()
      }
    }
    manager.practising = true
    // A window opened by a script shouldn't take focus.
    if screen == nil { w.makeKeyAndOrderFront(nil) } else { w.orderFrontRegardless() }
    return w
  }

  /// Offers the spare practice windows for the empty half of a split. Escape cancels the split.
  private func fillSplit() {
    guard let s = manager.pendingSplit else { return }
    let tiled = Set(s.tree.windows.compactMap { manager.numbers[$0].map { Int($0) } })
    let spare = practice.filter { $0.isVisible && !tiled.contains($0.windowNumber) }
    manager.pickingForSplit = true  // opening the menu focuses one of our windows, which isn't the user's choice
    resume = { manager.pendingSplit = (s.beside, s.tree, s.axis, Date()) }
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
    let f = manager.wins[s.beside]?.frame ?? .zero  // top-left origin
    let at = CGPoint(x: f.midX, y: (NSScreen.screens.first?.frame.height ?? 0) - f.midY)
    // popUp blocks, so let the split command return first.
    DispatchQueue.main.async {
      NSApp.activate(ignoringOtherApps: true)
      let picked = menu.popUp(positioning: nil, at: at, in: nil)
      manager.pickingForSplit = false
      if !picked { manager.cancelSplit() }
    }
  }

  private var resume: (() -> Void)?

  @objc private func pick(_ item: NSMenuItem) {
    resume?()
    resume = nil
    if let w = item.representedObject as? NSWindow {
      w.makeKeyAndOrderFront(nil)
      DispatchQueue.main.async { manager.focusChanged() }  // no event if it was already key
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

  /// During the basics, focus and move only affect the welcome and its practice window. Returns true if the
  /// command was handled here.
  func take(_ command: String) -> Bool {
    guard step == .play, let welcome = window, !command.contains("--") else { return false }
    let a = command.split(separator: " ").map(String.init)
    // These don't touch any window.
    if ["list-windows", "list-workspaces", "reload-config", "mode", "status", "diagnostics", "enable-desktop-shortcuts"].contains(a.first) {
      return false
    }
    let mine = practice.filter(\.isVisible)
    let key = NSApp.isActive ? NSApp.keyWindow : nil
    if a.first == "focus" {
      let all = [welcome] + mine
      // `nearest` expects a top-left origin.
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
    return false  // run it on the practice window
  }

  /// Ticks off steps as commands run.
  func ran(_ command: String) {
    guard step == .deep, window != nil, !settingUp, let word = command.split(separator: " ").first else { return }
    if let tip {
      seen.insert(command)
      // A pad needs all of its keys. Other steps are ticked by the first matching command.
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

  func choose(_ preset: String) {
    guard preset != keys, Config.edit({
      $0["keys"] = preset
      $0["modes"] = nil
    })
    else { return }
    manager.reload()
    keys = preset
  }

  /// The prompt adds Rejig to the Accessibility list under its current signature. Recent versions of macOS
  /// often don't show the dialog, so open the pane as well.
  func requestAccessibility() {
    Access.request()
    trusted = Access.granted
    if trusted {
      granted()
    } else {
      openAccessibility()
    }
  }

  /// The URL still works on 27.3, where the pane is called System & App Protection Override.
  func openAccessibility() {
    NSWorkspace.shared.open(
      URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility")!)
    nudging = true
    // Make room for the list the icon is dragged into.
    if let w = window, let v = w.screen?.visibleFrame {
      w.setFrame(
        CGRect(origin: CGPoint(x: v.maxX - w.frame.width - 40, y: v.midY - w.frame.height / 2), size: w.frame.size),
        display: true, animate: !reducedMotion)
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
