import AppKit
import Carbon.HIToolbox
import TileCore

let manager = Manager()

private func axCallback(_: AXObserver, _ el: AXUIElement, _ name: CFString, _: UnsafeMutableRawPointer?) {
  manager.axEvent(el, name as String)
}

/// Owns the window state and keeps it in line with the screen. Main thread only, driven entirely by events:
/// hotkeys, Accessibility notifications and workspace notifications.
final class Manager {
  let spaces = Spaces()
  let agentScreen = AgentScreen()
  var agentTiling = false  // also tile the agent screen
  var parked: [Int: CGRect] = [:]  // windows on the agent screen -> their frame before
  var mode = "main"
  var paused = false {
    didSet {
      needsFullRefresh = true
      bind()
      schedule()
    }
  }
  var onChange: () -> Void = {}
  var openSettings: (String) -> Void = { _ in }  // takes a tab name
  var openSearch: (String) -> Void = { _ in }  // takes the initial query
  var onShortcutMissing: () -> Void = {}
  var onRun: (String) -> Void = { _ in }
  var intercept: (String) -> Bool = { _ in false }  // lets the welcome claim a command
  var onSplit: (() -> Void)?  // replaces the launcher while practising
  /// True while the welcome's practice windows are up. Our own app is then managed like any other.
  var practising = false {
    didSet {
      if !practising { ids.keys.filter { $0.pid == getpid() }.forEach(forget) }
      cache[getpid()] = nil
      needsFullRefresh = true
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
  var recent: [Int] = []  // most recently focused first
  var floatRuleCache: [String: Bool] = [:]  // app name -> matches a float rule
  var matchesTitleRule: [Int: Bool] = [:]  // matches a title rule, judged by its first title
  /// Closed windows stay in the layout until the next reconcile, because a closed tab hands its tile to the
  /// next one.
  var closedWindows: [Int: Standing] = [:]
  var lastVisibleSpaces = Set<Int>()
  var spacesAtLastQuery: [pid_t: Set<Int>] = [:]  // Spaces visible when each app was last queried
  let motion = Motion()
  private var redrawQueued = false
  private var sweepRect: CGRect?  // area covered by the focused window's glide
  private var currentMarks: (marks: [Borders.Mark], covers: [CGRect]) = ([], [])
  var userFloat = Set<Int>()
  var userTile = Set<Int>()
  // Windows taken with `hold`, and who holds them. Never tiled, resized or focused.
  var heldBy: [Int: String] = [:] {
    didSet {
      for id in rexWaits.keys where heldBy[id] == nil { rexWaits.removeValue(forKey: id)?.terminate() }
      for id in holdTokens.keys where heldBy[id] == nil { holdTokens[id] = nil }
    }
  }
  var holdTokens: [Int: Int] = [:]  // identifies each hold, so a replaced one can't release its successor
  var lastHoldToken = 0
  var rexWaits: [Int: Process] = [:]  // `rex wait` processes, for windows held by a Rex session
  var held: [String] { heldBy.values.sorted() }
  /// Events for `rejig events`. The payload is only evaluated when someone is subscribed.
  var onEvent: (String, @autoclosure () -> [String: Any]) -> Void = { _, _ in }
  var notices = Notices()
  var rexTitles: (at: Date, of: [Int: String]) = (.distantPast, [:])
  var numbers: [Int: CGWindowID] = [:]
  var newlyOpened: [Int] = []  // announced at the end of the reconcile
  var lastAnnouncedFocus: Int?
  var desktop: [Int: Int] = [:]  // last known desktop of each window
  var frameBeforeSnap: [Int: CGRect] = [:]  // for "snap restore"
  // Set by `split`: the next window to open or be picked goes beside this one.
  var pendingSplit: (beside: Int, tree: Tree, axis: Orientation, at: Date)?
  var splitting: Bool { pendingSplit.map { Date().timeIntervalSince($0.at) < 30 } ?? false }
  var recentlyClosedTiles: [pid_t: [Date]] = [:]
  var tilesToRestore: [String: Int] = [:]  // bundle ID -> tiles to give back when the app relaunches
  /// Windows that were floating when Rejig last ran, as window number -> pid. The pid guards against reused
  /// numbers.
  var savedFloats: [Int: Int] = {
    let saved = UserDefaults.standard.dictionary(forKey: "floating") as? [String: Int] ?? [:]
    var out: [Int: Int] = [:]
    for w in ServerWindow.list() where saved["\(w.number)"] == Int(w.pid) { out[Int(w.number)] = Int(w.pid) }
    return out
  }()
  var savedFloating: [String: Int] = [:]
  lazy var remembered = Memory.load()
  var pendingRestores: [(tree: Tree, shape: Shape, windows: [Int], met: Int, until: Date)] = []
  var lastSavedMemory = Memory()
  var saveScheduled = false
  var recording = false  // Settings is waiting for a key press
  var actualFrames: [Int: CGRect] = [:]  // frames of windows that aren't where their tile is
  var numberRetries = 0
  let launchTime = Date()
  static let placeholder = -1  // stands in for the window a split is waiting for
  var pickingForSplit = false

  func cancelSplit() {
    guard pendingSplit != nil else { return }
    pendingSplit = nil
    trees.values.forEach { $0.remove(Manager.placeholder) }
    relayout()
  }
  // What each app last reported. Only apps that raised an event are asked again.
  typealias Seen = (id: Int, frame: CGRect, fullscreen: Bool, resizable: Bool, standard: Bool)
  var cache: [pid_t: [Seen]] = [:]
  var dirtyApps = Set<pid_t>()
  var needsFullRefresh = true
  var createdWindows = Set<Win>()  // not yet identified
  var launchedApps = Set<pid_t>()  // apps started after Rejig
  var refusedTile = Set<Int>()  // won't take their tile's size, so floated
  var pendingWrites: [Int: CGRect] = [:]  // frames to verify
  var suspectedRefusals = Set<Int>()  // had the wrong size once, checked again before floating
  var frameBeforeWrite: [Int: CGRect] = [:]
  var resendCounts: [Int: (to: CGRect, times: Int)] = [:]
  var repositioned = Set<Int>()
  var madeRoomFor: [Int: Int] = [:]  // window -> window count when the layout last made room for it
  var fixedSizeFrames: [Int: (asked: CGRect, got: CGRect)] = [:]
  var visibleFrames: [Int: CGRect] = [:]  // every window on the visible Spaces, tiled or not
  var adoptDrag = false
  let borders = Borders()
  var focusedMark: CGRect?
  var dimmedForClick = false
  var closingID: Int?
  var focusedMarkID: Int?
  var closingSince = Date.distantPast
  var trees: [Int: Tree] = [:]  // by Space id
  var active: [(screen: NSScreen, tree: Tree)] = []
  var tileFrames: [Int: CGRect] = [:]
  var observers: [pid_t: AXObserver] = [:]
  var pending = false
  var dragged = false
  var snapFrames: [Int: CGRect] = [:]
  let windowManager = UserDefaults(suiteName: "com.apple.WindowManager")  // Stage Manager settings
  private var grabbedMidGlide: (w: Win, at: CGRect)?  // a window grabbed mid-glide, and where it was put
  var draggedID: Int?
  var snapTarget: String?  // place a drag would snap to if released now
  let footprint = Footprint()
  var reconcileDeferred = false
  var focusFollowsDrop = false
  var lastLayout = Date.distantPast
  private var cachedFocus: Win??  // cached for the current event only
  var lastScreen: NSScreen?  // the display with keyboard focus
  // The last regular app in front, ignoring menu bar apps.
  var lastApp = NSWorkspace.shared.frontmostApplication.flatMap { $0.activationPolicy == .regular ? $0.processIdentifier : nil }
  var stats = (count: 0, lastMs: 0.0, maxMs: 0.0)
  var appMs: [String: Double] = [:]
  // Apps too slow to query on the main thread. They are polled in the background and left out of the layout.
  var unresponsive = Set<pid_t>()
  var lastServerWindows: [pid_t: Set<CGWindowID>] = [:]  // from the window server, at the last reconcile
  var probing = Set<pid_t>()
  // While the screen is locked, Accessibility lists windows but not their frames, so nothing can be laid out.
  var locked = (CGSessionCopyCurrentDictionary() as? [String: Any])?["CGSSessionScreenIsLocked"] as? Bool == true

  func start() {
    guard !started else { return }
    started = true
    lastVisibleSpaces = Set(spaces.shown.values)
    motion.onStep = { [unowned self] in self.stepped() }
    AXUIElementSetMessagingTimeout(AXUIElementCreateSystemWide(), 0.25)  // don't let a hung app block us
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
      self.spaces.hiddenDisplay = self.agentScreen.uuid
      self.needsFullRefresh = true
      self.schedule()
      self.onChange()
    }
    for (name, state) in [("com.apple.screenIsLocked", true), ("com.apple.screenIsUnlocked", false)] {
      DistributedNotificationCenter.default().addObserver(forName: Notification.Name(name), object: nil, queue: .main) {
        [unowned self] _ in
        self.locked = state
        self.unresponsive = []
        self.needsFullRefresh = true
        self.schedule()
        self.onEvent(state ? "screen-locked" : "screen-unlocked", [:])
      }
    }
    // The default keys avoid characters typed with Option, which depend on the keyboard layout.
    DistributedNotificationCenter.default().addObserver(
      forName: Notification.Name(kTISNotifySelectedKeyboardInputSourceChanged as String), object: nil, queue: .main
    ) { [unowned self] _ in
      Hotkeys.forgetKeyboard()
      if !self.recording { self.reload(changedOnly: true) }
    }
    // Preview the snap target while a window is dragged to a screen edge.
    NSEvent.addGlobalMonitorForEvents(matching: .leftMouseDragged) { [unowned self] _ in
      guard self.config.edgeSnap, !self.paused, self.draggedID != nil else { return }
      let p = NSEvent.mouseLocation
      guard let screen = NSScreen.screens.first(where: { $0.frame.insetBy(dx: -1, dy: -1).contains(p) }) else { return }
      let f = screen.frame
      // An edge shared with another display doesn't count.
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
      guard place != self.snapTarget else { return }
      self.snapTarget = place
      if place != nil, self.config.haptics { NSHapticFeedbackManager.defaultPerformer.perform(.alignment, performanceTime: .now) }
      self.footprint.show(place.flatMap { TileCore.place($0, in: self.usable(screen), inner: self.gaps(screen).inner, size: .zero) })
    }
    NSEvent.addGlobalMonitorForEvents(matching: .leftMouseUp) { [unowned self] _ in
      let snapping = self.snapTarget != nil && self.draggedID != nil
      if let place = self.snapTarget, let id = self.draggedID {
        self.footprint.show(nil)
        let number = self.numbers[id] ?? self.windowNumbers().first { $0.value == id }?.key
        self.run("snap \(place)" + (number.map { " --window-id \($0)" } ?? ""))
      }
      self.snapTarget = nil
      self.draggedID = nil
      self.grabbedMidGlide = nil
      if self.dragged {
        self.dragged = false
        self.adoptDrag = true
        // Redraw the mark on a floating window right away. A tiled one gets it back as it returns to its
        // tile.
        if !snapping, let id = self.focusedID(), self.tileFrames[id] == nil { self.drawBorders() }
        self.schedule()
      }
      if self.reconcileDeferred {
        self.reconcileDeferred = false
        // A window dropped on another desktop takes a moment to arrive.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) {
          self.needsFullRefresh = true
          self.focusFollowsDrop = true
          self.schedule()
        }
      }
      // Clicking where the close and minimize buttons are hides the mark before the window animates away.
      // This goes by position only, so other clicks there make the mark blink.
      let at = NSScreen.pointer
      if let lit = self.focusedMark, CGRect(x: lit.minX, y: lit.minY, width: 64, height: 34).contains(at) {
        self.unmark()
      } else if self.tileFrames.values.contains(where: { CGRect(x: $0.minX, y: $0.minY, width: 64, height: 34).contains(at) }) {
        self.reconcileSoon()
      } else if self.dimmedForClick {
        self.drawBorders()
      }
      self.dimmedForClick = false
    }
    NSEvent.addGlobalMonitorForEvents(matching: .leftMouseDown) { [unowned self] _ in
      let at = NSScreen.pointer
      // Grabbing a gliding window finishes the glide, or it would fight the drag.
      if self.motion.moving,
        let n = ServerWindow.list(.optionOnScreenOnly).first(where: { $0.layer == 0 && $0.pid != getpid() && $0.frame.contains(at) })?.number,
        let w = self.numbers.first(where: { $0.value == n }).flatMap({ self.wins[$0.key] }), let to = self.motion.target(w)
      {
        self.motion.place(w, to)
        self.grabbedMidGlide = (w, w.frame ?? to)  // may differ from the target if the window has a minimum size
        // Otherwise the next check would read this as a refused size.
        if let id = self.ids[w] { self.pendingWrites[id] = nil }
        self.schedule()
      }
      guard let lit = self.focusedMark, lit.insetBy(dx: -8, dy: -8).contains(at),
        CGRect(x: lit.minX, y: lit.minY, width: 64, height: 34).contains(at) || !lit.insetBy(dx: 8, dy: 8).contains(at)
      else { return }
      self.dimmedForClick = true
      self.borders.dim()
    }
    NSEvent.addGlobalMonitorForEvents(matching: .keyDown) { [unowned self] e in
      if e.keyCode == 46, e.modifierFlags.intersection(.deviceIndependentFlagsMask) == .command { self.unmark() }
      if e.keyCode == 53 { self.cancelSplit() }  // Escape
      // Command-W: Safari and others report closed windows late or not at all.
      if e.keyCode == 13, e.modifierFlags.intersection(.deviceIndependentFlagsMask) == .command {
        self.reconcileSoon()
      }
    }
    // Don't fight AeroSpace over the same windows.
    if !NSRunningApplication.runningApplications(withBundleIdentifier: "bobko.aerospace").isEmpty { paused = true }
    reload()
    for command in config.startup {
      let p = Process()
      p.executableURL = URL(fileURLWithPath: ProcessInfo.processInfo.environment["SHELL"] ?? "/bin/zsh")
      p.arguments = ["-lc", command]
      try? p.run()
    }
  }

  /// `changedOnly` applies just what differs. Settings uses it because it saves on every click.
  func reload(changedOnly: Bool = false) {
    let old = config
    let (loaded, error) = Config.load()
    config = loaded
    spaces.switching = config.switching
    floatRuleCache = [:]
    if old.floatTitles != config.floatTitles { matchesTitleRule = [:] }
    problems = error
    if !changedOnly, let first = error.first { Toast.show(error.count > 1 ? "\(first) (and \(error.count - 1) more, in the menu)" : first) }
    // Compared as text because some of these types aren't Equatable.
    func layout(_ c: Config) -> String {
      "\(c.gaps) \(c.displayGaps.sorted { $0.key < $1.key }.map { "\($0.key) \($0.value.sorted { $0.key < $1.key })" }) \(c.float) \(c.floatTitles) \(c.tile) \(c.fixedSize) \(c.newWindows) \(c.drag) \(c.unmanagedDisplays) \(c.stageStrip)"
    }
    if config.modes[mode] == nil { mode = "main" }
    if !changedOnly || old.modes != config.modes || old.searches != config.searches { bind() }
    if !changedOnly || layout(old) != layout(config) {
      needsFullRefresh = true
      refusedTile = []  // fixedSize may have changed
      fixedSizeFrames = [:]
      schedule()
    } else {
      drawBorders()
      onChange()
    }
  }

  /// We don't observe our own windows, so call this when one opens or closes.
  func ownWindowsChanged() {
    cache[getpid()] = nil
    needsFullRefresh = true
    schedule()
  }

  // MARK: events

  func axEvent(_ el: AXUIElement, _ name: String) {
    cachedFocus = nil
    var pid: pid_t = 0
    AXUIElementGetPid(el, &pid)
    unresponsive.remove(pid)
    dirtyApps.insert(pid)
    switch name {
    case kAXUIElementDestroyedNotification, kAXWindowMiniaturizedNotification:
      let id = ids[Win(el: el, pid: pid)]
      if name == kAXUIElementDestroyedNotification { forget(Win(el: el, pid: pid)) }
      if let id { tileFrames[id] = nil }
      unmark(id ?? 0)
    case kAXWindowMovedNotification, kAXWindowResizedNotification:
      follow(Win(el: el, pid: pid))
      if NSEvent.pressedMouseButtons != 0 {
        // Our own move, while the button is down elsewhere.
        if motion.target(Win(el: el, pid: pid)) != nil { return }
        // The echo of placing a window that was grabbed mid-glide.
        if let c = grabbedMidGlide, c.w == Win(el: el, pid: pid) {
          if c.w.frame?.near(c.at, 2) == true { return }
          grabbedMidGlide = nil
        }
        if !dragged { borders.dim() }
        dragged = true
        if name == kAXWindowMovedNotification, draggedID == nil {
          draggedID = ids[Win(el: el, pid: pid)]
          // Dragging a snapped window away restores its old size, keeping the pointer at the same relative
          // spot.
          if config.restoreOnDrag, let id = draggedID, let to = snapFrames.removeValue(forKey: id),
            let was = frameBeforeSnap.removeValue(forKey: id), let w = wins[id], let f = w.frame,
            f.sized(to, 20)
          {
            let x = NSEvent.mouseLocation.x
            motion.place(w, CGRect(x: x - was.width * (x - f.minX) / f.width, y: f.minY, width: was.width, height: was.height))
          }
        }
      } else if Date().timeIntervalSince(lastLayout) > 0.5 {  // ignore the echo of our own writes
        schedule()
      } else if let id = ids[Win(el: el, pid: pid)], actualFrames[id] != nil, let now = wins[id]?.frame {
        // A slow window has caught up.
        actualFrames[id] = tileFrames[id]?.near(now, 2) == true ? nil : now
        drawBorders()
      }
    case kAXFocusedWindowChangedNotification, kAXMainWindowChangedNotification:
      focusChanged()
      // Probably another tab of the same window.
      if let known = cache[pid], !known.contains(where: { $0.id == ids[Win(el: el, pid: pid)] }) { schedule() }
    case kAXWindowCreatedNotification:
      let w = Win(el: el, pid: pid)
      if createdWindows.count > 100 { createdWindows = [] }  // popovers and the like never get identified
      if let id = ids[w] { floatIfNew(id, pid) } else { createdWindows.insert(w) }
      // Asking immediately slows the app's launch, and many apps resize a window just after creating it.
      for wait in [0.25, 0.8] {
        DispatchQueue.main.asyncAfter(deadline: .now() + wait) {
          self.dirtyApps.insert(pid)
          self.schedule()
        }
      }
    default:
      schedule()
    }
  }

  func workspaceEvent(_ note: Notification) {
    cachedFocus = nil
    let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
    if note.name == NSWorkspace.didActivateApplicationNotification, let pid = app?.processIdentifier {
      dirtyApps.insert(pid)
      if app?.activationPolicy == .regular { lastApp = pid }
    } else {
      needsFullRefresh = true
    }
    switch note.name {
    case NSWorkspace.didTerminateApplicationNotification:
      guard let pid = app?.processIdentifier else { return }
      if let o = observers.removeValue(forKey: pid) {
        CFRunLoopRemoveSource(CFRunLoopGetMain(), AXObserverGetRunLoopSource(o), .defaultMode)
      }
      unresponsive.remove(pid)
      cache[pid] = nil
      spacesAtLastQuery[pid] = nil
      launchedApps.remove(pid)
      createdWindows = createdWindows.filter { $0.pid != pid }
      ids.keys.filter { $0.pid == pid }.forEach(forget)
      motion.forget(pid)
      // An app that quits with tiled windows, to update itself for example, gets as many tiles back on
      // relaunch.
      let tiled = recentlyClosedTiles.removeValue(forKey: pid)?.filter { Date().timeIntervalSince($0) < 5 }.count ?? 0
      if let bundle = app?.bundleIdentifier { tilesToRestore[bundle] = tiled > 0 ? tiled : nil }
    case NSWorkspace.didActivateApplicationNotification:
      focusChanged()
      if let pid = app?.processIdentifier, unresponsive.remove(pid) == nil { return }
    case NSWorkspace.activeSpaceDidChangeNotification:
      spaces.spaceChanged()
      openWhatBelongs()
      tileFrames = [:]
      visibleFrames = [:]
      drawBorders()
      onChange()
      onEvent(
        "workspace-changed",
        ["visible": spaces.shown.map { ["display": $0.key.localizedName, "number": $0.value] as [String: Any] }])
    case NSWorkspace.didLaunchApplicationNotification:
      if let pid = app?.processIdentifier { launchedApps.insert(pid) }
      DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) {
        self.needsFullRefresh = true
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
      kAXMainWindowChangedNotification,  // the only notification TextEdit sends for a tab change
    ] {
      AXObserverAddNotification(observer, el, name as CFString, nil)
    }
    CFRunLoopAddSource(CFRunLoopGetMain(), AXObserverGetRunLoopSource(observer), .defaultMode)
    observers[pid] = observer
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
    newlyOpened.append(id)
    // The window can arrive before the launch notification does.
    let young = app.launchDate.map { $0 > launchTime } ?? false
    if createdWindows.remove(w) != nil || launchedApps.contains(w.pid) || young || w.pid == getpid() { floatIfNew(id, w.pid) }
    if let o = observers[w.pid] { AXObserverAddNotification(o, w.el, kAXUIElementDestroyedNotification as CFString, nil) }
    return id
  }

  /// With `newWindows: float`, new windows stay out of the layout until asked in.
  func floatIfNew(_ id: Int, _ pid: pid_t) {
    let bundle = NSRunningApplication(processIdentifier: pid)?.bundleIdentifier ?? ""
    if splitting {
      userTile.insert(id)
    } else if pid != getpid(), let n = tilesToRestore[bundle] {
      // Counted rather than matched, so a dialog shown at relaunch can use one up.
      tilesToRestore[bundle] = n > 1 ? n - 1 : nil
    } else if pid == getpid() || config.newWindows == "float" && !config.tile.contains(bundle) && !userTile.contains(id) {
      userFloat.insert(id)
    }
  }

  func forget(_ w: Win) {
    motion.stop(w)
    guard let id = ids[w] else { return }
    closedWindows[id] = standing(id)
    ids[w] = nil
    onEvent("window-closed", ["id": numbers[id].map { Int($0) as Any } ?? NSNull(), "pid": Int(w.pid), "app": names[id] ?? ""])
    // Needs the window number, so it has to come before that is cleared. Rex sessions outlive their window.
    settle { $0.window == id && $0.session == nil }
    numbers[id] = nil
    if heldBy.removeValue(forKey: id) != nil { onChange() }
    parked[id] = nil
    wins[id] = nil
    names[id] = nil
    recent.removeAll { $0 == id }
    userFloat.remove(id)
    userTile.remove(id)
    desktop[id] = nil
    frameBeforeSnap[id] = nil
    snapFrames[id] = nil
    refusedTile.remove(id)
    fixedSizeFrames[id] = nil
    suspectedRefusals.remove(id)
    frameBeforeWrite[id] = nil
    resendCounts[id] = nil
    repositioned.remove(id)
    madeRoomFor[id] = nil
    matchesTitleRule[id] = nil
    if trees.values.contains(where: { $0.contains(id) }) {
      recentlyClosedTiles[w.pid] = (recentlyClosedTiles[w.pid] ?? []).filter { Date().timeIntervalSince($0) < 5 } + [Date()]
    }
  }

  // MARK: reconcile

  func shouldTile(_ w: Seen, _ app: NSRunningApplication) -> Bool {
    let id = w.id
    if w.fullscreen { return false }
    if userFloat.contains(id) { return false }
    if userTile.contains(id) { return true }
    // Menu bar apps are only tiled by hand.
    if app.activationPolicy != .regular, app.processIdentifier != getpid() { return false }
    if refusedTile.contains(id) || matchesTitleRule[id] == true { return false }
    guard w.resizable else { return false }
    if config.tile.contains(app.bundleIdentifier ?? "") { return true }
    if named(app) { return false }
    return w.standard
  }

  /// The Finder lists its desktop as a window that covers the whole display.
  static func isDesktop(_ w: Seen, _ displays: [CGRect]) -> Bool {
    !w.standard && !w.fullscreen && displays.contains { w.frame.near($0, 2) }
  }

  /// Matches the file name as well as the localized name, so "messages" works when the app is called
  /// "Nachrichten".
  private func named(_ app: NSRunningApplication) -> Bool {
    let name = app.localizedName ?? "", file = app.bundleURL?.deletingPathExtension().lastPathComponent ?? ""
    if let known = floatRuleCache["\(name)/\(file)"] { return known }
    let matches = config.float.contains { rule in
      [name, file].contains { $0.range(of: rule, options: [.regularExpression, .caseInsensitive]) != nil }
    }
    floatRuleCache["\(name)/\(file)"] = matches
    return matches
  }

  func unmanaged(_ screen: NSScreen) -> Bool {
    screen.localizedName == AgentScreen.name ? !agentTiling : config.unmanagedDisplays.contains(screen.localizedName)
  }

  /// Ends a hold and brings the window back from the agent screen.
  func endHold(_ id: Int) {
    heldBy[id] = nil
    if let was = parked.removeValue(forKey: id) { if let w = wins[id] { motion.place(w, was) } }
  }

  typealias Raw = (el: AXUIElement, frame: CGRect, fullscreen: Bool, resizable: Bool, standard: Bool)

  /// Queries an app's windows. `patience` overrides the default 0.25 s timeout.
  static func ask(_ pid: pid_t, patience: Float? = nil) -> (error: AXError, windows: [Raw], ms: Double) {
    let asked = Date()
    let app = AXUIElementCreateApplication(pid)
    if let patience { AXUIElementSetMessagingTimeout(app, patience) }
    var list: CFTypeRef?
    var error = AXUIElementCopyAttributeValue(app, kAXWindowsAttribute as CFString, &list)
    let windows: [Raw] = (list as? [AXUIElement] ?? []).compactMap { el in
      if let patience { AXUIElementSetMessagingTimeout(el, patience) }
      defer { if patience != nil { AXUIElementSetMessagingTimeout(el, 0) } }  // 0 restores the default
      let v = Win(el: el, pid: pid).read(Win.frameNames + [kAXMinimizedAttribute, "AXFullScreen", kAXSubroleAttribute])
      if v.count == 5, v[2] as? Bool == true { return nil }
      guard let f = Win.frame(v.prefix(2)) else {
        error = .cannotComplete
        return nil
      }
      var resizable: DarwinBoolean = false
      AXUIElementIsAttributeSettable(el, kAXSizeAttribute as CFString, &resizable)
      return (el, f, v[3] as? Bool == true, resizable.boolValue, v[4] as? String == kAXStandardWindowSubrole)
    }
    return (error, windows, Date().timeIntervalSince(asked) * 1000)
  }

  var ownWindows: Bool { NSApp.windows.contains { $0.isVisible && $0.styleMask.contains(.resizable) } }

  func adopt(_ windows: [Raw], _ app: NSRunningApplication) -> [Seen] {
    let pid = app.processIdentifier
    // For our own app, only Settings and the practice windows.
    return windows.filter { pid != getpid() || $0.resizable && $0.standard }.map { raw -> Seen in
      let w = Win(el: raw.el, pid: pid), id = identify(w, app)
      if !config.floatTitles.isEmpty, matchesTitleRule[id] == nil, let title: String = w.get(kAXTitleAttribute), !title.isEmpty {
        matchesTitleRule[id] = config.floatTitles.contains { title.range(of: $0, options: [.regularExpression, .caseInsensitive]) != nil }
      }
      return (id, raw.frame, raw.fullscreen, raw.resizable, raw.standard)
    }
  }

  /// Queries a slow app in the background. It rejoins the layout once it answers in time.
  func probe(_ app: NSRunningApplication) {
    let pid = app.processIdentifier
    guard probing.insert(pid).inserted else { return }
    DispatchQueue.global(qos: .userInitiated).async {
      let answer = Manager.ask(pid, patience: 3)
      DispatchQueue.main.async {
        self.probing.remove(pid)
        guard !app.isTerminated else { return }
        if answer.error == .cannotComplete || answer.ms >= 250 {
          DispatchQueue.main.asyncAfter(deadline: .now() + 2) { if self.unresponsive.contains(pid) { self.probe(app) } }
        }
        guard answer.error != .cannotComplete else { return }
        self.learn(answer.windows, app)
        if answer.ms < 250 {
          self.unresponsive.remove(pid)
          self.observe(app)
        }
        self.schedule()
      }
    }
  }

  /// Updates the trees to match the windows that exist, then lays out. Accessibility only lists windows on
  /// visible Spaces, so the other trees are left alone.
  func reconcile() {
    guard started, !paused, !locked, AXIsProcessTrusted() else { return }
    // Moving a window mid-drag would pull it out of the user's hand. The mouse-up handler reconciles instead.
    if NSEvent.pressedMouseButtons != 0 {
      reconcileDeferred = true
      return
    }
    let t0 = Date(), showing = Set(spaces.active().map(\.1))
    let (full, ask) = (needsFullRefresh, dirtyApps)
    needsFullRefresh = false
    dirtyApps = []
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
    visibleFrames = [:]
    // Menu bar apps are only queried while they have a window on screen.
    var windowed: [pid_t: Set<CGWindowID>] = [:]
    for w in ServerWindow.list(.optionOnScreenOnly) where w.ordinary { windowed[w.pid, default: []].insert(w.number) }
    // Catches windows that came or went without a notification.
    let changed = Set(windowed.keys).union(lastServerWindows.keys).filter { windowed[$0] != lastServerWindows[$0] }
    lastServerWindows = windowed
    let apps = NSWorkspace.shared.runningApplications.filter {
      ($0.processIdentifier == getpid()
        ? practising || ownWindows
        : $0.activationPolicy == .regular
          || $0.activationPolicy == .accessory && windowed[$0.processIdentifier] != nil) && !$0.isHidden
        && !$0.isTerminated && !unresponsive.contains($0.processIdentifier)
    }
    // Queried concurrently, so the wait is the slowest app rather than the sum.
    let stale = apps.filter {
      full || ask.contains($0.processIdentifier) || changed.contains($0.processIdentifier) || cache[$0.processIdentifier] == nil
    }
    let pids = stale.map(\.processIdentifier)
    var answers = [(error: AXError, windows: [Raw], ms: Double)](repeating: (.success, [], 0), count: pids.count)
    answers.withUnsafeMutableBufferPointer { out in
      DispatchQueue.concurrentPerform(iterations: pids.count) { i in
        // our own app answers on this thread, so it is asked below
        if pids[i] != getpid() { out[i] = Manager.ask(pids[i]) }
      }
    }
    if let i = pids.firstIndex(of: getpid()) { answers[i] = Manager.ask(getpid()) }
    for (app, answer) in zip(stale, answers) {
      let pid = app.processIdentifier
      appMs[app.localizedName ?? "?"] = answer.ms
      // Keep what we knew about an app that timed out and retry in the background. Asking again here would
      // cost the full timeout on every pass.
      if answer.error == .cannotComplete {
        unresponsive.insert(pid)
        probe(app)
        continue
      }
      observe(app)
      learn(answer.windows, app, showing: showing)
    }
    for id in closedWindows.keys { trees.values.forEach { $0.remove(id) } }
    closedWindows = [:]
    if full {
      for app in NSWorkspace.shared.runningApplications where unresponsive.contains(app.processIdentifier) { probe(app) }
    }
    if !savedFloats.isEmpty, !newlyOpened.isEmpty {
      for (n, id) in windowNumbers() where savedFloats.removeValue(forKey: Int(n)) != nil { userFloat.insert(id) }
    }
    if !remembered.forced.isEmpty, !newlyOpened.isEmpty {
      for (n, id) in windowNumbers() where remembered.forced.remove(Int(n)) != nil {
        if remembered.owners[Int(n)] == wins[id]?.pid, !userFloat.contains(id) { userTile.insert(id) }
      }
    }
    let displays = NSScreen.screens.map { (screen: $0, frame: $0.axFrame) }
    for app in apps {
      let pid = app.processIdentifier
      for w in cache[pid] ?? [] {
        // A gliding window counts as already being at its target.
        let id = w.id, f = wins[id].flatMap(motion.target) ?? w.frame
        let on = displays.first { $0.frame.contains(f.centre) }?.screen
        if let n = on.flatMap({ spaces.shown[$0] }) { desktop[id] = n }
        if heldBy[id] != nil { continue }
        // Skip tooltips and the Finder's desktop.
        if f.width > 100, f.height > 100, w.fullscreen || on.map({ f.height < $0.frame.height }) ?? true { visibleFrames[id] = f }
        guard shouldTile(w, app) else { continue }
        if let screen = on {
          home[id] = active.first { $0.screen == screen }?.tree  // nil on a full-screen Space
        } else {
          home[id] = active.first?.tree  // off every display
        }
      }
    }

    let dropped = focusFollowsDrop ? home.first { id, to in trees.values.contains { $0 !== to && $0.contains(id) } }?.key : nil
    focusFollowsDrop = false
    restore(home)
    for tree in trees.values where tree.enabled {
      let showing = active.contains { $0.tree === tree }
      // Windows of an unresponsive app keep their tiles.
      for id in tree.windows
      where !(id == Manager.placeholder && splitting) && home[id].map({ $0 !== tree }) ?? (showing && !unresponsive.contains(wins[id]?.pid ?? 0)) { tree.remove(id) }
    }
    for (id, tree) in home.sorted(by: { $0.key < $1.key }) where tree.enabled {
      if splitting, let s = pendingSplit, s.tree === tree, !tree.contains(id), tree.contains(s.beside) {
        tree.remove(Manager.placeholder)
        tree.split(s.beside, with: id, s.axis)
        pendingSplit = nil
      } else {
        tree.insert(id)
      }
    }
    if adoptDrag {
      adoptDrag = false
      adoptManualChanges()
    }
    relayout()
    if let dropped { activate(dropped) }

    // A window without a number is matched by frame, which fails while it is moving, so retry a few times. A
    // floating window needs its number to be remembered across restarts.
    let unnumbered = wins.keys.contains { id in
      numbers[id] == nil && (userFloat.contains(id) || trees.values.contains { $0.contains(id) })
    }
    if !newlyOpened.isEmpty { numberRetries = 0 }
    if !newlyOpened.isEmpty || unnumbered && numberRetries < 5 {
      if newlyOpened.isEmpty { numberRetries += 1 }
      for (n, id) in windowNumbers() { numbers[id] = n }
      for id in newlyOpened where wins[id] != nil { onEvent("window-opened", describe(id)) }
      newlyOpened = []
    }
    // Saved on change because an update can kill us without notice.
    var floating = Dictionary(uniqueKeysWithValues: savedFloats.map { ("\($0.key)", $0.value) })
    for id in userFloat.union(refusedTile) {
      if let n = numbers[id], let pid = wins[id]?.pid, pid != getpid() { floating["\(n)"] = Int(pid) }
    }
    if floating != savedFloating {
      savedFloating = floating
      UserDefaults.standard.set(floating, forKey: "floating")
    }
    let ms = Date().timeIntervalSince(t0) * 1000
    stats = (stats.count + 1, ms, max(stats.maxMs, ms))
  }

  /// Whether a window is out of place because of us rather than the user.
  func inFlight(_ id: Int) -> Bool {
    pendingWrites[id] != nil || suspectedRefusals.contains(id) || actualFrames[id] != nil || wins[id].flatMap(motion.target) != nil
  }

  /// Applies a manual resize to the neighbours, and swaps a window dropped on another.
  func adoptManualChanges() {
    if config.drag == "float" {
      for (_, tree) in active where tree.enabled {
        for id in tree.windows where !inFlight(id) {
          guard let was = tileFrames[id], let now = wins[id]?.frame, !now.near(was, 5) else { continue }
          userTile.remove(id)
          userFloat.insert(id)
          tree.remove(id)
        }
      }
      return
    }
    for (screen, tree) in active where tree.enabled {
      for id in tree.windows where !inFlight(id) {
        guard let was = tileFrames[id], let now = wins[id]?.frame else { continue }
        let dw = now.width - was.width
        let dh = now.height - was.height
        if abs(dw) > 5 { tree.resize(id, by: dw, inner: gaps(screen).inner, axis: .h) }
        if abs(dh) > 5 { tree.resize(id, by: dh, inner: gaps(screen).inner, axis: .v) }
        if abs(dw) > 5 || abs(dh) > 5 { continue }
        if let other = tree.windows.first(where: { $0 != id && tileFrames[$0]?.contains(now.centre) == true }) {
          tree.swap(id, other)
          return
        }
      }
    }
  }

  /// Verifies frames written earlier. A window that refused its size floats, or with `fixedSize: tile` stays
  /// in the layout at the size it took.
  func checkWrites() {
    let asked = pendingWrites
    pendingWrites = [:]
    if !actualFrames.isEmpty {
      for id in actualFrames.keys where wins[id].flatMap(motion.target) == nil {
        if let now = wins[id]?.frame { actualFrames[id] = tileFrames[id]?.near(now, 2) == true ? nil : now }
      }
      drawBorders()
    }
    var again = false
    for (id, r) in asked {
      guard let w = wins[id], motion.target(w) == nil, let now = w.frame else { continue }
      guard !now.sized(r, 10) else {
        suspectedRefusals.remove(id)
        resendCounts[id] = nil
        // Right size, wrong place: the app dropped the write. Try once more.
        if abs(now.minX - r.minX) > 10 || abs(now.minY - r.minY) > 10, tileFrames[id] == r, repositioned.insert(id).inserted {
          motion.place(w, r)
          pendingWrites[id] = r
          again = true
        } else {
          repositioned.remove(id)
        }
        continue
      }
      // A slow app may not have resized yet, so it takes two failed checks to count as a refusal, or three if
      // the window hasn't changed size at all. Windows already known not to shrink get no third check.
      if suspectedRefusals.insert(id).inserted || (madeRoomFor[id] == nil && frameBeforeWrite.removeValue(forKey: id)?.sized(now, 2) == true) {
        pendingWrites[id] = r
        again = true
        continue
      }
      suspectedRefusals.remove(id)
      if config.fixedSize == "tile" || userTile.contains(id) {
        // Make room for the window once per window count. Two windows that can't both fit would otherwise
        // keep taking space from each other.
        if let tree = trees.values.first(where: { $0.contains(id) }), madeRoomFor[id] != tree.windows.count {
          madeRoomFor[id] = tree.windows.count
          if abs(now.width - r.width) > 10 { tree.resize(id, by: now.width - r.width, inner: gaps(of: tree).inner, axis: .h) }
          if abs(now.height - r.height) > 10 { tree.resize(id, by: now.height - r.height, inner: gaps(of: tree).inner, axis: .v) }
        } else {
          fixedSizeFrames[id] = (r, now)
        }
      } else {
        refusedTile.insert(id)
      }
      schedule()
    }
    if again { DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { self.checkWrites() } }
  }

  /// Hides the focused window's mark at once, then reconciles when things have settled.
  func unmark(_ id: Int? = nil) {
    closingSince = Date()
    closingID = id ?? focusedMarkID
    focusedMark = nil
    currentMarks = (tileFrames.map { .init(id: $0.key, rect: shownAt($0.key) ?? $0.value, active: false) }, [])
    showMarks()
    borders.dim()
    if id != nil { schedule() }
    reconcileSoon()
  }

  /// Apps don't always report a closed window. The window server's list drops it when its fade ends, so check
  /// a few times around then.
  func reconcileSoon() {
    for wait in [0.2, 0.35, 0.5, 0.7, 1.55] { DispatchQueue.main.asyncAfter(deadline: .now() + wait) { self.schedule() } }
  }

  func drawBorders() {
    // macOS still reports a closing window as focused until its animation ends.
    let front = focusedID()
    let focused = front == closingID && Date().timeIntervalSince(closingSince) < 1.5 ? nil : front
    var marks = tileFrames.map { Borders.Mark(id: $0.key, rect: shownAt($0.key) ?? $0.value, active: $0.key == focused) }
    // A floating window is marked only while focused. Skip panels and previews, which come and go too fast.
    if let focused, tileFrames[focused] == nil, visibleFrames[focused] != nil, !dragged, heldBy[focused] == nil, let w = wins[focused],
      let known = cache[w.pid]?.first(where: { $0.id == focused }), known.standard, !known.fullscreen,
      let f = motion.at(w) ?? w.frame, f.width > 100, f.height > 100,
      // Skip the Finder's desktop.
      !NSScreen.screens.contains(where: { f.width >= $0.frame.width && f.height >= $0.frame.height })
    {
      marks.append(.init(id: focused, rect: f, active: true))
    }
    focusedMark = marks.first { $0.active }?.rect
    focusedMarkID = focusedMark == nil ? nil : focused
    // The mark is drawn above every window, so cut out the ones in front of the focused window.
    var covers: [CGRect] = []
    if focusedMark != nil, let n = focused.flatMap({ numbers[$0] }) {
      let list = ServerWindow.list(.optionOnScreenOnly)
      if let at = list.firstIndex(where: { $0.number == n }) {
        covers = list[..<at].filter { $0.layer == 0 && $0.pid != getpid() }.map(\.frame)
      }
    }
    currentMarks = (marks, covers)
    showMarks()
  }

  /// Keeps the mark on a floating window that has moved.
  private func follow(_ w: Win) {
    guard !redrawQueued, NSEvent.pressedMouseButtons == 0, let id = ids[w], id == focusedMarkID || id == lastAnnouncedFocus, tileFrames[id] == nil,
      motion.target(w) == nil
    else { return }
    redrawQueued = true
    DispatchQueue.main.async {
      self.redrawQueued = false
      self.drawBorders()
    }
  }

  /// Where a window really is, if not at its tile.
  private func shownAt(_ id: Int) -> CGRect? { wins[id].flatMap(motion.at) ?? actualFrames[id] }

  private func showMarks() {
    // Checked as well as `dragged`, because mouse-up over our own windows isn't reported.
    if dragged, NSEvent.pressedMouseButtons != 0 { return }
    let sweep = focusedMarkID.flatMap { wins[$0] }.flatMap { w in motion.target(w).flatMap { to in motion.at(w)?.union(to) } }
    if sweep == nil { sweepRect = nil } else if let sweep { sweepRect = sweepRect.map { $0.contains(sweep) ? $0 : $0.union(sweep) } ?? sweep }
    borders.update(
      config.style == "plain" ? [] : currentMarks.marks, config.border, glow: config.style == "shadow", covers: currentMarks.covers, sweep: sweepRect)
  }

  private func stepped() {
    lastLayout = Date()  // what follows is the echo of our own writes
    guard !currentMarks.marks.isEmpty else { return }
    for i in currentMarks.marks.indices {
      if let r = wins[currentMarks.marks[i].id].flatMap(motion.at) { currentMarks.marks[i].rect = r }
    }
    if let now = currentMarks.marks.first(where: \.active)?.rect { focusedMark = now }
    showMarks()
  }

  var gliding: Bool { config.animate && !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion }

  /// Called when a window has taken its frame. `got` is nil if the app didn't answer.
  func landed(_ id: Int, _ r: CGRect, _ got: CGRect?) {
    guard tileFrames[id] == r else { return }
    // Windows with a minimum size stop short, and slow apps lag, so draw the mark at the actual frame.
    if let got, !got.near(r, 2) { actualFrames[id] = got }
    if pendingWrites.isEmpty { DispatchQueue.main.asyncAfter(deadline: .now() + (gliding ? 0.25 : 0.4)) { self.checkWrites() } }
    pendingWrites[id] = r
  }

  func relayout() {
    remember()
    defer { if config.menuBarTiled { onChange() } }
    tileFrames = [:]
    actualFrames = [:]
    var tiles: [(id: Int, w: Win, to: CGRect)] = []
    for (screen, tree) in active where tree.enabled {
      for (id, exact) in tree.layout(in: workArea(screen), gaps: gaps(screen)) {
        let r = CGRect(
          x: exact.minX.rounded(), y: exact.minY.rounded(), width: exact.width.rounded(),
          height: exact.height.rounded())
        tileFrames[id] = r
        guard let w = wins[id], !unresponsive.contains(w.pid) else { continue }
        if motion.target(w) != r { tiles.append((id, w, r)) }
      }
    }
    let still = tiles.filter { motion.at($0.w) == nil }
    let frames = Win.frames(
      // A window can briefly be in two trees after changing display.
      Dictionary(still.map { ($0.id, $0.w) }, uniquingKeysWith: { a, _ in a }))
    var going: [(id: Int, w: Win, from: CGRect, to: CGRect)] = []
    for (id, w, r) in tiles {
      guard let now = motion.at(w) ?? frames[id] else {
        // No answer: `probe` triggers another layout when the app responds.
        if let app = NSRunningApplication(processIdentifier: w.pid), !app.isTerminated {
          unresponsive.insert(w.pid)
          probe(app)
        }
        continue
      }
      if let s = fixedSizeFrames[id], s.asked == r, s.got == now {  // as close as it gets
        tileFrames[id] = now
        continue
      }
      if motion.target(w) != nil || !now.near(r, 1) { going.append((id, w, now, r)) }
    }
    // Stagger large layouts left to right. Keep small steps short, since the resize key repeats.
    going.sort { ($0.to.minX, $0.to.minY) < ($1.to.minX, $1.to.minY) }
    let many = going.count > 3
    let little = going.allSatisfy { $0.from.near($0.to, 80) }
    let length = (many ? 0.42 : little ? 0.25 : 0.34) * config.stretch
    for (i, g) in going.enumerated() {
      if motion.at(g.w) == nil {
        // Give a slow app a fresh check when it is sent to the same tile again, but at most three times, so
        // that a window which keeps refusing is eventually judged.
        let times = resendCounts[g.id].map { $0.to == g.to ? $0.times + 1 : 1 } ?? 1
        resendCounts[g.id] = (g.to, times)
        if times <= 3 {
          frameBeforeWrite[g.id] = g.from
          if times > 1 { suspectedRefusals.remove(g.id) }
        }
      }
      if gliding, !g.from.near(g.to, 4) || motion.target(g.w) != nil {
        motion.go(g.w, from: g.from, to: g.to, length: length, delay: many ? Double(min(i, 8)) * 0.02 : 0) {
          self.landed(g.id, g.to, $0)
          // Recompute the marks once the last window lands.
          if !self.motion.moving || self.actualFrames[g.id] != nil {
            self.drawBorders()
          } else if let i = self.currentMarks.marks.firstIndex(where: { $0.id == g.id }) {
            self.currentMarks.marks[i].rect = g.to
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

  /// The workspace of the focused window, or else of the pointer.
  func currentTree() -> Tree? {
    let point = focusedID().flatMap { wins[$0] }.flatMap(targetFrame)?.centre ?? NSScreen.pointer
    return (active.first { $0.screen.axFrame.contains(point) } ?? active.first)?.tree
  }

  var tilingHere: Bool { currentTree()?.enabled ?? true }
  /// nil when no known window has focus
  var focusedTiled: Bool? { focusedID().map { id in trees.values.contains { $0.contains(id) } } }

  // MARK: focus

  func focusedID() -> Int? { focusedWindow().flatMap { ids[$0] } }

  /// Cached until the end of the current run loop turn, since one event needs this several times.
  private func focusedWindow() -> Win? {
    if case .some(let known) = cachedFocus { return known }
    var w: Win?
    if let pid = NSWorkspace.shared.frontmostApplication?.processIdentifier,
      let el: AXUIElement = Win(el: AXUIElementCreateApplication(pid), pid: pid).get(kAXFocusedWindowAttribute)
    {
      w = Win(el: el, pid: pid)
    }
    cachedFocus = .some(w)
    DispatchQueue.main.async { self.cachedFocus = nil }
    return w
  }

  func focusChanged() {
    if config.menuBarTiled { onChange() }
    guard !paused, let id = focusedID(), let f = wins[id].flatMap(targetFrame) else { return }
    // Picking an open window from the Dock or Command-Tab completes a split.
    if splitting, !pickingForSplit, let s = pendingSplit, id != s.beside, !s.tree.contains(id) {
      userFloat.remove(id)
      refusedTile.remove(id)
      userTile.insert(id)
      schedule()
    }
    for tree in trees.values where tree.contains(id) { tree.focused = id }
    if id != lastAnnouncedFocus {
      lastAnnouncedFocus = id
      recent.removeAll { $0 == id }
      recent.insert(id, at: 0)
      learnNumber(id)
      onEvent("focus-changed", describe(id))
    }
    seen(id)
    drawBorders()
    guard let screen = NSScreen.holding(f), screen != lastScreen else { return }
    let first = lastScreen == nil
    lastScreen = screen
    onChange()
    if !first, !screen.frame.contains(NSEvent.mouseLocation), !unmanaged(screen) {
      CGWarpMouseCursorPosition(CGPoint(x: screen.axFrame.midX, y: screen.axFrame.midY))
    }
  }

  func activate(_ id: Int) {
    guard let w = wins[id] else { return }
    cachedFocus = nil
    AXUIElementPerformAction(w.el, kAXRaiseAction as CFString)
    AXUIElementSetAttributeValue(w.el, kAXMainAttribute as CFString, kCFBooleanTrue)
    // macOS may ignore NSRunningApplication.activate() from a background app.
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
      "apps too slow to answer: \(unresponsive.compactMap { NSRunningApplication(processIdentifier: $0)?.localizedName }.sorted())",
      "windows known: \(wins.count), floated for refusing their tile: \(refusedTile.compactMap { names[$0] }), apps observed: \(observers.count), Spaces with a tree: \(trees.count)",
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
        out.append("  \(names[id] ?? "?") \(tileFrames[id].map { "\($0)" } ?? "-")\(tree.focused == id ? " [focused]" : "")")
      }
    }
    return out.joined(separator: "\n") + "\n"
  }
}
