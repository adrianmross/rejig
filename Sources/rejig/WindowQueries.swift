import AppKit
import TileCore

/// Finds windows and describes them to scripts.
extension Manager {
  /// Known windows by CGWindowID. Windows that don't report a number are matched by app and frame, which
  /// can't distinguish two windows in the same place.
  func windowNumbers() -> [CGWindowID: Int] {
    windowNumbers(ServerWindow.list(), Win.details(responsiveWindows).compactMapValues(\.frame))
  }

  /// Windows of apps that respond in time.
  var responsiveWindows: [Int: Win] { wins.filter { !unresponsive.contains($0.value.pid) } }

  func windowNumbers(_ list: [ServerWindow], _ asked: [Int: CGRect]) -> [CGWindowID: Int] {
    var out: [CGWindowID: Int] = [:]
    let there = Set(list.map(\.number))
    for (id, w) in wins { if let n = w.number, there.contains(n) { out[n] = id } }
    let told = Set(out.values)
    // Fall back to the last known frame for slow apps.
    var frames = asked
    for w in cache.values.joined() where frames[w.id] == nil { frames[w.id] = w.frame }
    for id in told { frames[id] = nil }
    var waiting: [pid_t: [Int: CGRect]] = [:]
    for (id, f) in frames { if let pid = wins[id]?.pid { waiting[pid, default: [:]][id] = f } }
    // A gliding window has moved on from its frame, so use the number it had.
    for (id, w) in wins where motion.target(w) != nil && !told.contains(id) {
      guard let n = numbers[id] else { continue }
      out[n] = id
      waiting[w.pid]?[id] = nil
    }
    // On-screen windows first, since an app can have a hidden one at the same frame.
    for w in list.filter(\.onScreen) + list.filter({ !$0.onScreen }) where w.layer == 0 && out[w.number] == nil {
      guard let id = waiting[w.pid]?.first(where: { $0.value.near(w.frame, 2) })?.key else { continue }
      out[w.number] = id
      waiting[w.pid]?[id] = nil
    }
    return out
  }

  /// Looks up a window by number, checking known ones before matching them all.
  func window(_ number: CGWindowID) -> Int? {
    if let id = wins.first(where: { $0.value.number == number })?.key, let w = wins[id], !unresponsive.contains(w.pid) { return id }
    if let id = numbers.first(where: { $0.value == number })?.key, let w = wins[id], !unresponsive.contains(w.pid),
      let there = ServerWindow.list(.optionIncludingWindow, number).first, there.pid == w.pid,
      motion.target(w) != nil || w.frame?.near(there.frame, 2) == true
    {
      return id
    }
    return windowNumbers()[number]
  }

  /// The frontmost window we manage. Skips launchers and HUDs, so commands act on the window underneath.
  func frontmostKnown(besides pid: pid_t? = nil) -> Int? {
    let list = ServerWindow.list()
    let known = windowNumbers(list, Win.details(responsiveWindows).compactMapValues(\.frame))
    return list.lazy.filter { $0.layer == 0 && $0.onScreen && $0.pid != pid }.compactMap { known[$0.number] }.first
  }

  func learnNumber(_ id: Int) {
    if numbers[id] == nil { numbers[id] = wins[id]?.number }
    if numbers[id] == nil { for (n, id) in windowNumbers() { numbers[id] = n } }
  }

  func describe(_ id: Int) -> [String: Any] {
    learnNumber(id)
    let w = wins[id]
    let title: String? = w.flatMap { unresponsive.contains($0.pid) ? nil : $0.get(kAXTitleAttribute) }
    return [
      "id": numbers[id].map { Int($0) as Any } ?? NSNull(), "pid": Int(w?.pid ?? 0), "app": names[id] ?? "",
      "title": title ?? "",
    ]
  }

  func json(_ value: Any) -> String {
    let data = try? JSONSerialization.data(withJSONObject: value, options: [.prettyPrinted, .sortedKeys])
    return data.flatMap { String(data: $0, encoding: .utf8) } ?? "[]"
  }

  /// Windows we have never seen, because Accessibility doesn't list other desktops.
  func unseenWindows(_ list: [ServerWindow], besides met: Set<CGWindowID>) -> [ServerWindow] {
    let regular = Set(
      NSWorkspace.shared.runningApplications.filter { $0.activationPolicy == .regular }.map(\.processIdentifier))
    return list.filter {
      $0.ordinary && $0.alpha != 0 && $0.pid != getpid() && regular.contains($0.pid) && !met.contains($0.number)
    }
  }

  func listWindows() -> Outcome {
    let details = Win.details(responsiveWindows), list = ServerWindow.list()
    let numbers = Dictionary(
      windowNumbers(list, details.compactMapValues(\.frame)).map { ($0.value, $0.key) }, uniquingKeysWith: { a, _ in a })
    let visible = Set(cache.values.joined().map(\.id))
    let front = focusedID()
    spaces.refresh()
    let known = wins.keys.sorted().filter { numbers[$0] != nil || !unresponsive.contains(wins[$0]!.pid) }.map { id -> [String: Any] in
      let w = wins[id]!
      // Report the target of a glide, since scripts often ask right after a move.
      let f = motion.target(w) ?? (unresponsive.contains(w.pid) ? cache[w.pid]?.first { $0.id == id }?.frame : details[id]?.frame)
      return [
        "id": numbers[id].map { Int($0) as Any } ?? NSNull(), "pid": Int(w.pid), "app": names[id] ?? "",
        "title": details[id]?.title ?? "",
        "workspace": (numbers[id].flatMap { spaces.desktop(of: $0) } ?? desktop[id]).map { $0 as Any } ?? NSNull(),
        "display": f.flatMap(NSScreen.holding).map { $0.localizedName as Any } ?? NSNull(), "visible": visible.contains(id),
        "frame": f.map { ["x": $0.minX, "y": $0.minY, "w": $0.width, "h": $0.height] as Any } ?? NSNull(),
        "state": heldBy[id] != nil ? "held" : trees.values.contains { $0.contains(id) } ? "tiled" : "floating",
        "heldBy": heldBy[id].map { $0 as Any } ?? NSNull(),
        "focused": id == front,
      ]
    }
    let unseen = unseenWindows(list, besides: Set(numbers.values)).map { w -> [String: Any] in
      [
        "id": Int(w.number), "pid": Int(w.pid), "app": w.owner, "title": "",
        "workspace": spaces.desktop(of: w.number).map { $0 as Any } ?? NSNull(), "display": NSNull(),
        "visible": w.onScreen, "state": "unseen", "heldBy": NSNull(), "focused": false,
        "frame": ["x": w.frame.minX, "y": w.frame.minY, "w": w.frame.width, "h": w.frame.height],
      ]
    }
    return .done(json(known + unseen))
  }

  func listWorkspaces() -> Outcome {
    let focused = lastScreen ?? NSScreen.screens.first
    let all = spaces.ranges.flatMap { screen, range in
      range.map { n -> [String: Any] in
        let showing = spaces.shown[screen] == n
        return ["number": n, "display": screen.localizedName, "visible": showing, "focused": showing && screen == focused]
      }
    }
    return .done(json(all.sorted { ($0["number"] as! Int) < ($1["number"] as! Int) }))
  }

  /// Debugging aid: where each tiled window's mark is drawn.
  func listMarks() -> Outcome {
    let fresh = Dictionary(windowNumbers().map { ($0.value, $0.key) }, uniquingKeysWith: { a, _ in a })
    let marks = tileFrames.compactMap { id, r -> [String: Any]? in
      guard let n = fresh[id] ?? numbers[id] else { return nil }
      let m = wins[id].flatMap(motion.at) ?? actualFrames[id] ?? r
      return ["id": Int(n), "x": m.minX, "y": m.minY, "w": m.width, "h": m.height]
    }
    let known = wins.sorted { $0.key < $1.key }.map { id, w -> [String: Any] in
      [
        "known": id, "pid": Int(w.pid), "number": numbers[id].map { Int($0) as Any } ?? NSNull(), "laidOut": tileFrames[id] != nil,
        "trees": trees.values.filter { $0.contains(id) }.count, "alive": w.frame != nil,
      ]
    }
    return .done(json(marks + known))
  }
}
