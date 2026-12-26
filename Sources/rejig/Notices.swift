import AppKit

/// Something that needs the user's attention: a Rex terminal that is blocked, failed or done, or a script
/// using `rejig notify`.
struct Notice: Equatable {
  /// In order of urgency.
  enum State: String, CaseIterable { case blocked, error, done }
  var number = 0
  let source: String  // a new notice replaces the previous one from the same source
  let state: State
  var kind: String?  // why it is blocked, from Rex: permission, question or auth
  var title: String
  var message = ""
  let by: String  // "rex", or whoever ran `rejig notify`
  var session: String?  // Rex session name
  var terminal: Rex.Terminal?
  var window: Int?  // our window id

  var detail: String {
    let what = ["permission": "Needs permission", "question": "Has a question", "auth": "Needs you to sign in"][kind ?? ""]
    return [message.isEmpty ? what ?? ["blocked": "Needs you", "error": "Failed", "done": "Done"][state.rawValue]! : message, session ?? ""]
      .filter { !$0.isEmpty && $0 != title }.joined(separator: " · ")
  }
}

struct Notices {
  private var list: [Notice] = []
  private var turn = 0

  var isEmpty: Bool { list.isEmpty }
  /// Most urgent first, then oldest first.
  var all: [Notice] {
    let order = Notice.State.allCases
    return list.sorted { a, b in
      let (x, y) = (order.firstIndex(of: a.state)!, order.firstIndex(of: b.state)!)
      return x != y ? x < y : a.number < b.number
    }
  }

  /// Returns nil if nothing changed since the last notice from this source.
  mutating func put(_ notice: Notice) -> Notice? {
    var new = notice
    if let i = list.firstIndex(where: { $0.source == new.source }) {
      new.number = list[i].number
      if new == list[i] { return nil }
      list.remove(at: i)
    }
    turn += 1
    new.number = turn
    list.append(new)
    return new
  }

  mutating func take(where gone: (Notice) -> Bool) -> [Notice] {
    let out = list.filter(gone)
    list.removeAll(where: gone)
    return out
  }

  mutating func rename(_ session: String, _ label: String) {
    for i in list.indices where list[i].terminal?.session == session { list[i].session = label }
  }

  mutating func place(_ find: (Notice) -> Int?) {
    for i in list.indices { list[i].window = find(list[i]) }
  }
}

extension Manager {
  /// Finds the window showing a Rex session. Rex titles its windows "<tab> - <session label>".
  /// Matching by title only works for windows we have seen.
  /// Titles are cached for a second unless `fresh`, because agents report progress often.
  func rexWindow(_ label: String, fresh: Bool = false) -> Int? {
    guard !label.isEmpty else { return nil }
    if fresh || Date().timeIntervalSince(rexTitles.at) > 1 {
      let rex = wins.filter { id, w in names[id] == "Rex" && !unresponsive.contains(w.pid) }
      rexTitles = (Date(), rex.compactMapValues { $0.get(kAXTitleAttribute) as String? })
    }
    return rexTitles.of.first { wins[$0.key] != nil && $0.value.hasSuffix(" - \(label)") }?.key
  }

  func raise(_ notice: Notice) {
    var new = notice
    if new.window == nil { new.window = new.session.flatMap { rexWindow($0) } }
    // The user is already looking at it.
    if !locked, let w = new.window, w == focusedID() { return settle { $0.source == new.source } }
    let old = notices.all.first { $0.source == new.source }
    guard let new = notices.put(new) else { return }
    onChange()
    // Tell subscribers that the old notice is over.
    if let old { onEvent("needs-you-over", describe(old)) }
    onEvent("needs-you", describe(new))
  }

  /// Removes notices that have been dealt with.
  func settle(_ gone: (Notice) -> Bool) {
    guard !notices.isEmpty else { return }
    let over = notices.take(where: gone)
    guard !over.isEmpty else { return }
    onChange()
    for n in over { onEvent("needs-you-over", describe(n)) }
  }

  /// Clears the notices of a window that got focus.
  func seen(_ id: Int) {
    guard !notices.isEmpty, !locked else { return }
    // The session may have moved to another window.
    rexTitles.at = .distantPast
    notices.place { n in n.session.map { rexWindow($0) } ?? n.window }
    settle { $0.window == id }
  }

  func workspace(_ id: Int?) -> Int? {
    id.flatMap { id in numbers[id].flatMap { spaces.desktop(of: $0) } ?? desktop[id] }
  }

  func describe(_ n: Notice) -> [String: Any] {
    [
      "notice": n.number, "state": n.state.rawValue, "kind": n.kind ?? "", "title": n.title, "message": n.message, "by": n.by,
      "session": n.session ?? "",
    ].merging(place(n.window)) { a, _ in a }
  }

  /// A window's location, for events.
  func place(_ id: Int?) -> [String: Any] {
    if let id, !locked { learnNumber(id) }  // windows can't be matched while locked
    return [
      "id": id.flatMap { numbers[$0] }.map { Int($0) as Any } ?? NSNull(), "app": id.flatMap { names[$0] } ?? "",
      "workspace": workspace(id).map { $0 as Any } ?? NSNull(),
    ]
  }

  /// For the menu bar: "•4", "•2,4", or "•" if the workspace isn't known.
  var calling: String {
    guard !notices.isEmpty else { return "" }
    return "•" + Set(notices.all.compactMap { workspace($0.window) }).sorted().map(String.init).joined(separator: ",")
  }

  /// Goes to a notice, by default the most urgent.
  func attend(_ number: Int?, then: @escaping (String?) -> Void) {
    guard let n = number.map({ k in notices.all.first { $0.number == k } }) ?? notices.all.first else {
      return then(number == nil ? "nothing needs you" : "that is over")
    }
    let done = { [unowned self] (why: String?) in
      if why == nil { self.settle { $0.source == n.source } }
      then(why)
    }
    let shown = n.session.flatMap { rexWindow($0, fresh: true) }
    guard let t = n.terminal else {
      guard let window = shown ?? n.window.flatMap({ wins[$0] == nil ? nil : $0 }) else { return then("no window shows \(n.session ?? n.title)") }
      return reveal(window, number: numbers[window], then: done)
    }
    if locked { return then("the screen is locked") }
    guard let rex = NSRunningApplication.runningApplications(withBundleIdentifier: "com.superlogical.rex").first else { return then("Rex is not running") }
    // Rex shows the terminal in its last used window, so focus the right window first.
    let select = { (why: String?) in
      if let why { return then(why) }
      Rex.show(t, in: rex.processIdentifier) { done($0 ? nil : "Rex could not show that terminal") }
    }
    if let window = shown ?? recent.first(where: { wins[$0]?.pid == rex.processIdentifier }) {
      return reveal(window, number: numbers[window], then: select)
    }
    rex.activate(options: [])
    select(nil)
  }

  /// Handles `notify blocked|done|error|clear [text]`.
  func notify(_ words: [String], _ flags: [String: String], caller: pid_t) -> (Bool, String) {
    guard words.count > 1, words[1] == "clear" || Notice.State(rawValue: words[1]) != nil else {
      return (false, "usage: notify blocked|done|error|clear [text] [--window-id ID] [--by NAME]")
    }
    var window: Int?
    if let wanted = flags["--window-id"] {
      // While locked, only windows with a known number can be found.
      window = UInt32(wanted).flatMap { n in numbers.first { $0.value == n }?.key ?? (locked ? nil : self.window(n)) }
      if window == nil { return (false, "no such window: \(wanted)") }
    } else if flags["--rex-session"] == nil {
      window = home(of: caller)
    }
    let by = flags["--by"] ?? "a script"
    // Keyed by name, so a script can clear its notice from another shell.
    let source = "notify \(by) \(flags["--rex-session"] ?? flags["--window-id"] ?? "")"
    guard let state = Notice.State(rawValue: words[1]) else {
      settle { $0.source == source }
      return (true, "")
    }
    let text = words.dropFirst(2).joined(separator: " ").replacingOccurrences(of: "\u{A0}", with: " ")
    raise(
      Notice(
        source: source, state: state, title: text.isEmpty ? flags["--by"] ?? window.flatMap { names[$0] } ?? "A script" : text,
        by: by, session: flags["--rex-session"], window: window))
    return (true, "")
  }

  /// The window a process probably runs in: the last used one of its nearest ancestor that has any.
  private func home(of caller: pid_t) -> Int? {
    var pid = caller
    for _ in 0..<32 where pid > 1 {
      let own = wins.filter { $0.value.pid == pid }.keys
      if !own.isEmpty { return recent.first(where: own.contains) ?? own.min() }
      // proc_pidinfo can't read `login`, which runs as root.
      var info = kinfo_proc(), size = MemoryLayout<kinfo_proc>.stride, ask = [CTL_KERN, KERN_PROC, KERN_PROC_PID, pid]
      guard sysctl(&ask, 4, &info, &size, nil, 0) == 0, size > 0 else { return nil }
      pid = info.kp_eproc.e_ppid
    }
    return nil
  }
}
