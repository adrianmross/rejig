import AppKit
import Carbon.HIToolbox
import TileCore

let manager = Manager()

private func axCallback(_: AXObserver, _ el: AXUIElement, _ name: CFString, _: UnsafeMutableRawPointer?) {
  manager.axEvent(el, name as String)
}

/// Everything here runs on the main thread, and only in response to an event:
/// a hotkey, an Accessibility notification, or a workspace notification.
final class Manager {
  let spaces = Spaces()
  let agentScreen = AgentScreen()
  var agentTiling = false  // `agent-screen tile`: lay out the agent screen too, for demos and films
  var parked: [Int: CGRect] = [:]  // windows on the agent screen, and the frame each left behind
  var mode = "main"
  var paused = false {
    didSet {
      everything = true
      bind()
      schedule()
    }
  }
  var onChange: () -> Void = {}
  var openSettings: (String) -> Void = { _ in }  // a Settings tab, by name: set by the app delegate
  var openSearch: (String) -> Void = { _ in }  // the search panel, with this already typed: likewise
  var onShortcutMissing: () -> Void = {}
  var onRun: (String) -> Void = { _ in }  // every command, for the welcome's checklist
  var intercept: (String) -> Bool = { _ in false }  // the welcome's basics keep commands off the user's windows
  var onSplit: (() -> Void)?  // what fills the new half, in place of the launcher
  /// The welcome's practice windows are ours; while they are up, our own app is managed like any other.
  var practising = false {
    didSet {
      if !practising { ids.keys.filter { $0.pid == getpid() }.forEach(forget) }
      cache[getpid()] = nil
      everything = true
      schedule()
    }
  }
  var problems: [String] = []

  var config = Config()
  let hotkeys = Hotkeys()
  var started = false
  var ids: [Win: Int] = [:]
  var wins: [Int: Win] = [:]
  var names: [Int: String] = [:]
  private var lastID = 0
  var recent: [Int] = []  // windows by when they last had focus, latest first
  var floats: [String: Bool] = [:]  // app names -> whether a float rule names it: the rules are regexes, slow to ask
  var titled: [Int: Bool] = [:]  // whether a title rule names the window, by the first title it had
  /// Closed, but still in the layout until the look round that follows: it may have been a tab, whose tile goes to
  /// the next one.
  var closed: [Int: Standing] = [:]
  var lastShowing = Set<Int>()  // the workspaces last seen showing: only one arrived at opens its apps
  var askedOn: [pid_t: Set<Int>] = [:]  // the Spaces that were showing when each app was last asked for its windows
  let motion = Motion()
  private var following = false  // a floating window's mark is about to be drawn where it has moved to
  private var swept: CGRect?  // the ground the focused window covers on its way
  private var marked: (marks: [Borders.Mark], covers: [CGRect]) = ([], [])  // as last worked out, to move along with the windows
  var userFloat = Set<Int>()
  var userTile = Set<Int>()
  // `hold`: never tiled, resized or focused by us (a window an agent is filming), with who holds it
  var ignored: [Int: String] = [:] {
    // a hold that is over no longer waits on its Rex session
    didSet {
      for id in waiting.keys where ignored[id] == nil { waiting.removeValue(forKey: id)?.terminate() }
      for id in holds.keys where ignored[id] == nil { holds[id] = nil }
    }
  }
  var holds: [Int: Int] = [:]  // which hold each is, counted up: one that was replaced can't end its successor
  var holdTurn = 0
  var waiting: [Int: Process] = [:]  // `rex wait`, one per window held for a Rex session
  var held: [String] { ignored.values.sorted() }
  /// Things scripts can listen for (`rejig subscribe`): a name and a JSON-able payload.
  /// The payload is worked out only if someone listens: a title is a round trip to an app.
  var onEvent: (String, @autoclosure () -> [String: Any]) -> Void = { _, _ in }
  var notices = Notices()  // what needs its user
  var rexTitles: (at: Date, of: [Int: String]) = (.distantPast, [:])  // Rex's windows' titles, as last asked for
  var numbers: [Int: CGWindowID] = [:]  // CGWindowIDs already worked out, for events
  var opened: [Int] = []  // new this reconcile, announced at its end
  var announced: Int?  // the window the last focus-changed event named
  var desktop: [Int: Int] = [:]  // the desktop each window was last seen on, or was sent to
  var before: [Int: CGRect] = [:]  // a window's frame before it was first snapped, for "snap restore"
  // `split` was just pressed: the next window to appear or be chosen lands beside this one
  var armed: (beside: Int, tree: Tree, axis: Orientation, at: Date)?
  var splitting: Bool { armed.map { Date().timeIntervalSince($0.at) < 30 } ?? false }
  var closedTiled: [pid_t: [Date]] = [:]  // when each app's tiled windows closed: at quit, the recent ones count
  var retile: [String: Int] = [:]  // by bundle: windows that were tiled when the app quit, owed a tile on its return
  /// Windows that were floating when Rejig last ran, window number to owner: they float again when met,
  /// so a restart (an upgrade, say) leaves them where they are. The owner tells a number reused after a reboot.
  var floatOnSight: [Int: Int] = {
    let saved = UserDefaults.standard.dictionary(forKey: "floating") as? [String: Int] ?? [:]
    var out: [Int: Int] = [:]
    for w in ServerWindow.list() where saved["\(w.number)"] == Int(w.pid) { out[Int(w.number)] = Int(w.pid) }
    return out
  }()
  var savedFloating: [String: Int] = [:]
  lazy var remembered = Memory.load()  // from before this launch: what has not been handed back yet
  var returning: [(tree: Tree, shape: Shape, windows: [Int], met: Int, until: Date)] = []  // Spaces getting their layout back
  var written = Memory()
  var remembering = false
  var recording = false  // Settings is waiting for a new key
  var markAt: [Int: CGRect] = [:]  // where a window really is while that is not its tile: late, or as small as it goes
  var numberTries = 0
  let began = Date()
  static let hole = -1  // stands in the layout for the window a split is waiting on: its half, kept empty
  var picking = false  // a menu of ours is up to fill the split: what gets focus meanwhile is not the pick

  /// Escape, or nothing arriving in time: the empty half goes back to the window that gave it up.
  func cancelSplit() {
    guard armed != nil else { return }
    armed = nil
    trees.values.forEach { $0.remove(Manager.hole) }
    relayout()
  }
  // what each app last said about its windows; only apps that raised an event are asked again
  typealias Seen = (id: Int, frame: CGRect, fullscreen: Bool, resizable: Bool, standard: Bool)
  var cache: [pid_t: [Seen]] = [:]
  var dirty = Set<pid_t>()
  var everything = true  // ask every app: Space, display or configuration changed
  var born = Set<Win>()  // just created, not yet numbered
  var launched = Set<pid_t>()  // apps started after us: all their windows are new
  var stubborn = Set<Int>()  // refused their tile (fixed or minimum size): floated
  var wrote: [Int: CGRect] = [:]  // frames asked for, awaiting a check
  var doubted = Set<Int>()  // the wrong size at the first check: looked at once more before being called stubborn
  var cameFrom: [Int: CGRect] = [:]  // where a window stood when it was last sent off, until its size is judged
  var resent: [Int: (to: CGRect, times: Int)] = [:]  // how often in a row a window was sent to the same tile
  var nudged = Set<Int>()  // sent their frame a second time after landing in the wrong place
  var roomy: [Int: Int] = [:]  // the layout made room for these, when the workspace held this many windows
  var settled: [Int: (asked: CGRect, got: CGRect)] = [:]  // fixed-size windows kept in the layout
  var seen: [Int: CGRect] = [:]  // every window on the visible Spaces, tiled or not
  var adopt = false  // a manual drag just ended: take its result into the layout
  let borders = Borders()
  var lit: CGRect?  // the focused window's mark, as last drawn
  var pressed = false  // the button is down where the marked window keeps its close and minimize
  var leavingID: Int?  // which window that was
  var litID: Int?  // the window wearing the mark
  var leaving = Date.distantPast  // when a window was last seen starting to close or minimize
  var trees: [Int: Tree] = [:]  // by Space marker
  var active: [(screen: NSScreen, tree: Tree)] = []
  var rects: [Int: CGRect] = [:]
  var observers: [pid_t: AXObserver] = [:]
  var pending = false
  var dragged = false
  var snappedTo: [Int: CGRect] = [:]  // where a snap last put a window, to know it is still there
  let windowManager = UserDefaults(suiteName: "com.apple.WindowManager")  // Stage Manager's switches
  private var caught: (w: Win, at: CGRect)?  // taken hold of while it glided, and put where it was going
  var draggedID: Int?  // the window being moved by its title bar
  var drop: String?  // the place it would snap to if let go now
  let footprint = Footprint()
  var putOff = false  // a reconcile was put off until the mouse button comes up
  var followDrop = false  // the next reconcile follows a drop: focus goes with a window that changed display
  var lastLayout = Date.distantPast
  private var front: Win??  // the focused window, once asked for; forgotten when the event is dealt with
  var lastScreen: NSScreen?  // the display with keyboard focus
  // the app last in front, ours and others that live in the menu bar aside
  var lastApp = NSWorkspace.shared.frontmostApplication.flatMap { $0.activationPolicy == .regular ? $0.processIdentifier : nil }
  var stats = (count: 0, lastMs: 0.0, maxMs: 0.0)
  var appMs: [String: Double] = [:]  // time spent asking each app, last reconcile
  // too slow to answer on the main thread: asked in the background instead, and not laid out meanwhile
  var silent = Set<pid_t>()
  var onScreen: [pid_t: Set<CGWindowID>] = [:]  // each app's windows in the window server's list, last reconcile
  var probing = Set<pid_t>()  // being asked in the background right now
  // While the screen is locked Accessibility says a window exists but not where it is, so
  // nothing can be laid out, found by number or moved: we wait, and say so when asked.
  var locked = (CGSessionCopyCurrentDictionary() as? [String: Any])?["CGSSessionScreenIsLocked"] as? Bool == true

  func start() {
    guard !started else { return }
    started = true
    lastShowing = Set(spaces.shown.values)
    motion.onStep = { [unowned self] in self.stepped() }
    AXUIElementSetMessagingTimeout(AXUIElementCreateSystemWide(), 0.25)  // a hung app can't stall us
    let ws = NSWorkspace.shared.notificationCenter
    for name in [
      NSWorkspace.didLaunchApplicationNotification, NSWorkspace.didTerminateApplicationNotification,
      NSWorkspace.didActivateApplicationNotification, NSWorkspace.didHideApplicationNotification,
      NSWorkspace.didUnhideApplicationNotification, NSWorkspace.activeSpaceDidChangeNotification,
      NSWorkspace.didWakeNotification,
    ] {
      ws.addObserver(forName: name, object: nil, queue: .main) { [unowned self] in self.workspaceEvent($0) }
    }
    NotificationCenter.default.addObserver(
      forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main
    ) { [unowned self] _ in
      self.spaces.hiddenDisplay = self.agentScreen.uuid  // and the desktop numbers are worked out again
      self.everything = true
      self.schedule()
      self.onChange()
    }
    for (name, state) in [("com.apple.screenIsLocked", true), ("com.apple.screenIsUnlocked", false)] {
      DistributedNotificationCenter.default().addObserver(forName: Notification.Name(name), object: nil, queue: .main) {
        [unowned self] _ in
        self.locked = state
        self.silent = []
        self.everything = true
        self.schedule()
        self.onEvent(state ? "screen-locked" : "screen-unlocked", [:])
      }
    }
    // another keyboard types other things with Option: the default keys keep clear of those
    DistributedNotificationCenter.default().addObserver(
      forName: Notification.Name(kTISNotifySelectedKeyboardInputSourceChanged as String), object: nil, queue: .main
    ) { [unowned self] _ in
      Hotkeys.forgetKeyboard()
      if !self.recording { self.reload(changedOnly: true) }
    }
    // a window dragged to a screen edge or corner: show where it would land
    NSEvent.addGlobalMonitorForEvents(matching: .leftMouseDragged) { [unowned self] _ in
      guard self.config.edgeSnap, !self.paused, self.draggedID != nil else { return }
      let p = NSEvent.mouseLocation
      guard let screen = NSScreen.screens.first(where: { $0.frame.insetBy(dx: -1, dy: -1).contains(p) }) else { return }
      let f = screen.frame
      // an edge with another display beyond it is a way through, not a wall
      func wall(_ dx: CGFloat, _ dy: CGFloat) -> Bool {
        !NSScreen.screens.contains { $0.frame.contains(CGPoint(x: p.x + dx, y: p.y + dy)) }
      }
      let left = p.x <= f.minX + 3 && wall(-8, 0), right = p.x >= f.maxX - 4 && wall(8, 0)
      let top = p.y >= f.maxY - 4 && wall(0, 8), bottom = p.y <= f.minY + 3 && wall(0, -8)
      let high = p.y > f.maxY - 120, low = p.y < f.minY + 120, west = p.x < f.minX + 120, east = p.x > f.maxX - 120
      var place: String?
      if (left && high) || (top && west) { place = "top-left" }
      else if (right && high) || (top && east) { place = "top-right" }
      else if (left && low) || (bottom && west) { place = "bottom-left" }
      else if (right && low) || (bottom && east) { place = "bottom-right" }
      else if left { place = "left-half" }
      else if right { place = "right-half" }
      else if top { place = "maximize" }
      guard place != self.drop else { return }
      self.drop = place
      if place != nil, self.config.haptics { NSHapticFeedbackManager.defaultPerformer.perform(.alignment, performanceTime: .now) }
      self.footprint.show(place.flatMap { TileCore.place($0, in: self.usable(screen), inner: self.gaps(screen).inner, size: .zero) })
    }
    NSEvent.addGlobalMonitorForEvents(matching: .leftMouseUp) { [unowned self] _ in
      let snapping = self.drop != nil && self.draggedID != nil
      if let place = self.drop, let id = self.draggedID {
        self.footprint.show(nil)
        // run() wants the window server's number, not ours; a dragged window nearly always has focus anyway
        let number = self.numbers[id] ?? self.windowNumbers().first { $0.value == id }?.key
        self.run("snap \(place)" + (number.map { " --window-id \($0)" } ?? ""))
      }
      self.drop = nil
      self.draggedID = nil
      self.caught = nil
      if self.dragged {
        self.dragged = false
        self.adopt = true
        // a floating window stays where it was let go: marked there now, not after the look round. A tiled
        // one is about to go to its tile, and is marked on the way
        if !snapping, let id = self.focusedID(), self.rects[id] == nil { self.drawBorders() }
        self.schedule()
      }
      if self.putOff {
        self.putOff = false
        // not at once: a window dropped on another desktop is still on its way there
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) {
          self.everything = true
          self.followDrop = true
          self.schedule()
        }
      }
      // a click where the marked window keeps its close and minimize buttons: take the mark off now,
      // ahead of the animation. If the window stays after all, the mark is back within a second.
      // ponytail: by position, not by asking which button it was; a click there on anything else blinks the mark
      let at = NSScreen.pointer
      if let lit = self.lit, CGRect(x: lit.minX, y: lit.minY, width: 64, height: 34).contains(at) {
        self.unmark()
      } else if self.rects.values.contains(where: { CGRect(x: $0.minX, y: $0.minY, width: 64, height: 34).contains(at) }) {
        self.lookSoon()  // the same buttons on a tiled window that is not the marked one
      } else if self.pressed {
        self.drawBorders()  // let go somewhere else: the mark is back
      }
      self.pressed = false
    }
    // and already on the way down, so the mark is gone before the window starts to move
    NSEvent.addGlobalMonitorForEvents(matching: .leftMouseDown) { [unowned self] _ in
      let at = NSScreen.pointer
      // taken hold of on its way: there at once, or it would pull against the hand
      if self.motion.moving,
        let n = ServerWindow.list(.optionOnScreenOnly).first(where: { $0.layer == 0 && $0.pid != getpid() && $0.frame.contains(at) })?.number,
        let w = self.numbers.first(where: { $0.value == n }).flatMap({ self.wins[$0.key] }), let to = self.motion.target(w)
      {
        self.motion.place(w, to)
        self.caught = (w, w.frame ?? to)  // where it stopped, which a smallest size can keep short
        // not held against an older tile, which would read as a size refused; the look round below checks this one
        if let id = self.ids[w] { self.wrote[id] = nil }
        self.schedule()
      }
      // the same for its edges, where a resize starts
      guard let lit = self.lit, lit.insetBy(dx: -8, dy: -8).contains(at),
        CGRect(x: lit.minX, y: lit.minY, width: 64, height: 34).contains(at) || !lit.insetBy(dx: 8, dy: 8).contains(at)
      else { return }
      self.pressed = true
      self.borders.dim()
    }
    // Command-M: the same, for a window minimized from the keyboard
    NSEvent.addGlobalMonitorForEvents(matching: .keyDown) { [unowned self] e in
      if e.keyCode == 46, e.modifierFlags.intersection(.deviceIndependentFlagsMask) == .command { self.unmark() }
      if e.keyCode == 53 { self.cancelSplit() }  // Escape, in the launcher or anywhere else
      // Command-W: some apps (Safari) are slow to say a window closed, or never do. The window server's
      // list shows it gone once the fade is over, so look then rather than wait for the app
      if e.keyCode == 13, e.modifierFlags.intersection(.deviceIndependentFlagsMask) == .command {
        self.lookSoon()
      }
    }
    // never run two window managers against the same windows
    if !NSRunningApplication.runningApplications(withBundleIdentifier: "bobko.aerospace").isEmpty { paused = true }
    reload()
    for command in config.startup {
      let p = Process()
      p.executableURL = URL(fileURLWithPath: ProcessInfo.processInfo.environment["SHELL"] ?? "/bin/zsh")
      p.arguments = ["-lc", command]
      try? p.run()
    }
  }

  /// Reads the config file. `changedOnly` is for Settings, which saves on every click: only what the
  /// change touches is redone, so a menu bar switch doesn't re-register every key and re-ask every app.
  func reload(changedOnly: Bool = false) {
    let old = config
    let (loaded, error) = Config.load()
    config = loaded
    spaces.switching = config.switching
    floats = [:]
    if old.floatTitles != config.floatTitles { titled = [:] }
    problems = error
    // said once, where it was asked for: Settings shows its own, and with no menu bar item nobody sees the menu's
    if !changedOnly, let first = error.first { Toast.show(error.count > 1 ? "\(first) (and \(error.count - 1) more, in the menu)" : first) }
    // what the layout depends on, as text: a few of these types have no == of their own
    func layout(_ c: Config) -> String {
      "\(c.gaps) \(c.displayGaps.sorted { $0.key < $1.key }.map { "\($0.key) \($0.value.sorted { $0.key < $1.key })" }) \(c.float) \(c.floatTitles) \(c.tile) \(c.fixedSize) \(c.newWindows) \(c.drag) \(c.unmanagedDisplays) \(c.stageStrip)"
    }
    if config.modes[mode] == nil { mode = "main" }  // the mode we were in is gone, and its keys with it
    if !changedOnly || old.modes != config.modes || old.searches != config.searches { bind() }
    if !changedOnly || layout(old) != layout(config) {
      everything = true
      stubborn = []  // fixedSize may have changed: judge every window afresh
      settled = [:]
      schedule()
    } else {
      drawBorders()
      onChange()
    }
  }

  /// One of our own windows opened or closed: nothing tells us, since we don't watch ourselves until asked.
  func look() {
    cache[getpid()] = nil
    everything = true
    schedule()
  }

  // MARK: events

  func axEvent(_ el: AXUIElement, _ name: String) {
    front = nil
    var pid: pid_t = 0
    AXUIElementGetPid(el, &pid)
    silent.remove(pid)
    dirty.insert(pid)
    switch name {
    case kAXUIElementDestroyedNotification, kAXWindowMiniaturizedNotification:
      // closed, or minimized from the keyboard: nothing of it should stay drawn while we catch up
      let id = ids[Win(el: el, pid: pid)]
      if name == kAXUIElementDestroyedNotification { forget(Win(el: el, pid: pid)) }
      if let id { rects[id] = nil }
      unmark(id ?? 0)
    case kAXWindowMovedNotification, kAXWindowResizedNotification:
      follow(Win(el: el, pid: pid))
      if NSEvent.pressedMouseButtons != 0 {
        // the mark comes off a window being dragged: once, and without asking the app anything mid-drag
        // our own move, while the button is down on something else
        if motion.target(Win(el: el, pid: pid)) != nil { return }
        // or the word of it being put in place when it was taken hold of: the hand has not moved it yet
        if let c = caught, c.w == Win(el: el, pid: pid) {
          if c.w.frame?.near(c.at, 2) == true { return }
          caught = nil
        }
        if !dragged { borders.dim() }
        dragged = true
        if name == kAXWindowMovedNotification, draggedID == nil {
          draggedID = ids[Win(el: el, pid: pid)]
          // a snapped window pulled away takes back the size it had, under the pointer where it was held
          if config.restoreOnDrag, let id = draggedID, let to = snappedTo.removeValue(forKey: id),
            let was = before.removeValue(forKey: id), let w = wins[id], let f = w.frame,
            f.sized(to, 20)
          {
            let x = NSEvent.mouseLocation.x
            motion.place(w, CGRect(x: x - was.width * (x - f.minX) / f.width, y: f.minY, width: was.width, height: was.height))
          }
        }
      } else if Date().timeIntervalSince(lastLayout) > 0.5 {  // not the echo of our own write
        schedule()
      } else if let id = ids[Win(el: el, pid: pid)], markAt[id] != nil, let now = wins[id]?.frame {
        // the echo of our write, from a window that was late: its mark goes with it
        markAt[id] = rects[id]?.near(now, 2) == true ? nil : now
        drawBorders()
      }
    case kAXFocusedWindowChangedNotification, kAXMainWindowChangedNotification:
      focusChanged()
      // another tab of a window, which was not showing until now
      if let known = cache[pid], !known.contains(where: { $0.id == ids[Win(el: el, pid: pid)] }) { schedule() }
    case kAXWindowCreatedNotification:
      let w = Win(el: el, pid: pid)
      if born.count > 100 { born = [] }  // ponytail: created things that never became windows (popovers) pile up here
      if let id = ids[w] { floatIfNew(id, pid) } else { born.insert(w) }
      // not at once: the app is busy opening it, and asking now slows the opening. Then once more when it
      // has settled, since apps often size a window just after creating it
      for wait in [0.25, 0.8] {
        DispatchQueue.main.asyncAfter(deadline: .now() + wait) {
          self.dirty.insert(pid)
          self.schedule()
        }
      }
    default:
      schedule()
    }
  }

  func workspaceEvent(_ note: Notification) {
    front = nil
    let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
    // switching apps changes no windows; everything else here can
    if note.name == NSWorkspace.didActivateApplicationNotification, let pid = app?.processIdentifier {
      dirty.insert(pid)
      if app?.activationPolicy == .regular { lastApp = pid }
    } else {
      everything = true
    }
    switch note.name {
    case NSWorkspace.didTerminateApplicationNotification:
      guard let pid = app?.processIdentifier else { return }
      if let o = observers.removeValue(forKey: pid) {
        CFRunLoopRemoveSource(CFRunLoopGetMain(), AXObserverGetRunLoopSource(o), .defaultMode)
      }
      silent.remove(pid)
      cache[pid] = nil
      askedOn[pid] = nil
      launched.remove(pid)
      born = born.filter { $0.pid != pid }
      ids.keys.filter { $0.pid == pid }.forEach(forget)
      motion.forget(pid)
      // an app that quit with windows in the layout (to update itself, say) gets as many back in when it returns
      let tiled = closedTiled.removeValue(forKey: pid)?.filter { Date().timeIntervalSince($0) < 5 }.count ?? 0
      if let bundle = app?.bundleIdentifier { retile[bundle] = tiled > 0 ? tiled : nil }
    case NSWorkspace.didActivateApplicationNotification:
      focusChanged()
      if let pid = app?.processIdentifier, silent.remove(pid) == nil { return }
    case NSWorkspace.activeSpaceDidChangeNotification:
      spaces.spaceChanged()
      openWhatBelongs()
      // what was marked belongs to the desktop just left: gone now, redrawn for this one in a moment
      rects = [:]
      seen = [:]
      drawBorders()
      onChange()
      onEvent(
        "workspace-changed",
        ["visible": spaces.shown.map { ["display": $0.key.localizedName, "number": $0.value] as [String: Any] }])
    case NSWorkspace.didLaunchApplicationNotification:
      if let pid = app?.processIdentifier { launched.insert(pid) }
      DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) {
        self.everything = true
        self.schedule()
      }
    default: break
    }
    schedule()
  }

  /// Coalesces a burst of events into one reconcile.
  func schedule() {
    guard started, !pending else { return }
    pending = true
    DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) {
      self.pending = false
      self.reconcile()
    }
  }

  func observe(_ app: NSRunningApplication) {
    let pid = app.processIdentifier
    guard observers[pid] == nil else { return }
    var created: AXObserver?
    guard AXObserverCreate(pid, axCallback, &created) == .success, let observer = created else { return }
    let el = AXUIElementCreateApplication(pid)
    for name in [
      kAXWindowCreatedNotification, kAXFocusedWindowChangedNotification, kAXWindowMovedNotification,
      kAXWindowResizedNotification, kAXWindowMiniaturizedNotification, kAXWindowDeminiaturizedNotification,
      kAXMainWindowChangedNotification,  // all TextEdit says of another of its tabs, or windows, being chosen
    ] {
      AXObserverAddNotification(observer, el, name as CFString, nil)
    }
    CFRunLoopAddSource(CFRunLoopGetMain(), AXObserverGetRunLoopSource(observer), .defaultMode)
    observers[pid] = observer
    // windows met while the app was too slow to observe
    for w in ids.keys where w.pid == pid { AXObserverAddNotification(observer, w.el, kAXUIElementDestroyedNotification as CFString, nil) }
  }

  func identify(_ w: Win, _ app: NSRunningApplication) -> Int {
    if let id = ids[w] { return id }
    lastID += 1
    let id = lastID
    ids[w] = id
    wins[id] = w
    names[id] = app.localizedName ?? "?"
    numbers[id] = w.number
    opened.append(id)
    // new if its app started after we did, whichever of the window and the launch notice reaches us first
    let young = app.launchDate.map { $0 > began } ?? false
    if born.remove(w) != nil || launched.contains(w.pid) || young || w.pid == getpid() { floatIfNew(id, w.pid) }
    if let o = observers[w.pid] { AXObserverAddNotification(o, w.el, kAXUIElementDestroyedNotification as CFString, nil) }
    return id
  }

  /// With `newWindows: float`, a new window stays as macOS opened it until asked into the layout.
  func floatIfNew(_ id: Int, _ pid: pid_t) {
    let bundle = NSRunningApplication(processIdentifier: pid)?.bundleIdentifier ?? ""
    if splitting {
      userTile.insert(id)
    } else if pid != getpid(), let n = retile[bundle] {
      // ponytail: counted, not matched: a dialog shown first on relaunch uses one up. Match by title if it matters
      retile[bundle] = n > 1 ? n - 1 : nil
    } else if pid == getpid() || config.newWindows == "float" && !config.tile.contains(bundle) && !userTile.contains(id) {
      // a practice window always floats: it sits on top of the user's layout, not in it
      userFloat.insert(id)
    }
  }

  func forget(_ w: Win) {
    motion.stop(w)
    guard let id = ids[w] else { return }
    closed[id] = standing(id)
    ids[w] = nil
    onEvent("window-closed", ["id": numbers[id].map { Int($0) as Any } ?? NSNull(), "pid": Int(w.pid), "app": names[id] ?? ""])
    // a Rex session outlives its window; anything else that wanted someone there is gone. While its number is
    // known: telling of it would look for the number again
    settle { $0.window == id && $0.session == nil }
    numbers[id] = nil
    if ignored.removeValue(forKey: id) != nil { onChange() }
    parked[id] = nil
    wins[id] = nil
    names[id] = nil
    recent.removeAll { $0 == id }
    userFloat.remove(id)
    userTile.remove(id)
    desktop[id] = nil
    before[id] = nil
    snappedTo[id] = nil
    stubborn.remove(id)
    settled[id] = nil
    doubted.remove(id)
    cameFrom[id] = nil
    resent[id] = nil
    nudged.remove(id)
    roomy[id] = nil
    titled[id] = nil
    if trees.values.contains(where: { $0.contains(id) }) {
      closedTiled[w.pid] = (closedTiled[w.pid] ?? []).filter { Date().timeIntervalSince($0) < 5 } + [Date()]
    }
  }

  // MARK: reconcile

  func shouldTile(_ w: Seen, _ app: NSRunningApplication) -> Bool {
    let id = w.id
    if w.fullscreen { return false }
    if userFloat.contains(id) { return false }
    if userTile.contains(id) { return true }
    // a menu-bar-only app's window can be focused, snapped and put in the layout by hand, never tiled unasked
    if app.activationPolicy != .regular, app.processIdentifier != getpid() { return false }
    if stubborn.contains(id) || titled[id] == true { return false }
    guard w.resizable else { return false }
    if config.tile.contains(app.bundleIdentifier ?? "") { return true }
    if named(app) { return false }
    // dialogs, sheets, panels and popovers stay where their app put them
    return w.standard
  }

  /// The Finder's desktop, which it lists as a window: it covers a display, menu bar and all, without
  /// being a window someone opened or one made full screen.
  static func isDesktop(_ w: Seen, _ displays: [CGRect]) -> Bool {
    !w.standard && !w.fullscreen && displays.contains { w.frame.near($0, 2) }
  }

  /// Whether a float rule names this app: as it is called here, or as its file is, which is the same in every
  /// language ("Nachrichten" is Messages.app).
  private func named(_ app: NSRunningApplication) -> Bool {
    let name = app.localizedName ?? "", file = app.bundleURL?.deletingPathExtension().lastPathComponent ?? ""
    if let known = floats["\(name)/\(file)"] { return known }
    let matches = config.float.contains { rule in
      [name, file].contains { $0.range(of: rule, options: [.regularExpression, .caseInsensitive]) != nil }
    }
    floats["\(name)/\(file)"] = matches
    return matches
  }

  /// Displays left entirely alone: the agent screen, and any the config names.
  func unmanaged(_ screen: NSScreen) -> Bool {
    screen.localizedName == AgentScreen.name ? !agentTiling : config.unmanagedDisplays.contains(screen.localizedName)
  }

  /// Ends a hold: the window is ours to manage again, back where it was if it had been put on the agent screen.
  func free(_ id: Int) {
    ignored[id] = nil
    if let was = parked.removeValue(forKey: id) { if let w = wins[id] { motion.place(w, was) } }
  }

  typealias Raw = (el: AXUIElement, frame: CGRect, fullscreen: Bool, resizable: Bool, standard: Bool)

  /// An app's windows, straight from Accessibility. `patience` is how many seconds
  /// it gets to answer when the usual quarter second was not enough.
  static func ask(_ pid: pid_t, patience: Float? = nil) -> (error: AXError, windows: [Raw], ms: Double) {
    let asked = Date()
    let app = AXUIElementCreateApplication(pid)
    if let patience { AXUIElementSetMessagingTimeout(app, patience) }
    var list: CFTypeRef?
    var error = AXUIElementCopyAttributeValue(app, kAXWindowsAttribute as CFString, &list)
    let windows: [Raw] = (list as? [AXUIElement] ?? []).compactMap { el in
      if let patience { AXUIElementSetMessagingTimeout(el, patience) }
      defer { if patience != nil { AXUIElementSetMessagingTimeout(el, 0) } }  // back to the usual for later use
      let v = Win(el: el, pid: pid).read(Win.frameNames + [kAXMinimizedAttribute, "AXFullScreen", kAXSubroleAttribute])
      if v.count == 5, v[2] as? Bool == true { return nil }
      guard let f = Win.frame(v.prefix(2)) else {
        error = .cannotComplete  // listed its window but not where it is: as good as no answer
        return nil
      }
      var resizable: DarwinBoolean = false
      AXUIElementIsAttributeSettable(el, kAXSizeAttribute as CFString, &resizable)
      return (el, f, v[3] as? Bool == true, resizable.boolValue, v[4] as? String == kAXStandardWindowSubrole)
    }
    return (error, windows, Date().timeIntervalSince(asked) * 1000)
  }

  /// Settings is open: a window of ours the focus keys should reach like any other.
  var ownWindows: Bool { NSApp.windows.contains { $0.isVisible && $0.styleMask.contains(.resizable) } }

  func adopt(_ windows: [Raw], _ app: NSRunningApplication) -> [Seen] {
    let pid = app.processIdentifier
    // of our own windows only Settings and the practice ones count: not the welcome, the borders or the markers
    return windows.filter { pid != getpid() || $0.resizable && $0.standard }.map { raw -> Seen in
      let w = Win(el: raw.el, pid: pid), id = identify(w, app)
      // a title rule goes by the first title a window has: a browser's changes with every page
      if !config.floatTitles.isEmpty, titled[id] == nil, let title: String = w.get(kAXTitleAttribute), !title.isEmpty {
        titled[id] = config.floatTitles.contains { title.range(of: $0, options: [.regularExpression, .caseInsensitive]) != nil }
      }
      return (id, raw.frame, raw.fullscreen, raw.resizable, raw.standard)
    }
  }

  /// Asks a slow app off the main thread, with patience. Its windows become
  /// known, to list and to hold; it rejoins the layout once it answers promptly.
  func probe(_ app: NSRunningApplication) {
    let pid = app.processIdentifier
    guard probing.insert(pid).inserted else { return }
    DispatchQueue.global(qos: .userInitiated).async {
      let answer = Manager.ask(pid, patience: 3)
      DispatchQueue.main.async {
        self.probing.remove(pid)
        guard !app.isTerminated else { return }
        // still not itself (hung, or busy): asked again, or it would stay out of the layout until it next spoke
        if answer.error == .cannotComplete || answer.ms >= 250 {
          DispatchQueue.main.asyncAfter(deadline: .now() + 2) { if self.silent.contains(pid) { self.probe(app) } }
        }
        guard answer.error != .cannotComplete else { return }
        self.learn(answer.windows, app)
        if answer.ms < 250 {
          self.silent.remove(pid)
          self.observe(app)
        }
        self.schedule()
      }
    }
  }

  /// Brings the trees in line with the windows that exist right now, then lays out.
  /// The Accessibility API only lists windows on the visible Spaces, so trees for
  /// other Spaces are kept as they were until their Space is shown again.
  func reconcile() {
    guard started, !paused, !locked, AXIsProcessTrusted() else { return }
    // while a mouse button is held nothing is laid out: a window may be mid-drag, on the desktop or in
    // Mission Control, and writing its frame then pulls it out of the user's hand. The button coming up reconciles.
    if NSEvent.pressedMouseButtons != 0 {
      putOff = true
      return
    }
    let t0 = Date(), showing = Set(spaces.active().map(\.1))
    let (full, ask) = (everything, dirty)
    everything = false
    dirty = []
    active = spaces.active().filter { !unmanaged($0.0) }.map { screen, key in
      let orientation: Orientation = screen.frame.width >= screen.frame.height ? .h : .v
      let known = trees[key], tree = known ?? Tree(orientation: orientation)
      tree.defaultOrientation = orientation
      trees[key] = tree
      if known == nil { recall(tree, key) }
      return (screen, tree)
    }

    var home: [Int: Tree] = [:]
    appMs = [:]
    seen = [:]
    // a menu-bar-only app is asked only while the window server shows a window of its own: most never have one
    var windowed: [pid_t: Set<CGWindowID>] = [:]
    for w in ServerWindow.list(.optionOnScreenOnly) where w.ordinary { windowed[w.pid, default: []].insert(w.number) }
    // a window that closed or opened without the app saying so (a notification lost, or never signed up
    // for) still shows in the window server's list: an app whose windows there changed is asked again
    let changed = Set(windowed.keys).union(onScreen.keys).filter { windowed[$0] != onScreen[$0] }
    onScreen = windowed
    let apps = NSWorkspace.shared.runningApplications.filter {
      ($0.processIdentifier == getpid()
        ? practising || ownWindows
        : $0.activationPolicy == .regular
          || $0.activationPolicy == .accessory && windowed[$0.processIdentifier] != nil) && !$0.isHidden
        && !$0.isTerminated && !silent.contains($0.processIdentifier)
    }
    // the apps that need asking are asked all at once: the wait is the slowest of them, not their sum
    let stale = apps.filter {
      full || ask.contains($0.processIdentifier) || changed.contains($0.processIdentifier) || cache[$0.processIdentifier] == nil
    }
    let pids = stale.map(\.processIdentifier)
    var answers = [(error: AXError, windows: [Raw], ms: Double)](repeating: (.success, [], 0), count: pids.count)
    answers.withUnsafeMutableBufferPointer { out in
      DispatchQueue.concurrentPerform(iterations: pids.count) { i in
        // our own app answers on the main thread, which is waiting here: asked below instead
        if pids[i] != getpid() { out[i] = Manager.ask(pids[i]) }
      }
    }
    if let i = pids.firstIndex(of: getpid()) { answers[i] = Manager.ask(getpid()) }
    for (app, answer) in zip(stale, answers) {
      let pid = app.processIdentifier
      appMs[app.localizedName ?? "?"] = answer.ms
      // an app that can't answer in time (napping, still starting, or the Mac is busy) would cost the
      // full timeout on every pass, and again per notification if observed: what we knew of it is
      // kept, and it is asked again in the background
      if answer.error == .cannotComplete {
        silent.insert(pid)
        probe(app)
        continue
      }
      observe(app)
      learn(answer.windows, app, showing: showing)
    }
    // the rest closed for good
    for id in closed.keys { trees.values.forEach { $0.remove(id) } }
    closed = [:]
    if full {
      for app in NSWorkspace.shared.runningApplications where silent.contains(app.processIdentifier) { probe(app) }
    }
    if !floatOnSight.isEmpty, !opened.isEmpty {
      for (n, id) in windowNumbers() where floatOnSight.removeValue(forKey: Int(n)) != nil { userFloat.insert(id) }
    }
    if !remembered.forced.isEmpty, !opened.isEmpty {
      for (n, id) in windowNumbers() where remembered.forced.remove(Int(n)) != nil {
        if remembered.owners[Int(n)] == wins[id]?.pid, !userFloat.contains(id) { userTile.insert(id) }
      }
    }
    let displays = NSScreen.screens.map { (screen: $0, frame: $0.axFrame) }
    for app in apps {
      let pid = app.processIdentifier
      for w in cache[pid] ?? [] {
        // a window on its way counts as there already, or a look round half way would take it for moved
        let id = w.id, f = wins[id].flatMap(motion.target) ?? w.frame
        let on = displays.first { $0.frame.contains(f.centre) }?.screen
        if let n = on.flatMap({ spaces.shown[$0] }) { desktop[id] = n }
        if ignored[id] != nil { continue }
        // for focus; not tooltips and the like, nor the Finder's desktop, which covers a display, menu bar and all
        if f.width > 100, f.height > 100, w.fullscreen || on.map({ f.height < $0.frame.height }) ?? true { seen[id] = f }
        guard shouldTile(w, app) else { continue }
        if let screen = on {
          home[id] = active.first { $0.screen == screen }?.tree  // nil on a full-screen Space
        } else {
          home[id] = active.first?.tree  // stranded off every display: bring it back
        }
      }
    }

    // a window the user just dropped on another display (in Mission Control, say) takes the focus with it
    let dropped = followDrop ? home.first { id, to in trees.values.contains { $0 !== to && $0.contains(id) } }?.key : nil
    followDrop = false
    restore(home)
    // a workspace with tiling off keeps its tree as it was, for when tiling comes back
    for tree in trees.values where tree.enabled {
      let showing = active.contains { $0.tree === tree }
      // an app that stopped answering (Mail napping) keeps its tiles until it speaks again
      for id in tree.windows
      where !(id == Manager.hole && splitting) && home[id].map({ $0 !== tree }) ?? (showing && !silent.contains(wins[id]?.pid ?? 0)) { tree.remove(id) }
    }
    for (id, tree) in home.sorted(by: { $0.key < $1.key }) where tree.enabled {
      if splitting, let s = armed, s.tree === tree, !tree.contains(id), tree.contains(s.beside) {
        tree.remove(Manager.hole)
        tree.split(s.beside, with: id, s.axis)
        armed = nil
      } else {
        tree.insert(id)
      }
    }
    if adopt {
      adopt = false
      adoptManualChanges()
    }
    relayout()
    if let dropped { activate(dropped) }

    // a window is matched to its number by its frame, which fails while it is still moving: tried again a
    // few times for one in use, since a floating window with no number is not remembered across a restart
    let unnumbered = wins.keys.contains { id in
      numbers[id] == nil && (userFloat.contains(id) || trees.values.contains { $0.contains(id) })
    }
    if !opened.isEmpty { numberTries = 0 }
    if !opened.isEmpty || unnumbered && numberTries < 5 {
      if opened.isEmpty { numberTries += 1 }
      for (n, id) in windowNumbers() { numbers[id] = n }
      for id in opened where wins[id] != nil { onEvent("window-opened", describe(id)) }
      opened = []
    }
    // written when it changes, not at quit: an upgrade ends us without a goodbye
    var floating = Dictionary(uniqueKeysWithValues: floatOnSight.map { ("\($0.key)", $0.value) })
    for id in userFloat.union(stubborn) {
      if let n = numbers[id], let pid = wins[id]?.pid, pid != getpid() { floating["\(n)"] = Int(pid) }
    }
    if floating != savedFloating {
      savedFloating = floating
      UserDefaults.standard.set(floating, forKey: "floating")
    }
    let ms = Date().timeIntervalSince(t0) * 1000
    stats = (stats.count + 1, ms, max(stats.maxMs, ms))
  }

  /// Not where its tile is, and by our doing: on its way there, or being checked for refusing its size.
  /// A mouse button let go meanwhile, anywhere, is not the user moving this window.
  func inFlight(_ id: Int) -> Bool {
    wrote[id] != nil || doubted.contains(id) || markAt[id] != nil || wins[id].flatMap(motion.target) != nil
  }

  /// After a mouse drag: a resized window keeps its new size (its neighbours
  /// give way), and a window dropped onto another trades places with it.
  func adoptManualChanges() {
    if config.drag == "float" {
      // moved or resized by hand: the window is yours now, out of the layout at the frame you gave it
      for (_, tree) in active where tree.enabled {
        for id in tree.windows where !inFlight(id) {
          guard let was = rects[id], let now = wins[id]?.frame, !now.near(was, 5) else { continue }
          userTile.remove(id)
          userFloat.insert(id)
          tree.remove(id)
        }
      }
      return
    }
    for (screen, tree) in active where tree.enabled {
      for id in tree.windows where !inFlight(id) {
        guard let was = rects[id], let now = wins[id]?.frame else { continue }
        let dw = now.width - was.width
        let dh = now.height - was.height
        if abs(dw) > 5 { tree.resize(id, by: dw, inner: gaps(screen).inner, axis: .h) }
        if abs(dh) > 5 { tree.resize(id, by: dh, inner: gaps(screen).inner, axis: .v) }
        if abs(dw) > 5 || abs(dh) > 5 { continue }
        if let other = tree.windows.first(where: { $0 != id && rects[$0]?.contains(now.centre) == true }) {
          tree.swap(id, other)
          return
        }
      }
    }
  }

  /// A while after writing frames: a window that did not take the size it was
  /// given (System Settings has a fixed width) floats, or with `fixedSize: tile`
  /// keeps its place in the layout at whatever size it did take.
  func checkWrites() {
    let asked = wrote
    wrote = [:]
    if !markAt.isEmpty {  // a late window that never said it arrived
      for id in markAt.keys where wins[id].flatMap(motion.target) == nil {
        if let now = wins[id]?.frame { markAt[id] = rects[id]?.near(now, 2) == true ? nil : now }
      }
      drawBorders()
    }
    var again = false
    for (id, r) in asked {
      // sent somewhere else since: looked at when it gets there
      guard let w = wins[id], motion.target(w) == nil, let now = w.frame else { continue }
      guard !now.sized(r, 10) else {
        doubted.remove(id)
        resent[id] = nil
        // the right size in the wrong place: a write the app dropped (busy, or mid-animation). Sent once more
        if abs(now.minX - r.minX) > 10 || abs(now.minY - r.minY) > 10, rects[id] == r, nudged.insert(id).inserted {
          motion.place(w, r)
          wrote[id] = r
          again = true
        } else {
          nudged.remove(id)
        }
        continue
      }
      // a slow app is still on its way at the first look: only one that is wrong twice has refused. One that has not
      // budged gets a third: taken at the size it is about to leave, it would be given nearly the whole workspace.
      // Not one that room was made for before: that it won't shrink is known, and its neighbours lie under it meanwhile
      if doubted.insert(id).inserted || (roomy[id] == nil && cameFrom.removeValue(forKey: id)?.sized(now, 2) == true) {
        wrote[id] = r
        again = true
        continue
      }
      doubted.remove(id)
      if config.fixedSize == "tile" || userTile.contains(id) {
        // kept in the layout at its own size. The layout makes room for it, so it lies beside its
        // neighbours rather than across them: once for each number of windows it shares the workspace
        // with, or two that cannot both fit would take the room from each other for ever
        if let tree = trees.values.first(where: { $0.contains(id) }), roomy[id] != tree.windows.count {
          roomy[id] = tree.windows.count
          if abs(now.width - r.width) > 10 { tree.resize(id, by: now.width - r.width, inner: gaps(of: tree).inner, axis: .h) }
          if abs(now.height - r.height) > 10 { tree.resize(id, by: now.height - r.height, inner: gaps(of: tree).inner, axis: .v) }
        } else {
          settled[id] = (r, now)
        }
      } else {
        stubborn.insert(id)
      }
      schedule()
    }
    if again { DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { self.checkWrites() } }
  }

  /// Drops the focused window's mark at once, then looks again when things have settled.
  func unmark(_ id: Int? = nil) {
    leaving = Date()
    leavingID = id ?? litID
    // drawn before anything is asked of the app: it answers nothing until its animation is over
    lit = nil
    marked = (rects.map { .init(id: $0.key, rect: shownAt($0.key) ?? $0.value, active: false) }, [])
    showMarks()
    borders.dim()
    // told by the app that it is gone: lay out now. Otherwise it is busy animating and would only keep us waiting
    if id != nil { schedule() }
    lookSoon()
  }

  /// After a close or minimize the app may never tell us of: the window server's list shows the window gone
  /// when its fade ends, so look as that happens and a few times after. A look that finds nothing changed
  /// asks no app anything.
  func lookSoon() {
    for wait in [0.2, 0.35, 0.5, 0.7, 1.55] { DispatchQueue.main.asyncAfter(deadline: .now() + wait) { self.schedule() } }
  }

  func drawBorders() {
    // a window on its way out (closing, minimizing) loses its mark at once, not when its animation ends
    // by window, and for as long as the slowest animation: macOS still calls it focused on the way down
    let front = focusedID()
    let focused = front == leavingID && Date().timeIntervalSince(leaving) < 1.5 ? nil : front
    var marks = rects.map { Borders.Mark(id: $0.key, rect: shownAt($0.key) ?? $0.value, active: $0.key == focused) }
    // a floating window is marked too while it has focus: it is in front then, so its outline covers
    // nothing. Not mid-drag, when its frame is ahead of what we know; and only a real window, not a
    // preview or a panel, which come and go faster than we hear of it.
    if let focused, rects[focused] == nil, seen[focused] != nil, !dragged, ignored[focused] == nil, let w = wins[focused],
      let known = cache[w.pid]?.first(where: { $0.id == focused }), known.standard, !known.fullscreen,
      let f = motion.at(w) ?? w.frame, f.width > 100, f.height > 100,
      // not the Finder's desktop, a window too: it covers a whole display, menu bar and all, where a
      // zoomed window stops under the menu bar
      !NSScreen.screens.contains(where: { f.width >= $0.frame.width && f.height >= $0.frame.height })
    {
      marks.append(.init(id: focused, rect: f, active: true))
    }
    lit = marks.first { $0.active }?.rect
    litID = lit == nil ? nil : focused
    // the focused window's mark is drawn above every window: one in front of it (a floating one that
    // overlaps, a window raised without taking focus) would get the mark painted across it
    var covers: [CGRect] = []
    if lit != nil, let n = focused.flatMap({ numbers[$0] }) {
      // front to back: the rest are behind it
      let list = ServerWindow.list(.optionOnScreenOnly)
      if let at = list.firstIndex(where: { $0.number == n }) {
        covers = list[..<at].filter { $0.layer == 0 && $0.pid != getpid() }.map(\.frame)
      }
    }
    marked = (marks, covers)
    showMarks()
  }

  /// A floating window has moved: its mark goes with it at once, also just after a layout, when what is heard of
  /// a tiled window is only the echo of our own write. Several moves in a burst are drawn once.
  private func follow(_ w: Win) {
    guard !following, NSEvent.pressedMouseButtons == 0, let id = ids[w], id == litID || id == announced, rects[id] == nil,
      motion.target(w) == nil
    else { return }
    following = true
    DispatchQueue.main.async {
      self.following = false
      self.drawBorders()
    }
  }

  /// Where a window's mark goes when that is not its tile: on its way there, late, or stopped short.
  private func shownAt(_ id: Int) -> CGRect? { wins[id].flatMap(motion.at) ?? markAt[id] }

  private func showMarks() {
    // mid-drag the mark is off, and stays off until the button is let go. The button is asked too, since
    // letting go over a window of our own is not something we are told
    if dragged, NSEvent.pressedMouseButtons != 0 { return }
    // the one window the focused mark is drawn in covers its whole way, so it need not move with it
    let sweep = litID.flatMap { wins[$0] }.flatMap { w in motion.target(w).flatMap { to in motion.at(w)?.union(to) } }
    if sweep == nil { swept = nil } else if let sweep { swept = swept.map { $0.contains(sweep) ? $0 : $0.union(sweep) } ?? sweep }
    borders.update(
      config.style == "plain" ? [] : marked.marks, config.border, glow: config.style == "shadow", covers: marked.covers, sweep: swept)
  }

  /// Windows have moved a step: their marks go with them, with nothing asked of any app.
  private func stepped() {
    lastLayout = Date()  // what we hear of it is the echo of our own writes, not the user's hand
    guard !marked.marks.isEmpty else { return }
    for i in marked.marks.indices {
      if let r = wins[marked.marks[i].id].flatMap(motion.at) { marked.marks[i].rect = r }
    }
    if let now = marked.marks.first(where: \.active)?.rect { lit = now }
    showMarks()
  }

  /// Whether windows glide to their places or are simply put there.
  var gliding: Bool { config.animate && !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion }

  /// A tile has been given its frame, and took `got` (nil: it did not say).
  func landed(_ id: Int, _ r: CGRect, _ got: CGRect?) {
    guard rects[id] == r else { return }  // the layout has changed since
    // marked where it really is, not where it was sent: a window with a smallest size of its own (an
    // App Store page) stops short of its tile, and a slow app gets there a moment after being asked
    if let got, !got.near(r, 2) { markAt[id] = got }
    if wrote.isEmpty { DispatchQueue.main.asyncAfter(deadline: .now() + (gliding ? 0.25 : 0.4)) { self.checkWrites() } }
    wrote[id] = r
  }

  func relayout() {
    remember()
    // a window tiled or floated changes the layout: the menu bar's mark follows it, not only focus
    defer { if config.menuBarTiled { onChange() } }
    rects = [:]
    markAt = [:]
    var tiles: [(id: Int, w: Win, to: CGRect)] = []
    for (screen, tree) in active where tree.enabled {
      for (id, exact) in tree.layout(in: workArea(screen), gaps: gaps(screen)) {
        let r = CGRect(
          x: exact.minX.rounded(), y: exact.minY.rounded(), width: exact.width.rounded(),
          height: exact.height.rounded())
        rects[id] = r
        guard let w = wins[id], !silent.contains(w.pid) else { continue }
        if motion.target(w) != r { tiles.append((id, w, r)) }  // else on its way there already
      }
    }
    let still = tiles.filter { motion.at($0.w) == nil }
    let frames = Win.frames(
      // a window can be in two layouts for a moment: one that was off while it changed display, and just came back
      Dictionary(still.map { ($0.id, $0.w) }, uniquingKeysWith: { a, _ in a }))
    var going: [(id: Int, w: Win, from: CGRect, to: CGRect)] = []
    for (id, w, r) in tiles {
      guard let now = motion.at(w) ?? frames[id] else {
        // it did not answer: the frame it was owed is written when it does, not forgotten
        if let app = NSRunningApplication(processIdentifier: w.pid), !app.isTerminated {
          silent.insert(w.pid)
          probe(app)
        }
        continue
      }
      if let s = settled[id], s.asked == r, s.got == now {  // as close as this window gets
        rects[id] = now
        continue
      }
      // only write when something differs: no write, no echo, no fight
      if motion.target(w) != nil || !now.near(r, 1) { going.append((id, w, now, r)) }
    }
    // a whole desktop falling into place goes one window after another, left to right; a change to one or
    // two all at once; and growing or shrinking in short steps, since the key is often held
    going.sort { ($0.to.minX, $0.to.minY) < ($1.to.minX, $1.to.minY) }
    let many = going.count > 3
    let little = going.allSatisfy { $0.from.near($0.to, 80) }
    let length = (many ? 0.42 : little ? 0.25 : 0.34) * config.stretch
    for (i, g) in going.enumerated() {
      if motion.at(g.w) == nil {
        // sent to the same tile again, a slow app starts again, so it is looked at afresh; but not for ever, or one that refuses
        // its size, and says so each time, would never be judged
        let times = resent[g.id].map { $0.to == g.to ? $0.times + 1 : 1 } ?? 1
        resent[g.id] = (g.to, times)
        if times <= 3 {
          cameFrom[g.id] = g.from
          if times > 1 { doubted.remove(g.id) }
        }
      }
      if gliding, !g.from.near(g.to, 4) || motion.target(g.w) != nil {
        motion.go(g.w, from: g.from, to: g.to, length: length, delay: many ? Double(min(i, 8)) * 0.02 : 0) {
          self.landed(g.id, g.to, $0)
          // worked out afresh once, with the last to land: until then the marks only follow
          if !self.motion.moving || self.markAt[g.id] != nil {
            self.drawBorders()
          } else if let i = self.marked.marks.firstIndex(where: { $0.id == g.id }) {
            self.marked.marks[i].rect = g.to
          }
        }
      } else {
        motion.place(g.w, g.to, from: g.from)
        landed(g.id, g.to, g.w.frame)
      }
    }
    lastLayout = Date()
    drawBorders()
  }

  /// The workspace the user is in: the focused window's display, else the pointer's.
  func currentTree() -> Tree? {
    let point = focusedID().flatMap { wins[$0] }.flatMap(bound)?.centre ?? NSScreen.pointer
    return (active.first { $0.screen.axFrame.contains(point) } ?? active.first)?.tree
  }

  var tilingHere: Bool { currentTree()?.enabled ?? true }
  /// Whether the focused window is in the layout; nil when no known window has focus.
  var focusedTiled: Bool? { focusedID().map { id in trees.values.contains { $0.contains(id) } } }

  // MARK: focus

  func focusedID() -> Int? { focusedWindow().flatMap { ids[$0] } }

  /// The front app is asked once for everything one event sets off (the marks, the menu bar, the layout),
  /// and again for the next.
  private func focusedWindow() -> Win? {
    if case .some(let known) = front { return known }
    var w: Win?
    if let pid = NSWorkspace.shared.frontmostApplication?.processIdentifier,
      let el: AXUIElement = Win(el: AXUIElementCreateApplication(pid), pid: pid).get(kAXFocusedWindowAttribute)
    {
      w = Win(el: el, pid: pid)
    }
    front = .some(w)
    DispatchQueue.main.async { self.front = nil }
    return w
  }

  func focusChanged() {
    // the menu bar's tiled-or-floating mark follows every focus change, not only a display's
    if config.menuBarTiled { onChange() }
    guard !paused, let id = focusedID(), let f = wins[id].flatMap(bound) else { return }
    // mid-split, picking a window that is already open (from the Dock, Cmd-Tab) brings it in
    if splitting, !picking, let s = armed, id != s.beside, !s.tree.contains(id) {
      userFloat.remove(id)
      stubborn.remove(id)
      userTile.insert(id)
      schedule()
    }
    for tree in trees.values where tree.contains(id) { tree.focused = id }
    if id != announced {
      announced = id
      recent.removeAll { $0 == id }
      recent.insert(id, at: 0)
      learnNumber(id)  // wanted by the marks too, whether or not anyone hears the event
      onEvent("focus-changed", describe(id))
    }
    seen(id)
    drawBorders()
    guard let screen = NSScreen.holding(f), screen != lastScreen else { return }
    let first = lastScreen == nil
    lastScreen = screen
    onChange()
    // lazily: only when the pointer isn't on that monitor already
    if !first, !screen.frame.contains(NSEvent.mouseLocation), !unmanaged(screen) {
      CGWarpMouseCursorPosition(CGPoint(x: screen.axFrame.midX, y: screen.axFrame.midY))
    }
  }

  func activate(_ id: Int) {
    guard let w = wins[id] else { return }
    front = nil
    AXUIElementPerformAction(w.el, kAXRaiseAction as CFString)
    AXUIElementSetAttributeValue(w.el, kAXMainAttribute as CFString, kCFBooleanTrue)
    // through Accessibility rather than NSRunningApplication.activate(), which
    // macOS may ignore when the caller is a background app
    AXUIElementSetAttributeValue(
      AXUIElementCreateApplication(w.pid), kAXFrontmostAttribute as CFString, kCFBooleanTrue)
  }

  // MARK: diagnostics

  func diagnostics() -> String {
    var out = [
      "rejig \(version) on macOS \(ProcessInfo.processInfo.operatingSystemVersionString)",
      "accessibility granted: \(Access.granted)\(Access.partial ? " (chosen apps only)" : ""), paused: \(paused), mode: \(mode), screen locked: \(locked)",
      spaces.describe(),
      "reconciles: \(stats.count), last \(String(format: "%.1f", stats.lastMs)) ms, slowest \(String(format: "%.1f", stats.maxMs)) ms",
      "apps too slow to answer: \(silent.compactMap { NSRunningApplication(processIdentifier: $0)?.localizedName }.sorted())",
      "windows known: \(wins.count), floated for refusing their tile: \(stubborn.compactMap { names[$0] }), apps observed: \(observers.count), Spaces with a tree: \(trees.count)",
    ]
    out.append(
      "slowest apps to answer: "
        + appMs.sorted { $0.value > $1.value }.prefix(4).map { "\($0.key) \(String(format: "%.1f", $0.value)) ms" }
        .joined(separator: ", "))
    out += problems.map { "problem: \($0)" }
    for (screen, tree) in active {
      out.append(
        "\(screen.localizedName) \(screen.axVisibleFrame): \(tree.enabled ? "\(tree.windows.count) tiled" : "tiling off")")
      for id in tree.windows {
        out.append("  \(names[id] ?? "?") \(rects[id].map { "\($0)" } ?? "-")\(tree.focused == id ? " [focused]" : "")")
      }
    }
    return out.joined(separator: "\n") + "\n"
  }
}
