import AppKit

/// macOS has no public API to list, identify, switch or populate Spaces. This uses:
///
/// - Identity: the window server's Space ids (private, read-only). If those are unavailable, an invisible
///   marker window on each Space, checked with `NSWindow.isOnActiveSpace`.
/// - Switching: the user's own "Switch to Desktop N" shortcuts, or `Swipe` if configured.
/// - Numbers: the window server's list. The fallback is macOS's Spaces preferences at launch, then learning a
///   Space's number whenever we switch to it.
final class Spaces {
  private var markers: [Int: NSWindow] = [:]
  private var release: (() -> Void)?
  private(set) var shown: [NSScreen: Int] = [:]
  private(set) var desktops = 0
  private var learned: [Int: Int] = [:]  // Space key -> desktop number
  private var lastActive: [NSScreen: Int] = [:]
  private var asked: (n: Int, at: Date)?
  private(set) var ranges: [NSScreen: Range<Int>] = [:]
  var current: Int?
  var previous: Int?
  // The counters invalidate old timeouts.
  private var awaited: (n: Int, then: (Bool) -> Void)?
  private var carried: ((Bool) -> Void)?
  private var moved = false
  private var waits = 0
  private var carries = 0
  /// "slide" presses the shortcuts, "short" and "instant" use `Swipe`.
  var switching = "slide" { didSet { if switching != oldValue { failedSwipes = 0 } } }
  private var failedSwipes = 0  // consecutive swipes that went nowhere
  /// Until relaunch or until the style changes.
  private var swipesRejected: Bool { failedSwipes >= 3 }
  private var lastSwipe: (display: String, to: Int, n: Int, at: Date)?
  private var swipeInProgress: Bool { lastSwipe.map { Date().timeIntervalSince($0.at) < 0.5 } ?? false }

  init() {
    let saved = savedNumbers()
    lastActive = Dictionary(active(), uniquingKeysWith: { a, _ in a })
    for (screen, key) in lastActive { learned[key] = saved[screen] }
    infer(lastActive)
    shown = lastActive.compactMapValues { learned[$0] }
    current = NSScreen.screens.first.flatMap { shown[$0] }
  }

  // Private API, read-only. Returns nil if a macOS update removes it.
  private let liveSpaces: () -> [[String: Any]]? = {
    typealias Connection = @convention(c) () -> Int32
    typealias Copy = @convention(c) (Int32) -> Unmanaged<CFArray>?
    let anywhere = UnsafeMutableRawPointer(bitPattern: -2)  // RTLD_DEFAULT
    guard let connection = dlsym(anywhere, "CGSMainConnectionID"),
      let copy = dlsym(anywhere, "CGSCopyManagedDisplaySpaces")
    else { return { nil } }
    return {
      unsafeBitCast(copy, to: Copy.self)(unsafeBitCast(connection, to: Connection.self)())?
        .takeRetainedValue() as? [[String: Any]]
    }
  }()
  private var numbersFromServer = false
  private var desktopOfSpace: [Int: Int] = [:]
  private var uuidOfDesktop: [Int: String] = [:]
  private var shortcutNumber: [Int: Int] = [:]  // our desktop number -> the N in "Switch to Desktop N"
  /// UUID of the agent screen, whose desktop isn't numbered.
  var hiddenDisplay: String? { didSet { spaceChanged() } }

  // Private API, read-only. Accessibility doesn't list windows on hidden Spaces, so this is the only way to
  // find their desktop.
  private let spacesOf: (CGWindowID) -> [Int]? = {
    typealias Connection = @convention(c) () -> Int32
    typealias Copy = @convention(c) (Int32, Int32, CFArray) -> Unmanaged<CFArray>?
    let anywhere = UnsafeMutableRawPointer(bitPattern: -2)  // RTLD_DEFAULT
    guard let connection = dlsym(anywhere, "CGSMainConnectionID"), let copy = dlsym(anywhere, "CGSCopySpacesForWindows")
    else { return { _ in nil } }
    return { window in
      // 7 = all Spaces, visible or not
      unsafeBitCast(copy, to: Copy.self)(unsafeBitCast(connection, to: Connection.self)(), 7, [window] as CFArray)?
        .takeRetainedValue() as? [Int]
    }
  }()

  func refresh() { _ = savedNumbers() }

  /// A desktop may just have been added in Mission Control.
  func exists(_ n: Int) -> Bool {
    refresh()
    return desktops == 0 || (1...desktops).contains(n)
  }

  /// Whether a Space id still exists. True if we can't tell.
  func has(_ space: Int) -> Bool { !numbersFromServer || desktopOfSpace[space] != nil }

  func uuid(of n: Int) -> String? { uuidOfDesktop[n] }
  func space(of n: Int) -> Int? { desktopOfSpace.first { $0.value == n }?.key }

  func number(of space: Int) -> Int? { desktopOfSpace[space] }
  var all: Set<Int> { Set(desktopOfSpace.keys) }
  func isOn(_ space: Int, _ window: CGWindowID) -> Bool { spacesOf(window) == [space] }
  func isShowing(_ space: Int) -> Bool { active().contains { $0.1 == space } }

  func pressShortcut(_ n: Int) -> Bool {
    guard let s = shortcut(n) else { return false }
    press(s, n)
    return true
  }

  /// Desktops that hold one of these windows. A window on every desktop counts for none.
  func occupied(by windows: [CGWindowID]) -> Set<Int> {
    Set(windows.compactMap { spacesOf($0) }.filter { $0.count == 1 }.compactMap { desktopOfSpace[$0[0]] })
  }

  func desktop(of window: CGWindowID) -> Int? {
    spacesOf(window)?.lazy.compactMap { self.desktopOfSpace[$0] }.first
  }

  /// macOS's saved Spaces, used when the window server isn't available.
  private func filedSpaces() -> [[String: Any]] {
    let domain = "com.apple.spaces" as CFString
    CFPreferencesAppSynchronize(domain)
    let conf = CFPreferencesCopyAppValue("SpacesDisplayConfiguration" as CFString, domain) as? [String: Any]
    return (conf?["Management Data"] as? [String: Any])?["Monitors"] as? [[String: Any]] ?? []
  }

  /// Desktop numbers as Mission Control counts them, across displays and without full-screen Spaces.
  /// The preferences fallback can be several seconds stale. Only its desktop count is trusted after launch.
  private func savedNumbers() -> [NSScreen: Int] {
    var out: [NSScreen: Int] = [:]
    desktops = 0
    ranges = [:]
    desktopOfSpace = [:]
    uuidOfDesktop = [:]
    shortcutNumber = [:]
    var counted = 0
    let live = liveSpaces()
    numbersFromServer = live != nil
    for monitor in live ?? filedSpaces() {
      guard let spaces = monitor["Spaces"] as? [[String: Any]] else { continue }
      let ordinary = spaces.filter { $0["type"] as? Int == 0 }
      let uuids = ordinary.compactMap { $0["uuid"] as? String }
      let display = monitor["Display Identifier"] as? String
      // macOS numbers the agent screen's desktop too, ours skip it.
      defer { counted += uuids.count }
      if display != nil, display == hiddenDisplay { continue }
      for (i, space) in ordinary.enumerated() {
        if let id = space["id64"] as? Int { desktopOfSpace[id] = desktops + i + 1 }
        // The first desktop's UUID is empty.
        if let uuid = space["uuid"] as? String { uuidOfDesktop[desktops + i + 1] = uuid.isEmpty ? "first on \(display ?? "")" : uuid }
        shortcutNumber[desktops + i + 1] = counted + i + 1
      }
      defer { desktops += uuids.count }
      let screen = display == "Main" ? NSScreen.screens.first : NSScreen.screens.first { $0.uuid == display }
      if let screen { ranges[screen] = desktops + 1..<desktops + 1 + uuids.count }
      if let screen, let now = (monitor["Current Space"] as? [String: Any])?["uuid"] as? String,
        let i = uuids.firstIndex(of: now)
      {
        out[screen] = desktops + i + 1
      }
    }
    return out
  }

  /// Works out numbers that have only one possible value.
  private func infer(_ now: [NSScreen: Int]) {
    for (screen, key) in now {
      guard let range = ranges[screen] else { continue }
      if range.count == 1 {
        learned = learned.filter { $0.value != range.lowerBound }
        learned[key] = nil
      }
      let free = range.filter { !learned.values.contains($0) }
      if learned[key] == nil, free.count == 1 { learned[key] = free[0] }
    }
  }

  private func arrive(_ n: Int) {
    guard n != current else { return }
    previous = current
    current = n
  }

  /// A stable key for the Space showing on each screen: its window server id, or a negative marker id. Skips
  /// screens showing a full-screen Space.
  func active() -> [(NSScreen, Int)] {
    if let live = liveSpaces() {
      return live.compactMap { monitor in
        let display = monitor["Display Identifier"] as? String
        guard let screen = display == "Main" ? NSScreen.screens.first : NSScreen.screens.first(where: { $0.uuid == display }),
          let space = monitor["Current Space"] as? [String: Any], space["type"] as? Int == 0,
          let id = space["id64"] as? Int
        else { return nil }
        return (screen, id)
      }
    }
    var out: [(NSScreen, Int)] = []
    for screen in NSScreen.screens {
      if let key = markers.filter({ $0.value.isOnActiveSpace && $0.value.screen == screen }).keys.max() {
        out.append((screen, key))
        continue
      }
      let w = NSWindow(
        contentRect: CGRect(x: screen.frame.midX, y: screen.frame.midY, width: 1, height: 1),
        styleMask: .borderless, backing: .buffered, defer: false)
      w.isReleasedWhenClosed = false
      w.alphaValue = 0
      w.ignoresMouseEvents = true
      w.hasShadow = false
      w.collectionBehavior = [.stationary, .ignoresCycle]
      w.orderFrontRegardless()
      guard w.isOnActiveSpace else {
        w.close()
        continue
      }
      let key = (markers.keys.min() ?? 0) - 1
      markers[key] = w
      out.append((screen, key))
    }
    return out
  }

  func shortcut(_ n: Int) -> (key: CGKeyCode, flags: CGEventFlags)? {
    let all = CFPreferencesCopyAppValue("AppleSymbolicHotKeys" as CFString, hotkeys) as? [String: Any]
    guard let entry = all?["\(117 + (shortcutNumber[n] ?? n))"] as? [String: Any], (entry["enabled"] as? NSNumber)?.boolValue == true,
      let p = (entry["value"] as? [String: Any])?["parameters"] as? [Int], p.count == 3
    else { return nil }
    return (CGKeyCode(p[1]), CGEventFlags(rawValue: UInt64(p[2])))
  }

  private let hotkeys = "com.apple.symbolichotkeys" as CFString

  /// Enables "Switch to Desktop 1" to "9", keeping any custom keys.
  func enableShortcuts() {
    var all = CFPreferencesCopyAppValue("AppleSymbolicHotKeys" as CFString, hotkeys) as? [String: Any] ?? [:]
    for (i, digit) in [18, 19, 20, 21, 23, 22, 26, 28, 25].enumerated() {
      var entry =
        all["\(118 + i)"] as? [String: Any]
        ?? ["value": ["type": "standard", "parameters": [65535, digit, Int(CGEventFlags.maskControl.rawValue)]]]
      entry["enabled"] = true
      all["\(118 + i)"] = entry
    }
    CFPreferencesSetAppValue("AppleSymbolicHotKeys" as CFString, all as CFDictionary, hotkeys)
    CFPreferencesAppSynchronize(hotkeys)
    // macOS only rereads its shortcuts at login or when this tool runs.
    let p = Process()
    p.executableURL = URL(
      fileURLWithPath: "/System/Library/PrivateFrameworks/SystemAdministration.framework/Resources/activateSettings")
    p.arguments = ["-u"]
    try? p.run()
  }

  /// Returns false if the shortcut is disabled. `then` gets whether the switch succeeded.
  func switchTo(_ n: Int, then: ((Bool) -> Void)? = nil) -> Bool {
    let s = shortcut(n)
    // `shown` is out of date during a swipe.
    let showing = shown.values.contains(n) && !swipeInProgress
    if showing || !swipe(to: n) {
      guard let s else { return false }
      press(s, n)
    }
    guard let then else { return true }
    if showing {
      after(0.2) { then(true) }
      return true
    }
    finish(false)
    awaited = (n, then)
    waits += 1
    let mine = waits
    after(2) { if self.waits == mine { self.finish(false) } }
    return true
  }

  /// Swipes act on the display under the pointer, so this returns false for desktops elsewhere.
  private func swipe(to n: Int) -> Bool {
    guard switching != "slide", !swipesRejected, NSEvent.pressedMouseButtons == 0, let w = position(to: n), w.screen.frame.contains(NSEvent.mouseLocation)
    else { return false }
    let from = lastSwipe.flatMap { swipeInProgress && $0.display == w.display ? $0.to : nil } ?? w.now
    guard from != w.to else { return swipeInProgress }
    guard Swipe.go(w.to - from, over: switching == "short" ? 0.08 : 0) else { return false }
    let at = Date()
    lastSwipe = (w.display, w.to, n, at)
    expect(n)
    after(0.6) {
      // Still the latest swipe, and it hasn't arrived.
      guard self.lastSwipe?.at == at, let now = self.position(to: n) else { return }
      guard now.now != now.to else { return self.failedSwipes = 0 }
      self.failedSwipes += 1
      self.lastSwipe = nil
      if let s = self.shortcut(n) { self.press(s, n) }
    }
    return true
  }

  /// Full-screen Spaces count, because a swipe stops at them.
  func position(to n: Int) -> (screen: NSScreen, display: String, now: Int, to: Int, count: Int)? {
    refresh()
    for monitor in liveSpaces() ?? [] {
      let row = (monitor["Spaces"] as? [[String: Any]] ?? []).map { $0["id64"] as? Int }
      guard let display = monitor["Display Identifier"] as? String,
        let to = row.firstIndex(where: { $0.flatMap { desktopOfSpace[$0] } == n }),
        let id = (monitor["Current Space"] as? [String: Any])?["id64"] as? Int, let now = row.firstIndex(of: id),
        let screen = display == "Main" ? NSScreen.screens.first : NSScreen.screens.first(where: { $0.uuid == display })
      else { continue }
      return (screen, display, now, to, row.count)
    }
    return nil
  }

  private func finish(_ ok: Bool) {
    let f = awaited
    awaited = nil
    f?.then(ok)
  }

  /// Drags a window to desktop `n`: hold its title bar, press the shortcut, release after the switch.
  /// Windows without a bare title bar, like some video players, stay behind.
  /// `then` gets whether the desktop changed.
  func carry(_ frame: CGRect, to n: Int, then: ((Bool) -> Void)? = nil) -> Bool {
    guard let s = shortcut(n), release == nil else { return false }
    carried = then
    moved = false
    carries += 1  // separate from `waits`, so that a switch can't cancel the mouse-up
    let mine = carries
    let home = CGEvent(source: nil)?.location ?? .zero
    // Find bare title bar near the middle of the top edge, avoiding tabs, buttons and fields.
    let bare = ["AXWindow", "AXToolbar", "AXGroup", "AXStaticText", "AXSplitGroup"]
    let spots = stride(from: frame.minX + 90, to: frame.maxX - 40, by: 50).map { CGPoint(x: $0, y: frame.minY + 8) }
    let grab =
      spots.filter { p in
        var hit: AXUIElement?
        AXUIElementCopyElementAtPosition(AXUIElementCreateSystemWide(), Float(p.x), Float(p.y), &hit)
        return hit.flatMap { Win(el: $0, pid: 0).get(kAXRoleAttribute) }.map(bare.contains) ?? false
      }.min { abs($0.x - frame.midX) < abs($1.x - frame.midX) } ?? CGPoint(x: frame.midX, y: frame.minY + 6)
    let held = CGPoint(x: grab.x, y: grab.y + 40)
    mouse(.leftMouseDown, grab)
    release = { [unowned self] in
      self.mouse(.leftMouseUp, held)
      CGWarpMouseCursorPosition(home)
    }
    // Move far enough to register as a drag.
    for step in 1...4 {
      after(0.03 * Double(step)) { self.mouse(.leftMouseDragged, CGPoint(x: grab.x, y: grab.y + CGFloat(step) * 10)) }
    }
    after(0.3) { self.press(s, n) }
    after(1.5) { if self.carries == mine { self.letGo() } }  // the Space never changed
    return true
  }

  /// Call on NSWorkspace.activeSpaceDidChangeNotification.
  func spaceChanged() {
    let now = Dictionary(active(), uniquingKeysWith: { a, _ in a })
    let arrived = now.filter { lastActive[$0.key] != $0.value }
    lastActive = now
    let numbers = savedNumbers()
    // If two displays changed at once, pick the one that holds this desktop.
    let key = asked.flatMap { a in
      !numbersFromServer && Date().timeIntervalSince(a.at) < 1.5
        ? arrived.first { ranges[$0.key]?.contains(a.n) ?? true }?.value : nil
    }
    if let key, let a = asked {
      learned = learned.filter { $0.value != a.n }
      learned[key] = a.n
    }
    if numbersFromServer { for (screen, key) in now { learned[key] = numbers[screen] } } else { infer(now) }
    // A swipe across several Spaces reports each one. Ignore those in between.
    if key == nil, let n = arrived.values.compactMap({ learned[$0] }).first, !swipeInProgress || lastSwipe?.n == n {
      arrive(n)
    }
    asked = nil
    shown = numbersFromServer ? numbers : now.compactMapValues { learned[$0] }
    if release != nil {
      moved = true
      after(0.3) { self.letGo() }
    }
    if let n = awaited?.n, shown.values.contains(n) { after(swipeInProgress ? 0.1 : 0.4) { self.finish(true) } }
  }

  /// Call before adding or removing a desktop, and the result afterwards: later desktops get other numbers.
  func renumbering() -> () -> Void {
    let (now, before) = (current.flatMap(space), previous.flatMap(space))
    return {
      self.spaceChanged()
      guard self.numbersFromServer else { return }
      let was = now.flatMap { self.desktopOfSpace[$0] }
      if let was, self.shown.values.contains(was) {
        self.current = was
        self.previous = before.flatMap { self.desktopOfSpace[$0] }
      } else {
        // The one that was showing is gone, or the command went to another.
        let screen = self.ranges.first { $0.value.contains(self.current ?? 0) }?.key
        self.current = screen.flatMap { self.shown[$0] } ?? self.shown.values.first
        self.previous = was
      }
    }
  }

  func describe() -> String {
    let shortcuts = (1...9).map { "\($0):\(shortcut($0) == nil ? "off" : "on")" }.joined(separator: " ")
    return """
      separate Spaces per display: \(NSScreen.screensHaveSeparateSpaces)
      "Switch to Desktop N" shortcuts: \(shortcuts)
      switching: \(switching)\(swipesRejected ? ", but macOS did not take it, so the shortcuts are used" : "")
      workspace: \(current.map(String.init) ?? "unknown"), previous: \(previous.map(String.init) ?? "unknown")
      desktop numbers from: \(numbersFromServer ? "window server (private, read-only)" : "preferences and learning")
      Spaces seen: \(max(markers.count, learned.count)), desktops: \(desktops), showing: \(shown.map { "\($0.key.localizedName)=\($0.value)" }.sorted())
      """
  }

  private func expect(_ n: Int) {
    arrive(n)
    asked = (n, Date())
  }

  private func press(_ s: (key: CGKeyCode, flags: CGEventFlags), _ n: Int) {
    expect(n)
    for down in [true, false] {
      let e = CGEvent(keyboardEventSource: nil, virtualKey: s.key, keyDown: down)
      e?.flags = down ? s.flags : []
      e?.post(tap: .cghidEventTap)
    }
  }

  private func letGo() {
    guard let r = release else { return }
    release = nil
    r()
    let (c, went) = (carried, moved)
    carried = nil
    after(0.1) { c?(went) }  // after the mouse-up
  }

  private func mouse(_ type: CGEventType, _ at: CGPoint) {
    let e = CGEvent(mouseEventSource: nil, mouseType: type, mouseCursorPosition: at, mouseButton: .left)
    e?.flags = []  // ignore modifiers left over from the shortcut
    e?.post(tap: .cghidEventTap)
  }

  private func after(_ seconds: Double, _ work: @escaping () -> Void) {
    DispatchQueue.main.asyncAfter(deadline: .now() + seconds, execute: work)
  }
}

extension NSScreen {
  var uuid: String? {
    guard let id = deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? CGDirectDisplayID,
      let u = CGDisplayCreateUUIDFromDisplayID(id)?.takeRetainedValue()
    else { return nil }
    return CFUUIDCreateString(nil, u) as String?
  }
}
