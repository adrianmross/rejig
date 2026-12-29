import AppKit
import TileCore

func category(_ cmds: [String]) -> String {
  switch cmds[0].split(separator: " ").first.map(String.init) ?? "" {
  case "focus", "stack", "search": return "Focus"
  case "open": return "Apps"
  case "move", "move-to-display": return "Move"
  case "snap": return "Snap"
  case "split", "join-with": return "Split"
  case "workspace", "workspace-back-and-forth", "move-node-to-workspace", "move-workspace-to-monitor":
    return "Workspaces"
  default: return "Layout"
  }
}

extension Config {
  /// Commands without a default key.
  static let unbound =
    [
      "almost-maximize", "maximize-height", "maximize-width", "reasonable-size", "left-half", "right-half", "top-half",
      "bottom-half", "first-fourth", "second-fourth", "third-fourth", "last-fourth", "top-left-sixth", "top-center-sixth",
      "top-right-sixth", "bottom-left-sixth", "bottom-center-sixth", "bottom-right-sixth",
    ].map { "snap \($0)" } + ["stack next", "stack prev", "minimize", "pause", "focus recent", "balance", "workspace new", "workspace remove", "workspace undo", "workspace name", "workspace remove-empty", "move-node-to-workspace new"]

  /// All commands bound by a preset or the file, plus `unbound`.
  func commands(_ mode: String) -> [[String]] {
    let tables = [Config.defaultModes("macos"), Config.defaultModes(keys, presets), modes]
    let all = tables.flatMap { Array(($0[mode] ?? [:]).values) } + (mode == "main" ? Config.unbound.map { [$0] } : [])
    return Set(all.filter { !$0.isEmpty }).map { (cmds: $0, title: title($0)) }
      .sorted { $0.title.localizedStandardCompare($1.title) == .orderedAscending }.map(\.cmds)
  }

  func key(_ mode: String, _ cmds: [String]) -> String? {
    modes[mode]?.filter { $0.value == cmds }.keys.min()
  }
}

/// "move-node-to-workspace 3" -> "Move window to workspace 3"
func title(_ cmds: [String]) -> String {
  let a = cmds[0].split(separator: " ").map(String.init)
  let last = a.last ?? ""
  switch a[0] {
  case "focus": return last == "recent" ? "Last used window here" : "Focus \(last)"
  case "open":
    let app = Apps.title(a.dropFirst().filter { $0 != "--toggle" }.joined(separator: " "))
    return a.contains("--toggle") ? "Show or hide \(app)" : "Go to \(app)"
  case "balance": return "Make tiles the same size"
  case "search": return "Search windows and commands"
  case "attend": return "Go to what needs you"
  case "settings": return "Settings: \(last)"
  case "minimize": return "Minimize window"
  case "move": return "Move \(last)"
  case "join-with": return "Join with the window \(last)"
  case "stack": return last == "prev" ? "Previous window in the pile" : "Next window in the pile"
  case "move-to-display": return last == "prev" ? "Move to previous display" : "Move to next display"
  case "split": return "Split \(last)"
  case "snap":
    return [
      "top-left": "Top left quarter", "top-right": "Top right quarter", "bottom-left": "Bottom left quarter",
      "bottom-right": "Bottom right quarter", "left-third": "Left third", "center-third": "Center third",
      "right-third": "Right third", "left-two-thirds": "Left two thirds", "right-two-thirds": "Right two thirds",
      "center": "Center", "maximize": "Maximize", "restore": "Restore size", "left-half": "Left half",
      "right-half": "Right half", "top-half": "Top half", "bottom-half": "Bottom half",
      "almost-maximize": "Almost maximize", "maximize-height": "Maximize height",
      "maximize-width": "Maximize width", "reasonable-size": "Reasonable size", "first-fourth": "First fourth",
      "second-fourth": "Second fourth", "third-fourth": "Third fourth", "last-fourth": "Last fourth",
      "top-left-sixth": "Top left sixth", "top-center-sixth": "Top center sixth", "top-right-sixth": "Top right sixth",
      "bottom-left-sixth": "Bottom left sixth", "bottom-center-sixth": "Bottom center sixth",
      "bottom-right-sixth": "Bottom right sixth",
    ][last] ?? cmds[0]
  case "workspace" where a.contains("new"): return "New desktop"
  case "workspace" where a.contains("remove-empty"): return "Remove empty desktops"
  case "workspace" where a.contains("undo"): return "Undo the last desktop change"
  case "workspace" where a[1] == "name": return a.count > 2 ? "Name desktop: \(a.dropFirst(2).joined(separator: " "))" : "Name this desktop"
  case "workspace" where a.contains("remove"): return Int(last) != nil ? "Remove desktop \(last)" : "Remove current desktop"
  case "workspace": return Int(last) != nil ? "Workspace \(last)" : last == "next" ? "Next workspace" : "Previous workspace"
  case "workspace-back-and-forth": return "Last workspace"
  case "move-node-to-workspace" where last == "new": return "Move window to a new desktop"
  case "move-node-to-workspace": return "Move window to workspace \(last)"
  case "move-workspace-to-monitor": return "Send workspace to the next display"
  case "layout":
    return a.contains("floating") ? "Float or tile window" : a.contains("accordion") ? "Accordion layout" : "Tiles layout"
  case "resize": return last.hasPrefix("-") ? "Shrink" : "Grow"
  case "fullscreen": return "Fill"
  case "mode": return "Service mode"
  case "pause": return "Pause Rejig, or start it again"
  case "tiling": return "Tiling on or off here"
  case "reload-config": return "Reload configuration"
  case "flatten-workspace-tree": return "Reset layout"
  case "close-all-windows-but-current": return "Close other windows"
  default: return cmds[0]
  }
}

/// "ctrl-alt-left" -> "⌃⌥←"
func glyphs(_ binding: String?) -> String { binding == nil ? "—" : keys(binding).joined() }

let serviceGlyph = "✦"

/// "ctrl-alt-left" -> ["⌃", "⌥", "←"]
func keys(_ binding: String?) -> [String] {
  let g = [
    "ctrl": "⌃", "alt": "⌥", "shift": "⇧", "cmd": "⌘", "left": "←", "right": "→", "up": "↑", "down": "↓",
    "enter": "↩", "tab": "⇥", "backspace": "⌫", "esc": "⎋", "space": "Space", "minus": "-", "equal": "=",
    "comma": ",", "slash": "/", "semicolon": ";", "period": ".", "quote": "'", "backslash": "\\", "backtick": "`",
    "leftSquareBracket": "[", "rightSquareBracket": "]",
  ]
  guard let binding else { return [] }
  let parts = binding.split(separator: "-").map(String.init)
  let mods = ["ctrl", "alt", "shift", "cmd"].filter(parts.dropLast().contains)
  return (mods + [parts.last ?? ""]).map { p in
    // Use the current keyboard's labels, since QWERTZ swaps Y and Z.
    mods.contains(p) ? g[p]! : Hotkeys.mark(p) ?? g[p] ?? p.uppercased()
  }
}

/// A small diagram of what a command does.
func placeIcon(_ cmds: [String]) -> NSImage? {
  let a = cmds[0].split(separator: " ").map(String.init)
  let name = a.last ?? ""
  if cmds[0] == "snap restore" { return NSImage(systemSymbolName: "arrow.uturn.backward", accessibilityDescription: nil) }
  let size = NSSize(width: 20, height: 14)
  let screen = CGRect(origin: .zero, size: size).insetBy(dx: 0.75, dy: 0.75)
  let area = screen.insetBy(dx: 2.25, dy: 2.25)
  func at(_ place: String) -> CGRect {
    TileCore.place(place, in: area, inner: 1.5, size: CGSize(width: 8, height: 5)) ?? area
  }
  let side = ["left": "left", "right": "right", "up": "top", "down": "bottom"]
  let across = ["left": "right", "right": "left", "top": "bottom", "bottom": "top"]
  var solid: [CGRect] = [], faint: [CGRect] = [], empty: [CGRect] = [], lines: [(CGPoint, CGPoint)] = []
  switch a[0] {
  case "attend": return NSImage(systemSymbolName: "bell.badge", accessibilityDescription: nil)
  case "stack": return NSImage(systemSymbolName: "square.stack", accessibilityDescription: nil)
  case "move-to-display":
    return NSImage(systemSymbolName: name == "prev" ? "arrow.left.square" : "arrow.right.square", accessibilityDescription: nil)
  case "snap" where name == "maximize-height": solid = [at("center-third")]
  case "snap" where name == "maximize-width":
    solid = [CGRect(x: area.minX, y: area.midY - 2.5, width: area.width, height: 5)]
  case "snap":
    guard TileCore.place(name, in: area, inner: 1.5, size: .zero) != nil else { return nil }
    solid = [at(name)]
  case "move":
    guard let s = side[name], let o = across[s] else { return nil }
    (solid, faint) = ([at("\(s)-half")], [at("\(o)-half")])
  case "split":
    guard let s = side[name], let o = across[s] else { return nil }
    (solid, empty) = ([at("\(o)-half")], [at("\(s)-half").insetBy(dx: 0.5, dy: 0.5)])
  case "join-with":
    guard let s = side[name], let o = across[s] else { return nil }
    let pair = s == "left" || s == "right" ? ["top-\(s)", "bottom-\(s)"] : ["\(s)-left", "\(s)-right"]
    (solid, faint) = (pair.map(at), [at("\(o)-half")])
  case "layout" where a.contains("floating"): (solid, faint) = ([at("center")], [area])
  case "layout" where a.contains("accordion"):
    (solid, faint) = ([area.insetBy(dx: 2.5, dy: 0)], [area])
  case "layout": solid = [at("left-half"), at("right-half")]
  case "fullscreen": solid = [area]
  case "resize":
    let c = CGPoint(x: area.midX, y: area.midY)
    lines = [(CGPoint(x: c.x - 3, y: c.y), CGPoint(x: c.x + 3, y: c.y))]
    if !name.hasPrefix("-") { lines.append((CGPoint(x: c.x, y: c.y - 3), CGPoint(x: c.x, y: c.y + 3))) }
  default: return nil
  }
  let image = NSImage(size: size, flipped: true) { _ in
    let outline = NSBezierPath(roundedRect: screen, xRadius: 3.5, yRadius: 3.5)
    NSColor.black.withAlphaComponent(0.45).setStroke()
    outline.stroke()
    func pane(_ r: CGRect) -> NSBezierPath { NSBezierPath(roundedRect: r, xRadius: 1.5, yRadius: 1.5) }
    NSColor.black.withAlphaComponent(0.3).setFill()
    faint.forEach { pane($0).fill() }
    NSColor.black.setFill()
    solid.forEach { pane($0).fill() }
    NSColor.black.setStroke()
    empty.forEach { pane($0).stroke() }
    for (from, to) in lines {
      let line = NSBezierPath()
      line.move(to: from)
      line.line(to: to)
      line.lineWidth = 1.5
      line.lineCapStyle = .round
      line.stroke()
    }
    return true
  }
  image.isTemplate = true
  return image
}
