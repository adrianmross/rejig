import AppKit
import TileCore

/// The defaults, except the direction keys (see `keys`), are the config I use;
/// ~/.config/rejig/config.json overrides any key.
/// Commands and keys are plain words: "alt-shift-h", "move left".
struct Config: Decodable {
  var gaps = Gaps()
  /// Case-insensitive regex substrings of app names that float.
  var float = ["keepassxc", "messages", "cisco secure client", "authenticator", "facetime"]
  /// Bundle IDs that always tile, even when their windows don't look standard.
  var tile = ["com.mitchellh.ghostty"]
  /// Displays, by name, left entirely alone: no tiling, no borders (a capture tool's virtual display).
  var unmanagedDisplays: [String] = []
  /// Shell commands run once at launch.
  var startup: [String] = []
  var border = Border()
  /// A window that won't take its tile's size: "float" it, or "tile" it anyway at the size it keeps.
  var fixedSize = "float"
  /// Off keeps Rejig out of the menu bar: opening the app again brings its menu up.
  var menuBarShown = true
  /// Menu bar: "all" shows every display's workspace ("3|2*|5"), "focused" only
  /// the focused display's, "icon" just ▦. `menuBarIcon` puts ▦ before the numbers.
  var menuBar = "all"
  var menuBarIcon = false
  /// With `menuBarTiled`, the focused display's number is cut out of a filled square while its window is tiled.
  var menuBarTiled = false
  /// A window opened after launch: "float" leaves it at the size macOS restored, "tile" lays it out at once.
  var newWindows = "float"
  /// Moving or resizing a tiled window with the mouse: "float" takes it out of the layout as you left it,
  /// "adjust" keeps it tiled (a resize moves its neighbours, a drop onto another window swaps them).
  var drag = "float"
  /// Dragging a window to a screen edge or corner snaps it there. Off unless asked for: macOS has its
  /// own edge tiling, on by default, and the two would both act.
  var edgeSnap = false
  /// Snapping to a half again where the window already is goes on to two thirds, then a third.
  var cycle = true
  /// A snapped window dragged away takes back the size it had before.
  var restoreOnDrag = true
  /// The pointer goes with a window sent to another display.
  var cursorFollows = false
  /// A tap from the trackpad when a dragged window reaches a place it would snap to.
  var haptics = false
  /// Width kept clear for Stage Manager's strip of recent apps, while Stage Manager is on. 0 keeps none.
  var stageStrip: CGFloat = 0
  /// Look daily for a newer release and install it when Rejig next quits.
  var updates = true
  /// Glide windows to their places, tiled and floating, instead of jumping. Off too with macOS's Reduce Motion.
  var animate = true
  /// How fast they glide: "quick", "normal" or "slow".
  var pace = "normal"
  /// What a glide's length is multiplied by.
  var stretch: Double { ["quick": 0.65, "slow": 1.6][pace] ?? 1 }
  /// Tiled windows: "highlight" draws borders, "shadow" a glow round the focused one, "plain" nothing.
  var style = "highlight"
  /// The keys that open your launcher (Ferrocast, Raycast, Spotlight): pressed after `split`, to pick what
  /// fills the new half, and for `search` while `searchPanel` is off. Anything unparseable ("none") presses nothing.
  var launcher = "cmd-space"
  /// `search` opens Rejig's own panel. Off, it is left to the launcher; with no launcher either, its key is let go.
  var searchPanel = true
  /// What Spotlight finds of Rejig's: "commands", "windows" (their titles too, which are then names
  /// of files on this Mac until they close), or "off".
  var spotlight = "commands"
  /// Hear from Rex, the terminal, when it runs: its events are passed on, and a terminal that is blocked or
  /// done is marked in the menu bar.
  var rex = true
  /// Whether `search` has anything to open. Not a launcher on search's own key: that would press itself for ever.
  var searches: Bool {
    guard !searchPanel else { return true }
    guard let open = Hotkeys.parse(launcher) else { return false }
    return !modes.values.joined().contains { key, commands in
      commands.contains("search") && Hotkeys.parse(key).map { $0 == open } ?? false
    }
  }
  /// Keybinding preset: "macos" (Control-Option-arrows), "vim" (Option-h/j/k/l),
  /// "rex" (Control-Command throughout), or the name of a saved one.
  var keys = "macos"
  /// Presets saved from Settings: name -> a whole `modes` table.
  var presets: [String: Modes] = [:]
  typealias Modes = [String: [String: [String]]]

  /// Colours are "#RRGGBB". A width of 0 turns borders off.
  struct Border: Decodable, Equatable {
    var active = "#E1E3E4"
    var inactive = "#494D64"
    /// Outline the other tiled windows too, in `inactive`, not only the focused one.
    var others = false
    var width: CGFloat = 5

    init() {}
    private enum Key: String, CodingKey { case active, inactive, others, width }
    init(from decoder: Decoder) throws {
      let c = try decoder.container(keyedBy: Key.self)
      active = try c.decodeIfPresent(String.self, forKey: .active) ?? active
      inactive = try c.decodeIfPresent(String.self, forKey: .inactive) ?? inactive
      // a file from before this switch that chose their colour wants them drawn
      others = try c.decodeIfPresent(Bool.self, forKey: .others) ?? c.contains(.inactive)
      width = try c.decodeIfPresent(CGFloat.self, forKey: .width) ?? width
    }

    var activeColor: NSColor { Border.color(active) }
    var inactiveColor: NSColor { Border.color(inactive) }
    private static func color(_ hex: String) -> NSColor {
      let v = UInt32(hex.dropFirst(), radix: 16) ?? 0x808080
      return NSColor(
        srgbRed: CGFloat(v >> 16 & 0xFF) / 255, green: CGFloat(v >> 8 & 0xFF) / 255, blue: CGFloat(v & 0xFF) / 255,
        alpha: 1)
    }
  }
  /// key -> commands, per mode. An empty command list unbinds a default key.
  var modes = Config.defaultModes("macos")

  static let url = FileManager.default.homeDirectoryForCurrentUser
    .appendingPathComponent(".config/rejig/config.json")

  static func defaultModes(_ keys: String, _ saved: [String: Modes] = [:]) -> Modes {
    if let preset = saved[keys] { return preset }
    // Rex's shape (numbers, [ ], D) on Control-Command: bare Command would take those keys from every app
    let mod = keys == "rex" ? "cmd-ctrl" : "alt"
    var main: [String: [String]] = [
      "alt-ctrl-shift-f": ["fullscreen"],
      "alt-ctrl-f": ["layout floating tiling"],
      "alt-slash": ["layout tiles horizontal vertical"],
      "alt-comma": ["layout accordion horizontal vertical"],
      "alt-minus": ["resize smart -50"],
      "alt-equal": ["resize smart +50"],
      "alt-tab": ["workspace-back-and-forth"],
      "alt-shift-tab": ["move-workspace-to-monitor --wrap-around next"],
      "alt-shift-semicolon": ["mode service"],
      "alt-ctrl-t": ["tiling toggle"],
      "ctrl-alt-p": ["search"],
      "ctrl-alt-n": ["attend"],
      "\(mod)-leftSquareBracket": ["workspace prev"],
      "\(mod)-rightSquareBracket": ["workspace next"],
      "\(mod)-d": ["split right"],
      "\(mod)-shift-d": ["split down"],
    ]
    // the snap places on Control-Option letters; F and T are already taken here
    for (key, place) in [
      ("u", "top-left"), ("i", "top-right"), ("j", "bottom-left"), ("k", "bottom-right"), ("d", "left-third"),
      ("s", "center-third"), ("g", "right-third"), ("e", "left-two-thirds"), ("r", "right-two-thirds"),
      ("c", "center"), ("enter", "maximize"), ("backspace", "restore"),
    ] { main["ctrl-alt-\(key)"] = ["snap \(place)"] }
    main["ctrl-alt-cmd-right"] = ["move-to-display next"]
    main["ctrl-alt-cmd-left"] = ["move-to-display prev"]
    // halves on the arrows, where the preset leaves Control-Option-arrows free
    if keys != "macos" {
      main["ctrl-alt-shift-up"] = ["snap maximize-height"]
      for (key, place) in [("left", "left-half"), ("right", "right-half"), ("up", "top-half"), ("down", "bottom-half")] {
        main["ctrl-alt-\(key)"] = ["snap \(place)"]
      }
    }
    var service: [String: [String]] = [
      "esc": ["reload-config", "mode main"],
      "r": ["flatten-workspace-tree", "mode main"],
      "f": ["layout floating tiling", "mode main"],
      "backspace": ["close-all-windows-but-current", "mode main"],
    ]
    // Option-arrows belong to text editing, so the arrow preset adds Control
    for (key, dir) in [("h", "left"), ("j", "down"), ("k", "up"), ("l", "right")] {
      let (focus, move) =
        keys == "vim"
        ? ("alt-\(key)", "alt-shift-\(key)")
        : keys == "rex" ? ("cmd-ctrl-\(dir)", "cmd-ctrl-shift-\(dir)") : ("ctrl-alt-\(dir)", "ctrl-alt-shift-\(dir)")
      main[focus] = ["focus \(dir)"]
      main[move] = ["move \(dir)"]
      service[move] = ["join-with \(dir)", "mode main"]
    }
    for n in 1...9 {
      main["\(mod)-\(n)"] = ["workspace \(n)"]
      main["\(mod)-shift-\(n)"] = ["move-node-to-workspace \(n)"]
    }
    return ["main": main, "service": service]
  }

  init() {}

  private enum Key: String, CodingKey { case gaps, float, tile, startup, border, modes, fixedSize, showWorkspaces, keys, newWindows, highlight
    case style, menuBarShown, menuBar, menuBarIcon, menuBarTiled, launcher, searchPanel, spotlight, rex, presets, drag, animate, pace, unmanagedDisplays, edgeSnap, cycle, restoreOnDrag, cursorFollows, haptics, stageStrip, updates
  }

  init(from decoder: Decoder) throws {
    let c = try decoder.container(keyedBy: Key.self)
    border = try c.decodeIfPresent(Border.self, forKey: .border) ?? border
    if let g = try c.decodeIfPresent([String: CGFloat].self, forKey: .gaps) {
      gaps.inner = g["inner"] ?? gaps.inner
      gaps.top = g["top"] ?? gaps.top
      gaps.left = g["left"] ?? gaps.left
      gaps.bottom = g["bottom"] ?? gaps.bottom
      gaps.right = g["right"] ?? gaps.right
      gaps.accordion = g["accordion"] ?? gaps.accordion
    }
    fixedSize = try c.decodeIfPresent(String.self, forKey: .fixedSize) ?? fixedSize
    // older files: showWorkspaces and highlight were switches
    if try c.decodeIfPresent(Bool.self, forKey: .showWorkspaces) == false { menuBar = "icon" }
    if try c.decodeIfPresent(Bool.self, forKey: .highlight) == false { style = "plain" }
    menuBarShown = try c.decodeIfPresent(Bool.self, forKey: .menuBarShown) ?? menuBarShown
    menuBar = try c.decodeIfPresent(String.self, forKey: .menuBar) ?? menuBar
    menuBarIcon = try c.decodeIfPresent(Bool.self, forKey: .menuBarIcon) ?? menuBarIcon
    menuBarTiled = try c.decodeIfPresent(Bool.self, forKey: .menuBarTiled) ?? menuBarTiled
    style = try c.decodeIfPresent(String.self, forKey: .style) ?? style
    drag = try c.decodeIfPresent(String.self, forKey: .drag) ?? drag
    animate = try c.decodeIfPresent(Bool.self, forKey: .animate) ?? animate
    pace = try c.decodeIfPresent(String.self, forKey: .pace) ?? pace
    edgeSnap = try c.decodeIfPresent(Bool.self, forKey: .edgeSnap) ?? edgeSnap
    cycle = try c.decodeIfPresent(Bool.self, forKey: .cycle) ?? cycle
    restoreOnDrag = try c.decodeIfPresent(Bool.self, forKey: .restoreOnDrag) ?? restoreOnDrag
    cursorFollows = try c.decodeIfPresent(Bool.self, forKey: .cursorFollows) ?? cursorFollows
    haptics = try c.decodeIfPresent(Bool.self, forKey: .haptics) ?? haptics
    stageStrip = try c.decodeIfPresent(CGFloat.self, forKey: .stageStrip) ?? stageStrip
    updates = try c.decodeIfPresent(Bool.self, forKey: .updates) ?? updates
    launcher = try c.decodeIfPresent(String.self, forKey: .launcher) ?? launcher
    searchPanel = try c.decodeIfPresent(Bool.self, forKey: .searchPanel) ?? searchPanel
    spotlight = try c.decodeIfPresent(String.self, forKey: .spotlight) ?? spotlight
    rex = try c.decodeIfPresent(Bool.self, forKey: .rex) ?? rex
    presets = try c.decodeIfPresent([String: Modes].self, forKey: .presets) ?? presets
    float = try c.decodeIfPresent([String].self, forKey: .float) ?? float
    tile = try c.decodeIfPresent([String].self, forKey: .tile) ?? tile
    startup = try c.decodeIfPresent([String].self, forKey: .startup) ?? startup
    unmanagedDisplays = try c.decodeIfPresent([String].self, forKey: .unmanagedDisplays) ?? unmanagedDisplays
    keys = try c.decodeIfPresent(String.self, forKey: .keys) ?? keys
    newWindows = try c.decodeIfPresent(String.self, forKey: .newWindows) ?? newWindows
    modes = Config.defaultModes(keys, presets)
    // per-mode merge: a file that rebinds one key keeps the rest
    for (mode, keys) in try c.decodeIfPresent([String: [String: [String]]].self, forKey: .modes) ?? [:] {
      modes[mode, default: [:]].merge(keys) { $1 }
    }
  }

  /// Changes the file's JSON in place, keeping whatever else is in it. False, and
  /// nothing written, when the file exists but doesn't parse: it is the user's to fix. False too when it can't be written.
  static func edit(_ change: (inout [String: Any]) -> Void) -> Bool {
    var json: [String: Any] = [:]
    if let data = try? Data(contentsOf: url) {
      guard let old = try? JSONSerialization.jsonObject(with: data, options: .json5Allowed) as? [String: Any]
      else { return false }
      json = old
      // rewriting drops comments: keep the hand-written copy beside it
      if String(decoding: data, as: UTF8.self).contains("//") || String(decoding: data, as: UTF8.self).contains("/*") {
        try? data.write(to: url.deletingPathExtension().appendingPathExtension("bak.json"))
      }
    }
    change(&json)
    try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
    // in place, not swapped for a new file: people keep this one as a link into their dotfiles
    return (try? JSONSerialization.data(withJSONObject: json, options: [.prettyPrinted, .sortedKeys]).write(to: url)) != nil
  }

  /// JSON5: comments, trailing commas and unquoted keys are fine; plain JSON still reads.
  static func decode(_ data: Data) throws -> Config {
    let decoder = JSONDecoder()
    decoder.allowsJSON5 = true
    return try decoder.decode(Config.self, from: data)
  }

  /// A missing file means defaults. A broken file also means defaults, plus the error to show.
  static func load() -> (Config, String?) {
    guard let data = try? Data(contentsOf: url) else { return (Config(), nil) }
    do { return (try decode(data), nil) } catch {
      return (Config(), "\(url.path): \(error)")
    }
  }
}
