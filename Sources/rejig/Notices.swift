import AppKit

/// Something that wants its user: a terminal that is blocked, failed or done, as Rex tells it, or
/// whatever a script says of itself with `rejig notify`.
struct Notice: Equatable {
  /// The most pressing first.
  enum State: String, CaseIterable { case blocked, error, done }
  var number = 0
  let source: String  // what it is about: a later word from there takes this one's place
  let state: State
  var kind: String?  // of blocked, from Rex: permission, question or auth
  var title: String
  var message = ""
  let by: String  // "rex", or who ran `rejig notify`
  var session: String?  // the Rex session's name, by which its window is found
  var terminal: Rex.Terminal?  // which of its terminals
  var window: Int?  // ours

  /// Under the title, in a list.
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
  /// The most pressing first, and of those alike the one that has waited longest.
  var all: [Notice] {
    let order = Notice.State.allCases
    return list.sorted { a, b in
      let (x, y) = (order.firstIndex(of: a.state)!, order.firstIndex(of: b.state)!)
      return x != y ? x < y : a.number < b.number
    }
  }

  /// Nil when it says what the last from its source said already.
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

  /// A Rex session has another name now, or its first.
  mutating func rename(_ session: String, _ label: String) {
    for i in list.indices where list[i].terminal?.session == session { list[i].session = label }
  }

  mutating func place(_ find: (Notice) -> Int?) {
    for i in list.indices { list[i].window = find(list[i]) }
  }
}

extension Manager {
  /// The macOS window showing a Rex session: Rex titles its windows "<tab> - <session label>".
  // ponytail: by title, so only windows Rejig has watched; ask Rex for the window if it ever exposes one
  /// The titles are asked for once a second at most, an agent telling of its progress far oftener, unless `fresh`.
  func rexWindow(_ label: String, fresh: Bool = false) -> Int? {
    guard !label.isEmpty else { return nil }
    if fresh || Date().timeIntervalSince(rexTitles.at) > 1 {
      let rex = wins.filter { id, w in names[id] == "Rex" && !silent.contains(w.pid) }
      rexTitles = (Date(), rex.compactMapValues { $0.get(kAXTitleAttribute) as String? })
    }
    return rexTitles.of.first { wins[$0.key] != nil && $0.value.hasSuffix(" - \(label)") }?.key
  }

  func raise(_ notice: Notice) {
    var new = notice
    if new.window == nil { new.window = new.session.flatMap { rexWindow($0) } }
    // already being looked at: nothing to call anyone to
    if !locked, let w = new.window, w == focusedID() { return settle { $0.source == new.source } }
    let old = notices.all.first { $0.source == new.source }
    guard let new = notices.put(new) else { return }
    onChange()
    // whoever keeps a list by number is told that the one replaced is over
    if let old { onEvent("needs-you-over", describe(old)) }
    onEvent("needs-you", describe(new))
  }

  /// Notices that are over: answered, seen, or their terminal gone.
  func settle(_ gone: (Notice) -> Bool) {
    guard !notices.isEmpty else { return }
    let over = notices.take(where: gone)
    guard !over.isEmpty else { return }
    onChange()
    for n in over { onEvent("needs-you-over", describe(n)) }
  }

  /// Window `id` has focus: what it wanted has been seen.
  func seen(_ id: Int) {
    guard !notices.isEmpty, !locked else { return }
    // a session may have moved to another window since, or got its first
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

  /// Where a window is, as events say it.
  func place(_ id: Int?) -> [String: Any] {
    if let id, !locked { learnNumber(id) }  // locked, no window says where it is: asking them all is for nothing
    return [
      "id": id.flatMap { numbers[$0] }.map { Int($0) as Any } ?? NSNull(), "app": id.flatMap { names[$0] } ?? "",
      "workspace": workspace(id).map { $0 as Any } ?? NSNull(),
    ]
  }

  /// The workspaces to go to, for the menu bar: "•4", "•2,4", or "•" where that isn't known.
  var calling: String {
    guard !notices.isEmpty else { return "" }
    return "•" + Set(notices.all.compactMap { workspace($0.window) }).sorted().map(String.init).joined(separator: ",")
  }

  /// To what needs its user: notice `number`, or the most pressing.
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
    // a session has several terminals, in tabs and splits: Rex shows the one that called in its window used last, so
    // that is first made the one with the session, or any where none has it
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

  /// `notify blocked|done|error|clear [text]`: a script about itself, or about the window it names.
  func notify(_ words: [String], _ flags: [String: String], caller: pid_t) -> (Bool, String) {
    guard words.count > 1, words[1] == "clear" || Notice.State(rawValue: words[1]) != nil else {
      return (false, "usage: notify blocked|done|error|clear [text] [--window-id ID] [--by NAME]")
    }
    var window: Int?
    if let wanted = flags["--window-id"] {
      // looked for among those met: the screen may be locked, when nothing can be asked
      window = UInt32(wanted).flatMap { n in numbers.first { $0.value == n }?.key ?? (locked ? nil : self.window(n)) }
      if window == nil { return (false, "no such window: \(wanted)") }
    } else if flags["--rex-session"] == nil {
      window = home(of: caller)
    }
    let by = flags["--by"] ?? "a script"
    // by the name given, so that a script can take back what it said from another shell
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

  /// The window a process most likely runs in: the last used of the app it was started from.
  private func home(of caller: pid_t) -> Int? {
    var pid = caller
    for _ in 0..<32 where pid > 1 {
      let own = wins.filter { $0.value.pid == pid }.keys
      if !own.isEmpty { return recent.first(where: own.contains) ?? own.min() }
      // not proc_pidinfo: a terminal's `login` belongs to root, which that won't speak of
      var info = kinfo_proc(), size = MemoryLayout<kinfo_proc>.stride, ask = [CTL_KERN, KERN_PROC, KERN_PROC_PID, pid]
      guard sysctl(&ask, 4, &info, &size, nil, 0) == 0, size > 0 else { return nil }
      pid = info.kp_eproc.e_ppid
    }
    return nil
  }
}
