import AppKit
import TileCore

let manager = Manager()

/// Owns the window state and keeps it in line with the screen. Main thread only, driven entirely by events:
/// hotkeys, Accessibility notifications and workspace notifications.
final class Manager {
  /// What an app last reported about a window.
  typealias Seen = (id: Int, frame: CGRect, fullscreen: Bool, resizable: Bool, standard: Bool)

  let spaces = Spaces()
  let agentScreen = AgentScreen()
  let hotkeys = Hotkeys()
  let motion = Motion()
  let borders = Borders()
  let footprint = Footprint()

  var config = Config()
  var problems: [String] = []
  var started = false
  let launchTime = Date()
  var mode = "main"
  var paused = false {
    didSet {
      needsFullRefresh = true
      bind()
      schedule()
    }
  }
  var recording = false  // Settings is waiting for a key press
  // While the screen is locked, Accessibility lists windows but not their frames, so nothing can be laid out.
  var locked = (CGSessionCopyCurrentDictionary() as? [String: Any])?["CGSSessionScreenIsLocked"] as? Bool == true

  // MARK: hooks for the rest of the app

  var onChange: () -> Void = {}
  var openSettings: (String) -> Void = { _ in }  // takes a tab name
  var openSearch: (String) -> Void = { _ in }  // takes the initial query
  var onShortcutMissing: () -> Void = {}
  var onRun: (String) -> Void = { _ in }
  var intercept: (String) -> Bool = { _ in false }  // lets the welcome claim a command
  var onSplit: (() -> Void)?  // replaces the launcher while practising
  /// Events for `rejig events`. The payload is only evaluated when someone is subscribed.
  var onEvent: (String, @autoclosure () -> [String: Any]) -> Void = { _, _ in }
  /// True while the welcome's practice windows are up. Our own app is then managed like any other.
  var practising = false {
    didSet {
      if !practising { ids.keys.filter { $0.pid == getpid() }.forEach(forget) }
      cache[getpid()] = nil
      needsFullRefresh = true
      schedule()
    }
  }

  // MARK: windows

  var lastID = 0
  var ids: [Win: Int] = [:]
  var wins: [Int: Win] = [:]
  var names: [Int: String] = [:]
  var numbers: [Int: CGWindowID] = [:]
  var desktop: [Int: Int] = [:]  // last known desktop of each window
  var visibleFrames: [Int: CGRect] = [:]  // every window on the visible Spaces, tiled or not
  var createdWindows = Set<Win>()  // not yet identified
  var newlyOpened: [Int] = []  // announced at the end of the reconcile
  var numberRetries = 0
  /// Closed windows stay in the layout until the next reconcile, because a closed tab hands its tile to the
  /// next one.
  var closedWindows: [Int: Standing] = [:]

  // MARK: apps

  var observers: [pid_t: AXObserver] = [:]
  var cache: [pid_t: [Seen]] = [:]  // only apps that raised an event are asked again
  var spacesAtLastQuery: [pid_t: Set<Int>] = [:]  // Spaces visible when each app was last queried
  var launchedApps = Set<pid_t>()  // apps started after Rejig
  // Apps too slow to query on the main thread. They are polled in the background and left out of the layout.
  var unresponsive = Set<pid_t>()
  var probing = Set<pid_t>()
  var appMs: [String: Double] = [:]

  // MARK: reconciling

  var pending = false
  var needsFullRefresh = true
  var dirtyApps = Set<pid_t>()
  var lastServerWindows: [pid_t: Set<CGWindowID>] = [:]  // from the window server, at the last reconcile
  var lastVisibleSpaces = Set<Int>()
  var reconcileDeferred = false
  var stats = (count: 0, lastMs: 0.0, maxMs: 0.0)

  // MARK: what floats

  var userFloat = Set<Int>()
  var userTile = Set<Int>()
  var refusedTile = Set<Int>()  // won't take their tile's size, so floated
  var floatRuleCache: [String: Bool] = [:]  // app name -> matches a float rule
  var matchesTitleRule: [Int: Bool] = [:]  // matches a title rule, judged by its first title

  // MARK: the layout

  var trees: [Int: Tree] = [:]  // by Space id
  var active: [(screen: NSScreen, tree: Tree)] = []
  var tileFrames: [Int: CGRect] = [:]
  var actualFrames: [Int: CGRect] = [:]  // frames of windows that aren't where their tile is
  var lastLayout = Date.distantPast
  let windowManager = UserDefaults(suiteName: "com.apple.WindowManager")  // Stage Manager settings

  static let placeholder = -1  // stands in for the window a split is waiting for
  // Set by `split`: the next window to open or be picked goes beside this one.
  var pendingSplit: (beside: Int, tree: Tree, axis: Orientation, at: Date)?
  var splitting: Bool { pendingSplit.map { Date().timeIntervalSince($0.at) < 30 } ?? false }
  var pickingForSplit = false

  // MARK: checking that windows took their frames

  var pendingWrites: [Int: CGRect] = [:]  // frames to verify
  var suspectedRefusals = Set<Int>()  // had the wrong size once, checked again before floating
  var frameBeforeWrite: [Int: CGRect] = [:]
  var resendCounts: [Int: (to: CGRect, times: Int)] = [:]
  var repositioned = Set<Int>()
  var madeRoomFor: [Int: Int] = [:]  // window -> window count when the layout last made room for it
  var fixedSizeFrames: [Int: (asked: CGRect, got: CGRect)] = [:]

  // MARK: focus and its mark

  var recent: [Int] = []  // most recently focused first
  var cachedFocus: Win??  // cached for the current event only
  var lastAnnouncedFocus: Int?
  var lastScreen: NSScreen?  // the display with keyboard focus
  // The last regular app in front, ignoring menu bar apps.
  var lastApp = NSWorkspace.shared.frontmostApplication.flatMap { $0.activationPolicy == .regular ? $0.processIdentifier : nil }
  var focusedMark: CGRect?
  var focusedMarkID: Int?
  var currentMarks: (marks: [Borders.Mark], covers: [CGRect]) = ([], [])
  var sweepRect: CGRect?  // area covered by the focused window's glide
  var redrawQueued = false
  var dimmedForClick = false
  var closingID: Int?
  var closingSince = Date.distantPast

  // MARK: dragging and snapping

  var dragged = false
  var draggedID: Int?
  var grabbedMidGlide: (w: Win, at: CGRect)?  // a window grabbed mid-glide, and where it was put
  var adoptDrag = false
  var focusFollowsDrop = false
  var snapTarget: String?  // place a drag would snap to if released now
  var snapFrames: [Int: CGRect] = [:]
  var frameBeforeSnap: [Int: CGRect] = [:]  // for "snap restore"

  // MARK: held windows and the agent screen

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
  var agentTiling = false  // also tile the agent screen
  var parked: [Int: CGRect] = [:]  // windows on the agent screen -> their frame before

  // MARK: notices

  var notices = Notices()
  var rexTitles: (at: Date, of: [Int: String]) = (.distantPast, [:])

  // MARK: remembered across restarts

  lazy var remembered = Memory.load()
  var lastSavedMemory = Memory()
  var saveScheduled = false
  var pendingRestores: [(tree: Tree, shape: Shape, windows: [Int], met: Int, until: Date)] = []
  /// Windows that were floating when Rejig last ran, as window number -> pid. The pid guards against reused
  /// numbers.
  var savedFloats: [Int: Int] = {
    let saved = UserDefaults.standard.dictionary(forKey: "floating") as? [String: Int] ?? [:]
    var out: [Int: Int] = [:]
    for w in ServerWindow.list() where saved["\(w.number)"] == Int(w.pid) { out[Int(w.number)] = Int(w.pid) }
    return out
  }()
  var savedFloating: [String: Int] = [:]
  var recentlyClosedTiles: [pid_t: [Date]] = [:]
  var tilesToRestore: [String: Int] = [:]  // bundle ID -> tiles to give back when the app relaunches

  func start() {
    guard !started else { return }
    started = true
    lastVisibleSpaces = Set(spaces.shown.values)
    motion.onStep = { [unowned self] in self.stepped() }
    AXUIElementSetMessagingTimeout(AXUIElementCreateSystemWide(), 0.25)  // don't let a hung app block us
    observeSystem()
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

  /// Coalesces a burst of events into one reconcile.
  func schedule() {
    guard started, !pending else { return }
    pending = true
    DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) {
      self.pending = false
      self.reconcile()
    }
  }

  /// Apps don't always report a closed window. The window server's list drops it when its fade ends, so check
  /// a few times around then.
  func reconcileSoon() {
    for wait in [0.2, 0.35, 0.5, 0.7, 1.55] { DispatchQueue.main.asyncAfter(deadline: .now() + wait) { self.schedule() } }
  }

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
