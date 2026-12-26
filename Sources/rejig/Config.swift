import AppKit
import TileCore

/// The defaults, except the direction keys (see `keys`), are the config I use;
/// ~/.config/rejig/config.json overrides any key.
/// Commands and keys are plain words: "alt-shift-h", "move left".
struct Config: Decodable {
  var gaps = Gaps()
  /// Gaps of a display's own, by part of its name ("built-in", "DELL"): whatever it doesn't say is as in `gaps`.
  var displayGaps: [String: [String: CGFloat]] = [:]
  /// Case-insensitive regex substrings of app names that float.
  var float = ["keepassxc", "messages", "cisco secure client", "authenticator", "facetime"]
  /// Case-insensitive regex substrings of window titles: such a window floats, whatever its app.
  var floatTitles: [String] = []
  /// The apps a workspace is for, by bundle ID or name: going there opens those not running, and `open` opens them there.
  var workspaces: [String: [String]] = [:]
  /// How another workspace comes: macOS's own "slide", a "short" one, or "instant", with none.
  var switching = "slide"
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
  private static let sides: [(name: String, side: WritableKeyPath<Gaps, CGFloat>)] = [
    ("inner", \.inner), ("top", \.top), ("left", \.left), ("bottom", \.bottom), ("right", \.right), ("accordion", \.accordion),
    ("solo", \.solo),
  ]

  /// The gaps on a display, by its name. Where several entries fit, the longest says most precisely which is meant.
  func gaps(on display: String) -> Gaps {
    var out = gaps
    let own = displayGaps.filter { display.range(of: $0.key, options: .caseInsensitive) != nil }
      .max { ($0.key.count, $0.key) < ($1.key.count, $1.key) }
    for (name, side) in Config.sides { if let v = own?.value[name] { out[keyPath: side] = v } }
    return out
  }

  /// The workspace an app is for; the lowest, if it is listed for several.
  func home(of names: [String]) -> Int? {
    workspaces.filter { $0.value.contains { app in names.contains { $0.caseInsensitiveCompare(app) == .orderedSame } } }
      .compactMap { Int($0.key) }.min()
  }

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
  /// What in the file could not be used, each left at its default: for the menu to say.
  var complaints: [String] = []
  /// key -> commands, per mode. An empty command list unbinds a default key.
  var modes = Config.defaultModes("macos")

  static let url = FileManager.default.homeDirectoryForCurrentUser
    .appendingPathComponent(".config/rejig/config.json")

  /// Keys that type something a program or a shell needs, on the keyboard in use, are left to it: on a German one
  /// Option-5 to Option-9 are [ ] | { }. Their commands go to the same key with Control as well, all nine
  /// workspaces together, or stay put where that is taken.
  static func clear(_ table: [String: [String]], _ types: (String) -> Bool) -> [String: [String]] {
    var out = table
    let digits = (1...9).map(String.init)
    for (mods, to) in [("alt", "ctrl-alt"), ("alt-shift", "ctrl-alt-shift")] {
      let mine = table.keys.filter { $0.hasPrefix("\(mods)-") && !$0.dropFirst(mods.count + 1).contains("-") }
      let wanted = mine.filter(types)
      let row = wanted.contains { digits.contains(String($0.dropFirst(mods.count + 1))) }
      for key in mine.sorted() {
        let last = String(key.dropFirst(mods.count + 1)), new = "\(to)-\(last)"
        guard wanted.contains(key) || row && digits.contains(last), let command = out[key] else { continue }
        // the same keys may be written with the modifiers in another order
        guard !table.keys.contains(where: { Hotkeys.same($0, new) }) else { continue }
        out[key] = nil
        out[new] = command
      }
    }
    return out
  }

  static func defaultModes(_ keys: String, _ saved: [String: Modes] = [:], types: (String) -> Bool = Hotkeys.types) -> Modes {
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
      "b": ["balance", "mode main"],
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
    return ["main": Config.clear(main, types), "service": service]
  }

  init() {}

  private enum Key: String, CodingKey, CaseIterable { case gaps, displayGaps, float, floatTitles, tile, workspaces, switching, startup, border, modes, fixedSize, showWorkspaces, keys, newWindows, highlight
    case style, menuBarShown, menuBar, menuBarIcon, menuBarTiled, launcher, searchPanel, spotlight, rex, presets, drag, animate, pace, unmanagedDisplays, edgeSnap, cycle, restoreOnDrag, cursorFollows, haptics, stageStrip, updates
  }

  /// Any name at all, to see which the file has.
  private struct Name: CodingKey {
    let stringValue: String
    var intValue: Int? { nil }
    init(stringValue: String) { self.stringValue = stringValue }
    init?(intValue _: Int) { nil }
  }

  /// One mistake costs one setting: whatever can't be read keeps its default and is complained of.
  init(from decoder: Decoder) throws {
    let c = try decoder.container(keyedBy: Key.self)
    var wrong: [String] = []
    func take<T: Decodable>(_ key: Key, _ into: inout T) {
      do { if let v = try c.decodeIfPresent(T.self, forKey: key) { into = v } } catch { wrong.append("\(key.stringValue) is not written as it should be") }
    }
    func take(_ key: Key, _ into: inout String, oneOf all: [String]) {
      var v = into
      take(key, &v)
      if all.contains(v) { into = v } else { wrong.append("\(key.stringValue) is \"\(v)\", which is none of \(all.joined(separator: ", "))") }
    }
    let known = Set(Key.allCases.map(\.stringValue) + ["$schema"])
    for name in try decoder.container(keyedBy: Name.self).allKeys.map(\.stringValue).sorted() where !known.contains(name) {
      wrong.append("there is no setting called \(name)")
    }
    take(.border, &border)
    for (name, colour) in [("active", border.active), ("inactive", border.inactive)]
    where colour.range(of: "^#[0-9A-Fa-f]{6}$", options: .regularExpression) == nil {
      wrong.append("border.\(name) is \"\(colour)\", which is not a colour like #E1E3E4")
    }
    var g: [String: CGFloat] = [:]
    take(.gaps, &g)
    for (name, side) in Config.sides { if let v = g.removeValue(forKey: name) { gaps[keyPath: side] = v } }
    for name in g.keys.sorted() { wrong.append("there is no gap called \(name)") }
    take(.displayGaps, &displayGaps)
    for (display, own) in displayGaps.sorted(by: { $0.key < $1.key }) {
      for name in own.keys.sorted() where !Config.sides.contains(where: { $0.name == name }) {
        wrong.append("displayGaps for \(display): there is no gap called \(name)")
      }
    }
    if gaps.solo < 0 || displayGaps.values.contains(where: { ($0["solo"] ?? 0) < 0 }) { wrong.append("solo is a width, so it can't be less than 0") }
    take(.workspaces, &workspaces)
    for n in workspaces.keys.sorted() where Int(n).map({ $0 > 0 }) != true { wrong.append("workspaces has \"\(n)\", which is not a workspace's number") }
    take(.switching, &switching, oneOf: ["slide", "short", "instant"])
    // older files: showWorkspaces and highlight were switches
    var (numbers, highlight) = (true, true)
    take(.showWorkspaces, &numbers)
    take(.highlight, &highlight)
    if !numbers { menuBar = "icon" }
    if !highlight { style = "plain" }
    take(.fixedSize, &fixedSize, oneOf: ["float", "tile"])
    take(.menuBar, &menuBar, oneOf: ["all", "focused", "icon"])
    take(.style, &style, oneOf: ["highlight", "shadow", "plain"])
    take(.drag, &drag, oneOf: ["float", "adjust"])
    take(.pace, &pace, oneOf: ["quick", "normal", "slow"])
    take(.spotlight, &spotlight, oneOf: ["commands", "windows", "off"])
    take(.newWindows, &newWindows, oneOf: ["float", "tile"])
    take(.menuBarShown, &menuBarShown)
    take(.menuBarIcon, &menuBarIcon)
    take(.menuBarTiled, &menuBarTiled)
    take(.animate, &animate)
    take(.edgeSnap, &edgeSnap)
    take(.cycle, &cycle)
    take(.restoreOnDrag, &restoreOnDrag)
    take(.cursorFollows, &cursorFollows)
    take(.haptics, &haptics)
    take(.stageStrip, &stageStrip)
    take(.updates, &updates)
    take(.launcher, &launcher)
    take(.searchPanel, &searchPanel)
    take(.rex, &rex)
    take(.presets, &presets)
    take(.float, &float)
    take(.floatTitles, &floatTitles)
    take(.tile, &tile)
    take(.startup, &startup)
    take(.unmanagedDisplays, &unmanagedDisplays)
    for rule in floatTitles where (try? NSRegularExpression(pattern: rule)) == nil { wrong.append("floatTitles has \"\(rule)\", which is not a pattern") }
    for rule in float where (try? NSRegularExpression(pattern: rule)) == nil { wrong.append("float has \"\(rule)\", which is not a pattern") }
    take(.keys, &keys)
    if !["macos", "vim", "rex"].contains(keys), presets[keys] == nil {
      wrong.append("keys is \"\(keys)\", which is no preset")
      keys = "macos"
    }
    modes = Config.defaultModes(keys, presets)
    // per-mode merge: a file that rebinds one key keeps the rest
    var own: Modes = [:]
    take(.modes, &own)
    for (mode, keys) in own { modes[mode, default: [:]].merge(keys) { $1 } }
    for (_, keys) in own.sorted(by: { $0.key < $1.key }) {
      for (key, commands) in keys.sorted(by: { $0.key < $1.key }) {
        for command in commands {
          if let why = Grammar.fault(command) {
            wrong.append("\(key) runs \"\(command)\": \(why)")
          } else if command.hasPrefix("mode "), let to = command.split(separator: " ").last.map(String.init), to != "main", modes[to] == nil {
            wrong.append("\(key) runs \"\(command)\", but there is no such mode")
          }
        }
      }
    }
    complaints = wrong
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

  private static let good = "lastGoodConfig"

  /// A missing file means defaults. One that can't be read at all, a comma or a bracket short, leaves things as they
  /// were when it last could be. The second part is what to tell the user.
  static func load() -> (Config, [String]) {
    guard let data = try? Data(contentsOf: url) else { return (Config(), []) }
    let kept = UserDefaults.standard.data(forKey: good)
    do {
      let c = try decode(data)
      if data != kept { UserDefaults.standard.set(data, forKey: good) }
      return (c, c.complaints.map { "config.json: \($0)" })
    } catch {
      let last = kept.flatMap { try? decode($0) }
      return (last ?? Config(), ["config.json can't be read, so \(last == nil ? "the defaults" : "your last good settings") are in use. \(reason(error))"])
    }
  }

  /// Where the reader gave up, in its words: "Unexpected character '}' around line 4, column 3."
  static func reason(_ error: Error) -> String {
    guard case DecodingError.dataCorrupted(let at) = error else { return "It should be one object, in braces." }
    return (at.underlyingError as NSError?)?.userInfo[NSDebugDescriptionErrorKey] as? String ?? at.debugDescription
  }
}
