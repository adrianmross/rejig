import AppKit

/// Listens to Rex, the terminal, and passes on what a window manager or a launcher has use for: in
/// `rejig events`, each with the window it belongs to, so that one stream tells of both.
final class Rex {
  /// One terminal, by Rex's own names for its session and block.
  struct Terminal: Equatable {
    let session: String
    let block: String
  }

  /// One event worth hearing. Rex also tells of what is copied, selected and typed into titles: none
  /// of that is read past its name.
  struct Event: Equatable {
    static let wanted: Set = [
      "program_status_changed", "program_status_removed", "child_exited", "bell", "block_closed", "session_created",
      "session_label_changed", "session_destroyed",
    ]
    let name: String
    let session: String
    var block = ""
    var label: String?
    var exit: Int?
    var status: Status?
    var gone: [String] = []  // the reports a program_status_removed is about
  }

  /// What a program says of itself (OSC 7501).
  struct Status: Equatable {
    let id: String
    let state: String
    var kind: String?
    var title = ""
    var message = ""
    var app = ""
    var progress: Int?
  }

  private static var path: String?
  private var process: Process?
  private var labels: [String: String] = [:]
  private var leaving: [String: Notice] = [:]  // terminals whose program just ended, until it is known whether they stay
  private var turn = 0  // which listening this is: what an earlier one still had to say is dropped

  /// On, it listens whenever a Rex server runs, and never starts one.
  func listen(_ on: Bool) {
    guard on != (turn % 2 == 1) else { return }
    turn += 1
    process?.terminate()
    process = nil
    guard on else { return manager.settle { $0.by == "rex" } }
    let mine = turn
    // where it is, asked of the login shell once: an app is not given the user's PATH
    DispatchQueue.global(qos: .utility).async {
      let shell = ProcessInfo.processInfo.environment["SHELL"] ?? "/bin/zsh"
      let said = Rex.output(shell, ["-lc", "command -v rex"]).split(separator: "\n").last.map(String.init)
      DispatchQueue.main.async {
        guard self.turn == mine, let said, said.hasPrefix("/") else { return }  // no Rex here
        Rex.path = said
        self.connect(mine)
      }
    }
  }

  private static func output(_ path: String, _ arguments: [String]) -> String {
    let p = Process(), pipe = Pipe()
    p.executableURL = URL(fileURLWithPath: path)
    p.arguments = arguments
    p.standardInput = FileHandle.nullDevice
    p.standardOutput = pipe
    p.standardError = FileHandle.nullDevice
    guard (try? p.run()) != nil else { return "" }
    let data = pipe.fileHandleForReading.readDataToEndOfFile()
    p.waitUntilExit()
    return String(decoding: data, as: UTF8.self)
  }

  private func connect(_ mine: Int) {
    guard turn == mine, let path = Rex.path else { return }
    let p = Process(), pipe = Pipe()
    p.executableURL = URL(fileURLWithPath: path)
    p.arguments = ["--autostart=false", "events", "--all", "--json"]
    p.standardInput = FileHandle.nullDevice
    p.standardOutput = pipe
    p.standardError = FileHandle.nullDevice
    var rest = Data()
    pipe.fileHandleForReading.readabilityHandler = { from in
      let more = from.availableData
      if more.isEmpty {
        // it ended: heard here and not from the process, which may say so before its last events are read
        from.readabilityHandler = nil
        return DispatchQueue.main.async { self.ended(mine) }
      }
      rest.append(more)
      var events: [Event] = []
      while let end = rest.firstIndex(of: 10) {
        if let e = Rex.read(rest[rest.startIndex..<end]) { events.append(e) }
        rest = Data(rest[rest.index(after: end)...])
      }
      if !events.isEmpty {
        DispatchQueue.main.async { if self.turn == mine { events.forEach(self.hear) } }
      }
    }
    guard (try? p.run()) != nil else { return }
    process = p
    DispatchQueue.global(qos: .utility).async {
      let known = Rex.sessions(Data(Rex.output(path, ["--autostart=false", "ls", "--json"]).utf8))
      DispatchQueue.main.async {
        guard self.turn == mine else { return }
        for (session, label) in known where self.labels[session] == nil { self.name(session, label) }
      }
    }
  }

  /// No server, or it stopped: its terminals are gone with it. Looked for again now and then.
  private func ended(_ mine: Int) {
    guard turn == mine else { return }
    leaving = [:]
    labels = [:]
    manager.settle { $0.by == "rex" }
    DispatchQueue.main.asyncAfter(deadline: .now() + 60) { self.connect(mine) }
  }

  private func name(_ session: String, _ label: String) {
    labels[session] = label
    manager.notices.rename(session, label)
  }

  static func sessions(_ data: Data) -> [String: String] {
    let list = ((try? JSONSerialization.jsonObject(with: data)) as? [String: Any])?["sessions"] as? [[String: Any]] ?? []
    return Dictionary(
      list.compactMap { s in (s["session_id"] as? String).map { ($0, s["label"] as? String ?? "") } }, uniquingKeysWith: { a, _ in a })
  }

  /// One line of `rex events --all --json`; nil for what is not ours to pass on.
  static func read(_ line: Data) -> Event? {
    guard let whole = (try? JSONSerialization.jsonObject(with: line)) as? [String: Any], var name = whole["type"] as? String,
      var body = whole["payload"] as? [String: Any]
    else { return nil }
    var session = body["session_id"] as? String ?? "", block = ""
    if name == "session_event", let inner = body["event"] as? [String: Any] {
      name = inner["type"] as? String ?? ""
      body = inner["payload"] as? [String: Any] ?? [:]
      block = body["block_id"] as? String ?? ""
      if name == "block_event" {
        guard body["creator_name"] as? String == "com.superlogical.terminal" else { return nil }
        name = body["name"] as? String ?? ""
        body = body["payload"] as? [String: Any] ?? [:]
      }
    }
    guard Event.wanted.contains(name) else { return nil }
    if name == "session_created", let made = body["session"] as? [String: Any] {
      session = made["session_id"] as? String ?? ""
      body = made
    }
    var e = Event(name: name, session: session, block: block)
    switch name {
    case "session_created", "session_label_changed": e.label = body["label"] as? String
    case "child_exited": e.exit = body["exit_code"] as? Int
    case "program_status_removed": e.gone = body["ids"] as? [String] ?? []
    case "program_status_changed":
      let r = body["record"] as? [String: Any] ?? [:]
      guard let state = r["state"] as? String else { return nil }
      e.status = Status(
        id: body["id"] as? String ?? r["id"] as? String ?? "", state: state, kind: r["kind"] as? String, title: r["title"] as? String ?? "",
        message: r["msg"] as? String ?? "", app: r["app"] as? String ?? r["effective_app"] as? String ?? "",
        progress: r["progress"] as? Int)
    default: break
    }
    return e
  }

  private func hear(_ e: Event) {
    if let label = e.label { name(e.session, label) }
    let session = labels[e.session] ?? ""
    func pass(_ name: String, _ more: [String: Any] = [:]) {
      manager.onEvent(
        name,
        ["by": "rex", "session": session, "terminal": e.block].merging(more) { $1 }
          .merging(manager.place(session.isEmpty ? nil : manager.rexWindow(session))) { a, _ in a })
    }
    func source(_ id: String) -> String { "rex \(e.block) \(id)" }
    switch e.name {
    case "session_created": pass("session-opened")
    case "session_destroyed":
      pass("session-closed")
      labels[e.session] = nil
      manager.settle { $0.terminal?.session == e.session }  // not by name: two may share one
    case "bell": pass("terminal-bell")
    case "block_closed":
      leaving[e.block] = nil
      manager.settle { $0.source.hasPrefix(source("")) }
    case "child_exited":
      pass("terminal-exited", ["exitCode": e.exit ?? -1])
      let code = e.exit ?? -1
      // a terminal mostly closes with its program, and there is nothing left to go to: only one that stays calls
      let mine = turn
      leaving[e.block] = Notice(
        source: source("exit"), state: code == 0 ? .done : .error, title: session.isEmpty ? "Terminal" : session,
        message: code == 0 ? "Finished" : code < 0 ? "Was stopped" : "Exited with \(code)", by: "rex", session: session,
        terminal: Terminal(session: e.session, block: e.block))
      DispatchQueue.main.asyncAfter(deadline: .now() + 1) {
        if self.turn == mine, let n = self.leaving.removeValue(forKey: e.block) { manager.raise(n) }
      }
    case "program_status_removed": manager.settle { n in e.gone.contains { n.source == source($0) } }
    case "program_status_changed":
      guard let s = e.status else { return }
      pass(
        "terminal-status",
        ["state": s.state, "kind": s.kind ?? "", "title": s.title, "message": s.message, "program": s.app, "progress": s.progress.map { $0 as Any } ?? NSNull()])
      guard let state = Notice.State(rawValue: s.state) else { return manager.settle { $0.source == source(s.id) } }  // at work again
      manager.raise(
        Notice(
          source: source(s.id), state: state, kind: s.kind, title: [s.title, s.app, session, "Terminal"].first { !$0.isEmpty }!,
          message: s.message, by: "rex", session: session,
          terminal: Terminal(session: e.session, block: e.block)))
    default: break
    }
  }

  /// Brings a terminal to the front of its session. Its window is not Rex's to say: that is found by title.
  static func focus(_ t: Terminal) {
    guard let path, !t.block.isEmpty else { return }
    DispatchQueue.global(qos: .userInitiated).async { _ = output(path, ["--autostart=false", "focus", "-s", t.session, t.block]) }
  }

  static let bundle = "com.superlogical.rex"

  /// Has the running Rex show a session that no window shows; nil once its front window does, else why not.
  /// Apple events and not a script: aimed at a process they start no app, and a session's id is only ever data.
  /// macOS asks the user the first time, and the first event waits for the answer.
  static func show(_ session: String, in rex: pid_t, then: @escaping (String?) -> Void) {
    DispatchQueue.global(qos: .userInitiated).async {
      func ask(_ suite: String, _ name: String, _ about: NSAppleEventDescriptor, wait: Double) -> (NSAppleEventDescriptor?, String?) {
        let event = NSAppleEventDescriptor(
          eventClass: code(suite), eventID: code(name), targetDescriptor: NSAppleEventDescriptor(processIdentifier: rex),
          returnID: AEReturnID(kAutoGenerateReturnID), transactionID: AETransactionID(kAnyTransactionID))
        event.setParam(about, forKeyword: code("----"))
        do {
          let reply = try event.sendEvent(options: .defaultOptions, timeout: wait)
          return (reply, refusal(Int(reply.paramDescriptor(forKeyword: code("errn"))?.int32Value ?? 0)))
        } catch { return (nil, refusal((error as NSError).code)) }
      }
      var why = ask("RexS", "Show", specifier("RxSn", "ID  ", NSAppleEventDescriptor(string: session)), wait: 20).1
      if why == nil {
        // a yes is not yet a window: what the front one shows is asked until it is this
        let current = property("ID  ", of: property("RxCS"))
        why = "Rex did not show that session"
        let end = Date() + 2
        while why != nil, Date() < end {
          if ask("core", "getd", current, wait: 1).0?.paramDescriptor(forKeyword: code("----"))?.stringValue == session { why = nil }
          usleep(100_000)
        }
      }
      DispatchQueue.main.async { then(why) }
    }
  }

  /// What an Apple event's error number means to the user; nil for none.
  static func refusal(_ number: Int) -> String? {
    switch number {
    case 0: return nil
    case -1743: return "macOS does not let Rejig control Rex: allow it in System Settings > Privacy & Security > Automation"
    default: return "Rex could not show that session"
    }
  }

  /// `session id "…"`, as AppleScript would send it: a class, how it is picked out, and by what.
  static func specifier(
    _ kind: String, _ form: String, _ key: NSAppleEventDescriptor, of whole: NSAppleEventDescriptor = .null()
  ) -> NSAppleEventDescriptor {
    let record = NSAppleEventDescriptor.record()
    record.setDescriptor(NSAppleEventDescriptor(typeCode: code(kind)), forKeyword: code("want"))
    record.setDescriptor(NSAppleEventDescriptor(enumCode: code(form)), forKeyword: code("form"))
    record.setDescriptor(key, forKeyword: code("seld"))
    record.setDescriptor(whole, forKeyword: code("from"))
    return record.coerce(toDescriptorType: code("obj ")) ?? record
  }

  private static func property(_ name: String, of whole: NSAppleEventDescriptor = .null()) -> NSAppleEventDescriptor {
    specifier("prop", "prop", NSAppleEventDescriptor(typeCode: code(name)), of: whole)
  }

  private static func code(_ four: String) -> FourCharCode { four.utf8.reduce(0) { $0 << 8 | FourCharCode($1) } }
}

/// `rejig hook zsh`: for commands typed at a prompt, whose end no terminal tells of. In Rex it reports to
/// Rex, whose tabs then show it too, and Rejig hears it from there; anywhere else it tells Rejig.
let zshHook = #"""
  # A command that took a while tells you when it is done. In ~/.zshrc:  eval "$(rejig hook zsh)"
  # REJIG_AFTER: how many seconds is a while (10). REJIG_QUIET: programs you sit in, which never tell.
  zmodload zsh/datetime
  autoload -Uz add-zsh-hook
  : ${REJIG_AFTER:=10}
  (( ${+REJIG_QUIET} )) || REJIG_QUIET=(vim nvim vi emacs nano less more man top htop btop ssh mosh tmux screen fg claude codex)
  _rejig_tell() {  # state, text
    if [[ -n $REX_BLOCK ]]; then
      printf '\e]7501;state=%s:id=shell:app=zsh:title=%s\e\\' "$1" "$(printf %s "$2" | base64 | tr -d '\n')" >$TTY
    else
      rejig notify "$1" "$2" --by "zsh $$" >/dev/null 2>&1 &!
    fi
  }
  _rejig_began() {
    _rejig_at=$EPOCHSECONDS
    _rejig_what=${${(Az)1}[1]:t}  # A: a list even of one word, or [1] is its first letter
    [[ -n $_rejig_told ]] && _rejig_tell clear
    _rejig_told=
  }
  _rejig_ended() {
    local code=$? at=$_rejig_at took
    _rejig_at=
    [[ -n $at ]] || return 0
    took=$(( EPOCHSECONDS - at ))
    # 130 and 148: stopped by your own Control-C or Control-Z
    (( took < REJIG_AFTER || code == 130 || code == 148 || ${REJIG_QUIET[(Ie)$_rejig_what]} )) && return 0
    _rejig_told=1
    if (( code )); then
      _rejig_tell error "$_rejig_what failed with $code"
    else
      _rejig_tell done "$_rejig_what finished"
    fi
  }
  add-zsh-hook preexec _rejig_began
  precmd_functions=(_rejig_ended ${precmd_functions:#_rejig_ended})  # first: it reads how the command went
  """#
