import AppKit
import TileCore

/// Keys in ~/.config/rejig/config.json override these defaults.
struct Config: Decodable {
  var gaps = Gaps()
  /// Per-display gaps, keyed by part of the display's name ("built-in", "DELL"). Missing values come from
  /// `gaps`.
  var displayGaps: [String: [String: CGFloat]] = [:]
  /// App names, as case-insensitive regexes.
  var float = ["keepassxc", "messages", "cisco secure client", "authenticator", "facetime"]
  var floatTitles: [String] = []
  /// Workspace number -> apps (bundle ID or name). They are opened on arrival, and `open` launches them
  /// there.
  var workspaces: [String: [String]] = [:]
  /// Commands for windows as they open.
  var rules: [Rule] = []
  /// "slide" (macOS's own), "short" or "instant"
  var switching = "slide"
  /// Bundle IDs that always tile, even if their windows look nonstandard.
  var tile = ["com.mitchellh.ghostty"]
  /// Names of displays to ignore, such as a capture tool's virtual display.
  var unmanagedDisplays: [String] = []
  var startup: [String] = []
  var border = Border()
  /// Windows that refuse their tile's size: "float", or "tile" at the size they keep.
  var fixedSize = "float"
  var menuBarShown = true
  /// "all" shows every display's workspace ("3|2*|5"), "focused" only the current one, "icon" just the icon.
  /// `menuBarIcon` adds the icon to the numbers.
  var menuBar = "all"
  var menuBarIcon = false
  var menuBarTiled = false
  var newWindows = "float"
  /// Dragging or resizing a tiled window: "float" takes it out of the layout, "adjust" resizes neighbours and
  /// swaps on drop.
  var drag = "float"
  /// Snap windows dragged to a screen edge. Off by default because macOS does this too.
  var edgeSnap = false
  /// Repeating a half cycles through two thirds and a third.
  var cycle = true
  var restoreOnDrag = true
  var cursorFollows = false
  var haptics = false
  /// Width reserved for Stage Manager's strip while it is on.
  var stageStrip: CGFloat = 0
  var updates = true
  /// Also off when Reduce Motion is on.
  var animate = true
  /// "quick", "normal" or "slow"
  var pace = "normal"
  /// Duration multiplier for `pace`.
  var stretch: Double { ["quick": 0.65, "slow": 1.6][pace] ?? 1 }
  /// Tiled windows: "highlight" (borders), "shadow" (glow around the focused one) or "plain".
  var style = "highlight"
  /// Shortcut of the user's launcher. Pressed after `split`, and for `search` when `searchPanel` is off.
  /// "none" disables it.
  var launcher = "cmd-space"
  /// Use Rejig's own search panel. If this is off and there is no launcher, the search key is released.
  var searchPanel = true
  /// What to list in Spotlight: "commands", "windows" (which writes window titles to disk as file names) or
  /// "off".
  var spotlight = "commands"
  var rex = true
  private static let sides: [(name: String, side: WritableKeyPath<Gaps, CGFloat>)] = [
    ("inner", \.inner), ("top", \.top), ("left", \.left), ("bottom", \.bottom), ("right", \.right), ("accordion", \.accordion),
    ("solo", \.solo),
  ]

  /// The longest matching entry in `displayGaps` wins.
  func gaps(on display: String) -> Gaps {
    var out = gaps
    let own = displayGaps.filter { display.range(of: $0.key, options: .caseInsensitive) != nil }
      .max { ($0.key.count, $0.key) < ($1.key.count, $1.key) }
    for (name, side) in Config.sides { if let v = own?.value[name] { out[keyPath: side] = v } }
    return out
  }

  /// The lowest workspace that lists an app.
  func home(of names: [String]) -> Int? {
    workspaces.filter { $0.value.contains { app in names.contains { $0.caseInsensitiveCompare(app) == .orderedSame } } }
      .compactMap { Int($0.key) }.min()
  }

  /// False if the launcher uses the same key as search, which would loop.
  var searches: Bool {
    guard !searchPanel else { return true }
    guard let open = Hotkeys.parse(launcher) else { return false }
    return !modes.values.joined().contains { key, commands in
      commands.contains("search") && Hotkeys.parse(key).map { $0 == open } ?? false
    }
  }
  /// Preset: "macos" (Control-Option-arrows), "vim" (Option-HJKL), "rex" (Control-Command) or a saved one.
  var keys = "macos"
  var presets: [String: Modes] = [:]
  typealias Modes = [String: [String: [String]]]

  /// Colours are "#RRGGBB". Width 0 turns borders off.
  struct Border: Decodable, Equatable {
    var active = "#E1E3E4"
    var inactive = "#494D64"
    var others = false
    var width: CGFloat = 5
    /// Keep marking a window while it moves.
    var moving = false

    init() {}
    private enum Key: String, CodingKey { case active, inactive, others, width, moving }
    init(from decoder: Decoder) throws {
      let c = try decoder.container(keyedBy: Key.self)
      active = try c.decodeIfPresent(String.self, forKey: .active) ?? active
      inactive = try c.decodeIfPresent(String.self, forKey: .inactive) ?? inactive
      // Older configs set `inactive` before `others` existed.
      others = try c.decodeIfPresent(Bool.self, forKey: .others) ?? c.contains(.inactive)
      width = try c.decodeIfPresent(CGFloat.self, forKey: .width) ?? width
      moving = try c.decodeIfPresent(Bool.self, forKey: .moving) ?? moving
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

  struct Rule: Decodable {
    /// Name or bundle ID.
    var app: String?
    /// Case-insensitive regex.
    var title: String?
    var run: [String] = []
    var fault: String?

    private enum Key: String, CodingKey { case app, title, run }
    init(from decoder: Decoder) throws {
      let c = try decoder.container(keyedBy: Key.self)
      app = try c.decodeIfPresent(String.self, forKey: .app)
      title = try c.decodeIfPresent(String.self, forKey: .title)
      run = try c.decodeIfPresent([String].self, forKey: .run) ?? []
      let names = try decoder.container(keyedBy: Name.self).allKeys.map(\.stringValue).sorted()
      if let stray = names.first(where: { Key(stringValue: $0) == nil }) {
        fault = "it has \"\(stray)\", and a rule has app, title and run"
      } else if app == nil, title == nil {
        fault = "it needs an app or a title"
      } else if let title, (try? NSRegularExpression(pattern: title)) == nil {
        fault = "\"\(title)\" is not a pattern"
      } else if run.isEmpty {
        fault = "it has nothing to run"
      } else {
        // The window is added when the rule runs.
        fault = run.lazy.compactMap { command in Grammar.fault("\(command) --window-id 1").map { "\"\(command)\": \($0)" } }.first
      }
    }

    func fits(_ names: [String]) -> Bool {
      app.map { app in names.contains { $0.caseInsensitiveCompare(app) == .orderedSame } } ?? true
    }

    func fits(_ names: [String], _ named: String) -> Bool {
      fits(names) && title.map { named.range(of: $0, options: [.regularExpression, .caseInsensitive]) != nil } ?? true
    }
  }
  var complaints: [String] = []
  /// mode -> key -> commands. An empty list unbinds a default key.
  var modes = Config.defaultModes("macos")

  static let url = FileManager.default.homeDirectoryForCurrentUser
    .appendingPathComponent(".config/rejig/config.json")

  /// Moves default keys that would type a character needed for code, such as Option-5 for [ on a German
  /// keyboard. They get Control added unless that is taken. The nine workspace keys move together.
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
        // Modifiers can be written in any order.
        guard !table.keys.contains(where: { Hotkeys.same($0, new) }) else { continue }
        out[key] = nil
        out[new] = command
      }
    }
    return out
  }

  static func defaultModes(_ keys: String, _ saved: [String: Modes] = [:], types: (String) -> Bool = Hotkeys.types) -> Modes {
    if let preset = saved[keys] { return preset }
    // Control-Command, because plain Command would shadow every app's shortcuts.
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
    // F and T already have a Control-Option binding.
    for (key, place) in [
      ("u", "top-left"), ("i", "top-right"), ("j", "bottom-left"), ("k", "bottom-right"), ("d", "left-third"),
      ("s", "center-third"), ("g", "right-third"), ("e", "left-two-thirds"), ("r", "right-two-thirds"),
      ("c", "center"), ("enter", "maximize"), ("backspace", "restore"),
    ] { main["ctrl-alt-\(key)"] = ["snap \(place)"] }
    main["ctrl-alt-cmd-right"] = ["move-to-display next"]
    main["ctrl-alt-cmd-left"] = ["move-to-display prev"]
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
    // Option-arrows are for text editing, so the arrow preset adds Control.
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

  private enum Key: String, CodingKey, CaseIterable { case gaps, displayGaps, float, floatTitles, tile, workspaces, rules, switching, startup, border, modes, fixedSize, showWorkspaces, keys, newWindows, highlight
    case style, menuBarShown, menuBar, menuBarIcon, menuBarTiled, launcher, searchPanel, spotlight, rex, presets, drag, animate, pace, unmanagedDisplays, edgeSnap, cycle, restoreOnDrag, cursorFollows, haptics, stageStrip, updates
  }

  /// Accepts any key, to detect unknown ones.
  private struct Name: CodingKey {
    let stringValue: String
    var intValue: Int? { nil }
    init(stringValue: String) { self.stringValue = stringValue }
    init?(intValue _: Int) { nil }
  }

  /// Invalid values keep their default and are reported in `complaints`.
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
    take(.rules, &rules)
    for (i, rule) in rules.enumerated() { if let fault = rule.fault { wrong.append("rule \(i + 1) is left out: \(fault)") } }
    rules.removeAll { $0.fault != nil }
    take(.switching, &switching, oneOf: ["slide", "short", "instant"])
    // Used by older config files.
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
    // Merged per mode, so rebinding one key keeps the rest.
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

  static func edit(_ change: (inout [String: Any]) -> Void) -> Bool {
    var json: [String: Any] = [:]
    if let data = try? Data(contentsOf: url) {
      guard let old = try? JSONSerialization.jsonObject(with: data, options: .json5Allowed) as? [String: Any]
      else { return false }
      json = old
      // Rewriting drops comments, so back up the original.
      if String(decoding: data, as: UTF8.self).contains("//") || String(decoding: data, as: UTF8.self).contains("/*") {
        try? data.write(to: url.deletingPathExtension().appendingPathExtension("bak.json"))
      }
    }
    change(&json)
    try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
    // Written in place because the file is often a symlink into a dotfiles repo.
    return (try? JSONSerialization.data(withJSONObject: json, options: [.prettyPrinted, .sortedKeys]).write(to: url)) != nil
  }

  /// Accepts JSON5.
  static func decode(_ data: Data) throws -> Config {
    let decoder = JSONDecoder()
    decoder.allowsJSON5 = true
    return try decoder.decode(Config.self, from: data)
  }

  private static let good = "lastGoodConfig"

  /// Falls back to the last config that parsed. Also returns messages for the user.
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

  /// The parser's message, such as "Unexpected character '}' around line 4, column 3."
  static func reason(_ error: Error) -> String {
    guard case DecodingError.dataCorrupted(let at) = error else { return "It should be one object, in braces." }
    return (at.underlyingError as NSError?)?.userInfo[NSDebugDescriptionErrorKey] as? String ?? at.debugDescription
  }
}
