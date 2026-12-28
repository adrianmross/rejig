import AppKit

/// `rejig wait`. Runs in the CLI, so a stopped script leaves nothing behind in the app.
struct Wait {
  private static let window: Set = ["--window-id", "--rex-session", "--app", "--title", "--workspace", "--state"]
  /// These return at once if they already hold.
  private static let states: [String: Set<String>] = [
    "window": window, "no-window": window, "focus": window, "workspace": [], "unlocked": [],
  ]
  private static let events: [String: Set<String>] = [
    "window-opened": ["--window-id", "--app", "--title"], "window-closed": ["--window-id", "--app"],
    "focus-changed": ["--window-id", "--app", "--title"], "workspace-changed": [], "held-changed": [], "screen-locked": [],
    "screen-unlocked": [], "needs-you": window.union(["--by"]), "needs-you-over": window.union(["--by"]), "terminal-status": window,
    "terminal-exited": ["--window-id", "--rex-session", "--workspace"], "terminal-bell": ["--window-id", "--rex-session", "--workspace"],
    "session-opened": ["--rex-session"], "session-closed": ["--rex-session"],
  ]

  let target: String
  let workspace: Int?
  let filters: [String: String]
  let timeout: Double?

  /// Refuses whatever could never match, because the script would hang.
  init(_ words: [String], _ flags: [String: String]) throws {
    func refuse(_ why: String) -> Grammar.Refusal { .init(why: why) }
    guard let target = words.first else { throw refuse("usage: wait window|no-window|focus|workspace <n>|unlocked|<event> [--timeout <seconds>]") }
    guard let takes = Wait.states[target] ?? Wait.events[target] else { throw refuse("no such thing to wait for: \(target)") }
    self.target = target
    workspace = target == "workspace" ? words.last.flatMap { Int($0) } : nil
    if target == "workspace" {
      guard words.count == 2, let workspace, workspace > 0 else { throw refuse("usage: wait workspace <n>") }
    } else if words.count > 1 {
      throw refuse("wait \(target) does not take \(words.dropFirst().joined(separator: " "))")
    }
    filters = flags.filter { $0.key != "--timeout" }
    if let stray = filters.keys.sorted().first(where: { !takes.contains($0) }) { throw refuse("wait \(target) does not take \(stray)") }
    if ["window", "no-window", "focus"].contains(target), filters.isEmpty {
      throw refuse("which window? wait \(target) needs --app, --title, --window-id, --rex-session, --workspace or --state")
    }
    for flag in ["--window-id", "--workspace"] {
      if let v = filters[flag], Int(v) == nil { throw refuse("\(flag) is a number, not \(v)") }
    }
    if let title = filters["--title"], (try? NSRegularExpression(pattern: title)) == nil { throw refuse("--title is not a pattern: \(title)") }
    let known = target.hasPrefix("needs-you") ? ["blocked", "error", "done"] : Wait.states[target] != nil ? ["tiled", "floating", "held", "unseen"] : nil
    if let state = filters["--state"], let known, !known.contains(state) { throw refuse("--state is one of \(known.joined(separator: ", "))") }
    timeout = flags["--timeout"].flatMap(Double.init)
    if let given = flags["--timeout"] {
      guard let timeout, timeout.isFinite, timeout > 0 else { throw refuse("--timeout is a number of seconds, not \(given)") }
    }
  }

  var isState: Bool { Wait.states[target] != nil }

  /// `thing` is an event or a window from `list-windows`.
  func fits(_ thing: [String: Any]) -> Bool {
    filters.allSatisfy { flag, wanted in
      let app = thing["app"] as? String ?? "", title = thing["title"] as? String ?? ""
      switch flag {
      case "--window-id": return thing["id"] as? Int == Int(wanted)
      case "--workspace": return thing["workspace"] as? Int == Int(wanted)
      case "--state": return thing["state"] as? String == wanted
      case "--by": return thing["by"] as? String == wanted
      case "--title": return title.range(of: wanted, options: [.regularExpression, .caseInsensitive]) != nil
      case "--rex-session":
        if let session = thing["session"] as? String { return session == wanted }
        return app == "Rex" && title.hasSuffix(" - \(wanted)")
      case "--app":
        let running = (thing["pid"] as? Int).flatMap { NSRunningApplication(processIdentifier: pid_t($0)) }
        return ([app] + (running.map(Apps.names) ?? [])).contains {
          $0.caseInsensitiveCompare(wanted) == .orderedSame || $0.caseInsensitiveCompare(Apps.title(wanted)) == .orderedSame
        }
      default: return false
      }
    }
  }

  func hears(_ event: [String: Any]) -> Bool { event["event"] as? String == target && fits(event) }

  /// What to print once the state holds, or nil if it doesn't yet. `ask` returns nil if the app can't tell,
  /// as while the screen is locked.
  func holds(_ ask: (String) -> Any?) -> String? {
    switch target {
    case "unlocked":
      return (ask("status") as? [String: Any])?["locked"] as? Bool == false ? "" : nil
    case "workspace":
      let all = ask("list-workspaces") as? [[String: Any]] ?? []
      return all.contains { $0["number"] as? Int == workspace && $0["visible"] as? Bool == true } ? "" : nil
    default:
      guard let all = ask("list-windows") as? [[String: Any]] else { return nil }
      // A window without a number is one the window server has already dropped.
      let found = all.first { $0["id"] is Int && (target != "focus" || $0["focused"] as? Bool == true) && fits($0) }
      if target == "no-window" { return found == nil ? "" : nil }
      return found.flatMap { try? JSONSerialization.data(withJSONObject: $0, options: [.sortedKeys]) }
        .map { String(decoding: $0, as: UTF8.self) }
    }
  }

  static func run(_ command: String) -> Never {
    let wait: Wait
    do {
      let (words, flags) = try Grammar.read(command)
      wait = try Wait(Array(words.dropFirst()), flags)
    } catch { stop((error as? Grammar.Refusal)?.why ?? "\(error)") }
    wait.run()
  }

  private static func stop(_ why: String) -> Never {
    fputs(why + "\n", stderr)
    exit(1)
  }

  private static func finish(_ out: String) -> Never {
    if !out.isEmpty { print(out) }
    exit(0)
  }

  private func run() -> Never {
    let fd = Socket.open()
    guard Socket.attach(fd, connect) else { Wait.stop("rejig is not running") }
    Socket.send(fd, ["command": "events"])
    let start = Date()
    var rest = Data(), chunk = [UInt8](repeating: 0, count: 65536)
    while true {
      if isState, let out = holds(Wait.ask) { Wait.finish(out) }
      let left = timeout.map { $0 - Date().timeIntervalSince(start) } ?? .infinity
      guard left > 0 else { Wait.stop("still waiting for \(target) after \(timeout!.formatted()) s") }
      // Titles, and some closed windows, change without an event.
      var ready = pollfd(fd: fd, events: Int16(POLLIN), revents: 0)
      guard poll(&ready, 1, Int32((min(left, isState ? 1 : 60) * 1000).rounded(.up))) > 0 else { continue }
      let n = read(fd, &chunk, chunk.count)
      guard n > 0 else { Wait.stop("Rejig has quit") }
      rest.append(contentsOf: chunk[0..<n])
      while let end = rest.firstIndex(of: 10) {
        let line = Data(rest[..<end])
        rest = Data(rest[rest.index(after: end)...])
        guard !isState, let event = (try? JSONSerialization.jsonObject(with: line)) as? [String: Any], hears(event) else { continue }
        Wait.finish(String(decoding: line, as: UTF8.self))
      }
    }
  }

  private static func ask(_ command: String) -> Any? {
    guard let answer = Socket.ask(command), answer.ok else { return nil }
    return try? JSONSerialization.jsonObject(with: Data(answer.out.utf8))
  }
}
