import AppKit

/// Native Spaces, through public API only. macOS has no public call to list,
/// identify, switch or populate Spaces, so:
///
/// - identity: an invisible 1pt marker window of ours sits on each Space we have
///   seen; `NSWindow.isOnActiveSpace` says which one is showing.
/// - switching: we press the "Switch to Desktop N" shortcut the user enabled in
///   System Settings, reading the key combination from their preferences.
/// - numbers: a marker learns its desktop number when we switch to it by number.
///   The Spaces showing at launch take theirs from macOS's Spaces preferences.
///   Only the menu bar and back-and-forth depend on numbers.
final class Spaces {
  private var markers: [Int: NSWindow] = [:]
  private var release: (() -> Void)?
  private(set) var shown: [NSScreen: Int] = [:]  // desktop number showing on each display
  private(set) var desktops = 0
  private var learned: [Int: Int] = [:]  // marker -> desktop number
  private var lastActive: [NSScreen: Int] = [:]  // marker showing on each display
  private var asked: (n: Int, at: Date)?
  private(set) var ranges: [NSScreen: Range<Int>] = [:]  // the desktop numbers each display holds
  var current: Int?
  var previous: Int?
  // callers waiting to hear that a switch or a carry has finished; the counters retire stale timeouts
  private var awaited: (n: Int, then: (Bool) -> Void)?
  private var carried: ((Bool) -> Void)?
  private var moved = false
  private var waits = 0
  private var carries = 0
  /// "short" and "instant" go by `Swipe`, where that can be done; "slide" by the shortcuts.
  var switching = "slide" { didSet { if switching != oldValue { missed = 0 } } }
  private var missed = 0  // swipes in a row that did not arrive: one can get lost when they come thick and fast
  /// macOS does not take our swipes: the shortcuts are used until Rejig starts again, or another style is chosen.
  private var balked: Bool { missed >= 3 }
  private var swiped: (display: String, to: Int, n: Int, at: Date)?  // the last, which macOS may still be acting on
  private var swiping: Bool { swiped.map { Date().timeIntervalSince($0.at) < 0.5 } ?? false }

  init() {
    let saved = savedNumbers()
    lastActive = Dictionary(active(), uniquingKeysWith: { a, _ in a })
    for (screen, key) in lastActive { learned[key] = saved[screen] }
    infer(lastActive)
    shown = lastActive.compactMapValues { learned[$0] }
    current = NSScreen.screens.first.flatMap { shown[$0] }
  }

  // HACK: private API, read-only. CGSCopyManagedDisplaySpaces is the window
  // server's own list of each display's Spaces and which one is showing; nothing
  // public says that. Looked up by name at run time, so if a macOS update removes
  // it this returns nil and numbers fall back to the preferences file and learning.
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
  private var exact = false  // the last numbers came from the window server, not the preferences file
  private var numberOf: [Int: Int] = [:]  // the window server's Space id -> desktop number
  private var macNumber: [Int: Int] = [:]  // our desktop number -> the N in macOS's "Switch to Desktop N"
  /// The UUID of a display whose desktops are not numbered: the agent screen.
  var hiddenDisplay: String? { didSet { spaceChanged() } }

  // HACK: private API, read-only. CGSCopySpacesForWindows is the only way to ask
  // which Space a window is on when that Space is not showing: Accessibility
  // lists nothing there. Looked up by name at run time; nil if macOS drops it.
  private let spacesOf: (CGWindowID) -> [Int]? = {
    typealias Connection = @convention(c) () -> Int32
    typealias Copy = @convention(c) (Int32, Int32, CFArray) -> Unmanaged<CFArray>?
    let anywhere = UnsafeMutableRawPointer(bitPattern: -2)  // RTLD_DEFAULT
    guard let connection = dlsym(anywhere, "CGSMainConnectionID"), let copy = dlsym(anywhere, "CGSCopySpacesForWindows")
    else { return { _ in nil } }
    return { window in
      // 7: every kind of Space, showing or not
      unsafeBitCast(copy, to: Copy.self)(unsafeBitCast(connection, to: Connection.self)(), 7, [window] as CFArray)?
        .takeRetainedValue() as? [Int]
    }
  }()

  /// Counts the desktops again: some may have been added or removed since a Space last changed.
  func refresh() { _ = savedNumbers() }

  /// Whether macOS has a desktop `n`, counted afresh: one may have just been added in Mission Control.
  func exists(_ n: Int) -> Bool {
    refresh()
    return desktops == 0 || (1...desktops).contains(n)
  }

  /// Whether this Space, by the window server's id, still exists; taken to when it won't say.
  func has(_ space: Int) -> Bool { !exact || numberOf[space] != nil }

  /// The desktop a window is on, showing or not; nil for one on a full-screen Space, or when unknown.
  /// As desktops stood at the last `refresh`.
  func desktop(of window: CGWindowID) -> Int? {
    spacesOf(window)?.lazy.compactMap { self.numberOf[$0] }.first
  }

  /// What macOS last saved of its Spaces, for when the window server won't say.
  private func filedSpaces() -> [[String: Any]] {
    let domain = "com.apple.spaces" as CFString
    CFPreferencesAppSynchronize(domain)
    let conf = CFPreferencesCopyAppValue("SpacesDisplayConfiguration" as CFString, domain) as? [String: Any]
    return (conf?["Management Data"] as? [String: Any])?["Monitors"] as? [[String: Any]] ?? []
  }

  /// Desktop numbers as Mission Control counts them: across displays in its
  /// order, full-screen Spaces not counted.
  // ponytail: the fallback is an undocumented preferences file, read with a public
  // call. macOS saves it lazily (it was still stale 8 s after a switch), so it is
  // trusted for the desktop count and once at launch, never for what is showing now.
  private func savedNumbers() -> [NSScreen: Int] {
    var out: [NSScreen: Int] = [:]
    desktops = 0
    ranges = [:]
    numberOf = [:]
    macNumber = [:]
    var counted = 0
    let live = liveSpaces()
    exact = live != nil
    for monitor in live ?? filedSpaces() {
      guard let spaces = monitor["Spaces"] as? [[String: Any]] else { continue }  // a display not connected
      let ordinary = spaces.filter { $0["type"] as? Int == 0 }  // not the full-screen ones
      let uuids = ordinary.compactMap { $0["uuid"] as? String }
      let display = monitor["Display Identifier"] as? String
      // macOS counts the agent screen's desktop among its "Desktop N"; our numbers leave it out
      defer { counted += uuids.count }
      if display != nil, display == hiddenDisplay { continue }
      for (i, space) in ordinary.enumerated() {
        if let id = space["id64"] as? Int { numberOf[id] = desktops + i + 1 }
        macNumber[desktops + i + 1] = counted + i + 1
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

  /// Numbers that need no learning: a display's only desktop, and the one
  /// desktop of a display whose others are all known.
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

  /// The Space showing on each screen, as a key that stays the same for that
  /// Space: the window server's own id when it tells us, otherwise one of our
  /// markers (negative, so the two never collide), created where a Space is new.
  /// Screens showing a full-screen Space are left out: nothing is managed there.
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
      w.collectionBehavior = [.stationary, .ignoresCycle]  // out of Mission Control and Cmd-`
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

  /// The user's "Switch to Desktop N" shortcut, or nil while it is switched off.
  func shortcut(_ n: Int) -> (key: CGKeyCode, flags: CGEventFlags)? {
    let all = CFPreferencesCopyAppValue("AppleSymbolicHotKeys" as CFString, hotkeys) as? [String: Any]
    guard let entry = all?["\(117 + (macNumber[n] ?? n))"] as? [String: Any], (entry["enabled"] as? NSNumber)?.boolValue == true,
      let p = (entry["value"] as? [String: Any])?["parameters"] as? [Int], p.count == 3
    else { return nil }
    return (CGKeyCode(p[1]), CGEventFlags(rawValue: UInt64(p[2])))
  }

  private let hotkeys = "com.apple.symbolichotkeys" as CFString

  /// Turns on "Switch to Desktop 1" to "9", keeping whatever keys are assigned
  /// (Control-number when none are), exactly as ticking them in System Settings does.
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
    // macOS rereads its shortcuts at login, or when this system tool tells it to
    let p = Process()
    p.executableURL = URL(
      fileURLWithPath: "/System/Library/PrivateFrameworks/SystemAdministration.framework/Resources/activateSettings")
    p.arguments = ["-u"]
    try? p.run()
  }

  /// False when the shortcut is off. `then` hears whether the Space changed, once its slide is over.
  func switchTo(_ n: Int, then: ((Bool) -> Void)? = nil) -> Bool {
    let s = shortcut(n)
    // mid-swipe, what is said to be showing is what is being left
    let showing = shown.values.contains(n) && !swiping
    if showing || !swipe(to: n) {
      guard let s else { return false }
      press(s, n)
    }
    guard let then else { return true }
    if showing {  // no Space changes: only the focus moves to its display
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

  /// Goes to desktop `n` by a swipe of ours. False where that can't be done: a swipe is for the display the pointer is on.
  private func swipe(to n: Int) -> Bool {
    guard switching != "slide", !balked, NSEvent.pressedMouseButtons == 0, let w = way(to: n), w.screen.frame.contains(NSEvent.mouseLocation)
    else { return false }
    let from = swiped.flatMap { swiping && $0.display == w.display ? $0.to : nil } ?? w.now
    guard from != w.to else { return swiping }  // on its way there already
    guard Swipe.go(w.to - from, over: switching == "short" ? 0.08 : 0) else { return false }
    let at = Date()
    swiped = (w.display, w.to, n, at)
    expect(n)
    after(0.6) {
      // nothing newer asked for, and still not there
      guard self.swiped?.at == at, let now = self.way(to: n) else { return }
      guard now.now != now.to else { return self.missed = 0 }
      self.missed += 1
      self.swiped = nil
      if let s = self.shortcut(n) { self.press(s, n) }
    }
    return true
  }

  /// Where the Space showing, and desktop `n`, stand in the row of their display: full-screen Spaces count, since a
  /// swipe stops at each.
  private func way(to n: Int) -> (screen: NSScreen, display: String, now: Int, to: Int)? {
    refresh()
    for monitor in liveSpaces() ?? [] {
      let row = (monitor["Spaces"] as? [[String: Any]] ?? []).map { $0["id64"] as? Int }
      guard let display = monitor["Display Identifier"] as? String,
        let to = row.firstIndex(where: { $0.flatMap { numberOf[$0] } == n }),
        let id = (monitor["Current Space"] as? [String: Any])?["id64"] as? Int, let now = row.firstIndex(of: id),
        let screen = display == "Main" ? NSScreen.screens.first : NSScreen.screens.first(where: { $0.uuid == display })
      else { continue }
      return (screen, display, now, to)
    }
    return nil
  }

  private func finish(_ ok: Bool) {
    let f = awaited
    awaited = nil
    f?.then(ok)
  }

  /// Takes a window along to desktop `n` the way a person would: hold its title
  /// bar, press the desktop shortcut, let go once the Space has changed.
  // ponytail: a window with no bare title bar (a video window that hides it) won't
  // come along; make the grab point a per-app setting if that matters.
  /// `then` hears whether the Space changed under the held window.
  func carry(_ frame: CGRect, to n: Int, then: ((Bool) -> Void)? = nil) -> Bool {
    guard let s = shortcut(n), release == nil else { return false }
    carried = then
    moved = false
    carries += 1  // counted apart from switches: one starting must not call off letting go of the mouse
    let mine = carries
    let home = CGEvent(source: nil)?.location ?? .zero
    // along the top edge, the spot nearest the middle that is bare title bar, not a tab, button or field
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
    // far enough that macOS takes it for a drag rather than a click
    for step in 1...4 {
      after(0.03 * Double(step)) { self.mouse(.leftMouseDragged, CGPoint(x: grab.x, y: grab.y + CGFloat(step) * 10)) }
    }
    after(0.3) { self.press(s, n) }
    after(1.5) { if self.carries == mine { self.letGo() } }  // the Space never changed (already there): let go anyway
    return true
  }

  /// Call on NSWorkspace.activeSpaceDidChangeNotification.
  func spaceChanged() {
    let now = Dictionary(active(), uniquingKeysWith: { a, _ in a })
    let arrived = now.filter { lastActive[$0.key] != $0.value }
    lastActive = now
    let numbers = savedNumbers()  // desktops may have been added or removed
    // when two displays change at once, only the one that holds desktop n arrived at it
    let key = asked.flatMap { a in
      !exact && Date().timeIntervalSince(a.at) < 1.5
        ? arrived.first { ranges[$0.key]?.contains(a.n) ?? true }?.value : nil
    }
    if let key, let a = asked {
      learned = learned.filter { $0.value != a.n }  // a number belongs to one Space
      learned[key] = a.n
    }
    if exact { for (screen, key) in now { learned[key] = numbers[screen] } } else { infer(now) }
    // a swipe over several is told of at each: those between are not where anyone went
    if key == nil, let n = arrived.values.compactMap({ learned[$0] }).first, !swiping || swiped?.n == n {
      arrive(n)  // switched by swipe or Mission Control
    }
    asked = nil
    shown = exact ? numbers : now.compactMapValues { learned[$0] }
    if release != nil {
      moved = true
      after(0.3) { self.letGo() }  // let the slide animation finish
    }
    if let n = awaited?.n, shown.values.contains(n) { after(swiping ? 0.1 : 0.4) { self.finish(true) } }  // not some other change
  }

  func describe() -> String {
    let shortcuts = (1...9).map { "\($0):\(shortcut($0) == nil ? "off" : "on")" }.joined(separator: " ")
    return """
      separate Spaces per display: \(NSScreen.screensHaveSeparateSpaces)
      "Switch to Desktop N" shortcuts: \(shortcuts)
      switching: \(switching)\(balked ? ", but macOS did not take it, so the shortcuts are used" : "")
      workspace: \(current.map(String.init) ?? "unknown"), previous: \(previous.map(String.init) ?? "unknown")
      desktop numbers from: \(exact ? "window server (private, read-only)" : "preferences and learning")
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
    after(0.1) { c?(went) }  // once the mouse-up has landed
  }

  private func mouse(_ type: CGEventType, _ at: CGPoint) {
    let e = CGEvent(mouseEventSource: nil, mouseType: type, mouseCursorPosition: at, mouseButton: .left)
    e?.flags = []  // never a Control-click, whatever modifiers the last shortcut left behind
    e?.post(tap: .cghidEventTap)
  }

  private func after(_ seconds: Double, _ work: @escaping () -> Void) {
    DispatchQueue.main.asyncAfter(deadline: .now() + seconds, execute: work)
  }
}

extension NSScreen {
  /// The display's UUID, as the Spaces preferences name it.
  var uuid: String? {
    guard let id = deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? CGDirectDisplayID,
      let u = CGDisplayCreateUUIDFromDisplayID(id)?.takeRetainedValue()
    else { return nil }
    return CFUUIDCreateString(nil, u) as String?
  }
}
