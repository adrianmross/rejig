import AppKit
import SwiftUI
import TileCore

/// Something the search panel can find: a window to go to, or a command to run.
struct SearchItem: Identifiable {
  let id: String
  let title: String
  var detail = ""
  var icon: NSImage?
  var keys: [String] = []
  let text: Searchable
  var isCommand = false
  /// What `rejig` is given to do the same: nil for a window whose number is not known yet.
  var command: String?
  var app: pid_t?
  var isNotice = false
  let act: () -> Void

  init(
    id: String, title: String, detail: String = "", icon: NSImage? = nil, keys: [String] = [], isCommand: Bool = false, words: String,
    command: String? = nil, app: pid_t? = nil,
    act: @escaping () -> Void
  ) {
    (self.id, self.title, self.detail, self.icon, self.keys, self.act) = (id, title, detail, icon, keys, act)
    (self.isCommand, self.command, self.app) = (isCommand, command, app)
    text = Searchable(words)
  }

  /// As a launcher is told of it (`rejig items`).
  var offer: [String: Any]? {
    guard let command else { return nil }
    var o: [String: Any] = ["kind": isCommand ? "command" : isNotice ? "notice" : "window", "title": title, "subtitle": detail, "command": command]
    if isCommand {
      o["keys"] = keys.joined()
      // for a launcher to ask first, as it would before anything else that can't be undone
      o["confirm"] = SearchItem.drastic.contains(command)
    }
    if let path = app.flatMap(NSRunningApplication.init(processIdentifier:))?.bundleURL?.path { o["app"] = path }
    return o
  }

  static let drastic: Set = ["close-all-windows-but-current"]
}

final class SearchModel: ObservableObject {
  @Published var query = "" { didSet { if query != oldValue { find(keeping: nil) } } }
  @Published private(set) var found: [SearchItem] = []
  @Published var selected: String?
  var windows: [SearchItem] = []
  var commands: [SearchItem] = []

  /// Works the results out again. `keeping` stays selected if it is still among them.
  func find(keeping: String?) {
    let q = FuzzyQuery(query)
    // with nothing typed, the windows alone: the one before this first, so Return goes back to it
    found = q.isEmpty ? windows : Array(q.rank(windows + commands) { $0.text }.prefix(60))
    selected = found.contains { $0.id == keeping } ? keeping : found.first?.id
  }

  func step(_ by: Int) {
    guard !found.isEmpty else { return }
    let i = found.firstIndex { $0.id == selected } ?? 0
    selected = found[(i + by + found.count) % found.count].id
  }
}

/// Type a few letters to go to any window, on any desktop, or to run any command. It takes the
/// keyboard without coming forward as an app, so a command still acts on the window you were in.
final class SearchPanel {
  private final class Panel: NSPanel {
    override var canBecomeKey: Bool { true }
  }

  private let model = SearchModel()
  private var panel: Panel?
  private var monitor: Any?
  private var opened = 0  // which showing this is: titles that arrive for an earlier one are dropped

  /// Makes the panel and has it drawn once, unseen, ahead of its first opening.
  func warm() {
    guard panel == nil else { return }
    let p = make()
    panel = p
    model.commands = commands()
    p.alphaValue = 0
    p.ignoresMouseEvents = true
    p.orderFrontRegardless()
    p.contentView?.layoutSubtreeIfNeeded()
    p.displayIfNeeded()
    DispatchQueue.main.async { [unowned self] in
      p.ignoresMouseEvents = false
      if opened == 0 { p.orderOut(nil) }  // unless it was asked for meanwhile
    }
  }

  func show(_ query: String = "") {
    if panel?.isVisible == true, panel?.alphaValue != 0, query.isEmpty { return close() }  // the same key puts it away
    opened += 1
    let mine = opened
    let front = manager.focusedID()
    let list = ServerWindow.list()
    model.commands = commands()
    model.windows = beside(windows(list, titles: [:], front: front))
    model.query = query
    model.find(keeping: nil)

    let p = panel ?? make()
    panel = p
    if let v = (manager.lastScreen ?? NSScreen.main)?.visibleFrame {
      p.setFrameOrigin(CGPoint(x: v.midX - p.frame.width / 2, y: v.maxY - v.height * 0.18 - p.frame.height))
    }
    let fresh = !p.isVisible || p.alphaValue == 0, still = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
    p.alphaValue = fresh && !still ? 0 : 1
    p.makeKeyAndOrderFront(nil)
    // SwiftUI gives the field the keyboard once, when the panel is made: typing in Settings since has lost it that
    if !(p.firstResponder is NSText), let field = p.contentView.flatMap(textField) { p.makeFirstResponder(field) }
    if fresh, !still {
      // up into place, as the film's words come: quickly enough not to be waited for
      let at = p.frame
      p.setFrame(at.offsetBy(dx: 0, dy: -14), display: true)
      // drawn before the clock starts: the first drawing takes about as long as the way up
      p.contentView?.layoutSubtreeIfNeeded()
      p.displayIfNeeded()
      CATransaction.flush()
      // on the next turn: begun in this one, the clock runs while the rest of the opening is still being done
      DispatchQueue.main.async {
        guard p.isVisible else { return }
        NSAnimationContext.runAnimationGroup { c in
          c.duration = 0.18
          c.timingFunction = CAMediaTimingFunction(controlPoints: 0.16, 1, 0.3, 1)
          p.animator().alphaValue = 1
          p.animator().setFrame(at, display: true)
        }
      }
    }
    if monitor == nil {
      monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [unowned self] in self.key($0) ? nil : $0 }
    }
    // the titles are for the apps to say, and a slow one must not hold the panel up: filled in as they come
    // but not while it is on its way up, which listing them again would hold still
    let ask = manager.prompt, up = DispatchTime.now() + (fresh && !still ? 0.2 : 0)
    DispatchQueue.global(qos: .userInitiated).async {
      let titles = Win.details(ask).mapValues(\.title)
      DispatchQueue.main.asyncAfter(deadline: max(up, .now())) {
        guard self.opened == mine, self.panel?.isVisible == true else { return }
        // still on the first row: the first may be another now. Moved off it: that one stays
        let moved = self.model.selected != self.model.found.first?.id
        self.model.windows = self.beside(self.windows(list, titles: titles, front: front))
        self.model.find(keeping: moved ? self.model.selected : nil)
      }
    }
  }

  /// What the panel would list, for a launcher to list instead: windows, the last used first, then commands.
  func items() -> [SearchItem] {
    let list = ServerWindow.list(), details = Win.details(manager.prompt)
    for (n, id) in manager.windowNumbers(list, details.compactMapValues(\.frame)) { manager.numbers[id] = n }
    return notices() + windows(list, titles: details.mapValues(\.title), front: manager.focusedID()) + commands()
  }

  private func textField(in view: NSView) -> NSTextField? {
    if let field = view as? NSTextField, field.isEditable { return field }
    return view.subviews.lazy.compactMap(self.textField).first
  }

  func close() {
    if let monitor { NSEvent.removeMonitor(monitor) }
    monitor = nil
    panel?.orderOut(nil)
  }

  private func choose() {
    let item = model.found.first { $0.id == model.selected }
    close()
    // once the keyboard is back with the window it was taken from
    if let item { DispatchQueue.main.async(execute: item.act) }
  }

  /// The keys that are the panel's, not the text field's. True when taken.
  private func key(_ e: NSEvent) -> Bool {
    guard let panel, e.window === panel, (panel.firstResponder as? NSTextView)?.hasMarkedText() != true else { return false }
    let control = e.modifierFlags.intersection(.deviceIndependentFlagsMask) == .control
    switch Int(e.keyCode) {
    case Hotkeys.keys["esc"]: close()
    case Hotkeys.keys["enter"], 76: choose()  // 76: the keypad's
    case Hotkeys.keys["down"]: model.step(1)
    case Hotkeys.keys["up"]: model.step(-1)
    case Hotkeys.keys["n"] where control: model.step(1)
    case Hotkeys.keys["p"] where control: model.step(-1)
    default: return false
    }
    return true
  }

  private func make() -> Panel {
    let p = Panel(
      contentRect: CGRect(x: 0, y: 0, width: 620, height: 420), styleMask: [.borderless, .nonactivatingPanel],
      backing: .buffered, defer: false)
    p.title = "Search"
    p.isReleasedWhenClosed = false
    p.isOpaque = false
    p.backgroundColor = .clear
    p.hasShadow = true
    p.level = .modalPanel
    p.hidesOnDeactivate = false
    p.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient, .ignoresCycle]
    p.contentView = NSHostingView(rootView: SearchView(model: model) { [unowned self] in self.choose() })
    NotificationCenter.default.addObserver(forName: NSWindow.didResignKeyNotification, object: p, queue: .main) {
      [unowned self] _ in self.close()
    }
    return p
  }

  // MARK: what there is to find

  /// What needs its user.
  func notices() -> [SearchItem] {
    manager.notices.all.map { n in
      var it = SearchItem(
        id: "notice \(n.number)", title: n.title, detail: n.detail, icon: placeIcon(["attend"]),
        words: "\(n.title) \(n.detail) needs you", command: "attend \(n.number)", app: n.window.flatMap { manager.wins[$0]?.pid }
      ) { manager.run("attend \(n.number)", reply: manager.tell) }
      it.isNotice = true
      return it
    }
  }

  /// With what needs its user second: Return with nothing typed still goes back to the window before this one.
  private func beside(_ windows: [SearchItem]) -> [SearchItem] {
    Array(windows.prefix(1)) + notices() + windows.dropFirst()
  }

  /// Every window Rejig knows of, the last used first, then those on other desktops it has not met,
  /// and the one in front last.
  private func windows(_ list: [ServerWindow], titles: [Int: String], front: Int?) -> [SearchItem] {
    let there = Set(list.map(\.number))
    let rank = Dictionary(manager.recent.enumerated().map { ($1, $0) }, uniquingKeysWith: { a, _ in a })
    let displays = NSScreen.screens.map(\.axFrame)
    let desktops = Set(manager.cache.values.joined().filter { Manager.isDesktop($0, displays) }.map(\.id))
    let known = manager.wins.keys.filter { id in !desktops.contains(id) && manager.numbers[id].map(there.contains) ?? true }
      .sorted { a, b in
        let (x, y) = (rank[a] ?? .max, rank[b] ?? .max)
        return x != y ? x < y : a < b
      }
    var last: [SearchItem] = []  // the window you are in: at the very end, after even those not met
    func item(_ id: String, _ app: String, _ title: String, _ pid: pid_t, _ number: CGWindowID?, _ n: Int?, _ act: @escaping () -> Void) -> SearchItem {
      SearchItem(
        id: id, title: title.isEmpty ? app : title,
        detail: [title.isEmpty ? "" : app, n.map { "Workspace \($0)" } ?? ""].filter { !$0.isEmpty }.joined(separator: " · "),
        icon: NSRunningApplication(processIdentifier: pid)?.icon, words: "\(app) \(title)",
        command: number.map { "reveal --window-id \($0)" }, app: pid, act: act)
    }
    let met = known.compactMap { id -> SearchItem? in
      guard let w = manager.wins[id] else { return nil }
      let number = manager.numbers[id]
      let n = number.flatMap { manager.spaces.desktop(of: $0) } ?? manager.desktop[id]
      let it = item("window \(id)", manager.names[id] ?? "", titles[id] ?? "", w.pid, number, n) { manager.reveal(id, number: number) }
      if id == front { last = [it] }
      return id == front ? nil : it
    }
    return met
      + manager.unmet(list, besides: Set(manager.numbers.values)).compactMap { w in
        // not on a desktop: an app's leftovers, kept but never shown
        guard let n = manager.spaces.desktop(of: w.number), !manager.spaces.shown.values.contains(n) else { return nil }
        return item("number \(w.number)", w.owner, w.title, w.pid, w.number, n) { manager.reveal(nil, number: w.number) }
      } + last
  }

  func commands() -> [SearchItem] {
    let config = manager.config, desktops = manager.spaces.desktops
    let main = config.commands("main").map { $0[0] }
    // service mode's do their one thing and leave the mode: from here there is no mode to leave
    let service = config.commands("service").map { $0[0] }
    let settings = ["General", "Appearance", "Keybindings", "Apps", "Tips", "Advanced"].map { "settings \($0)" }
    var met = Set(["search", "mode service", "mode main"])
    return (main + service + settings).filter { met.insert($0).inserted }.compactMap { command in
      let words = command.split(separator: " ")
      if words.count == 2, ["workspace", "move-node-to-workspace"].contains(words[0]), let n = Int(words[1]),
        desktops > 0, n > desktops
      { return nil }
      let name = title([command])
      let key = config.key("main", [command])
      return SearchItem(
        id: command, title: name, detail: words[0] == "snap" ? "Snap" : "", icon: placeIcon([command]), keys: keys(key),
        isCommand: true,
        // by its plain name or as it is written in the config
        words: name.lowercased() == command ? name : "\(name) \(command)", command: command
      ) { manager.run(command, reply: manager.tell) }
    }
  }
}

struct SearchView: View {
  @ObservedObject var model: SearchModel
  let choose: () -> Void
  @FocusState private var typing: Bool
  @Namespace private var rows
  @Environment(\.accessibilityReduceMotion) private var still

  var body: some View {
    VStack(spacing: 0) {
      HStack(spacing: 10) {
        Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
        TextField("Search windows and commands", text: $model.query).textFieldStyle(.plain).focused($typing)
      }
      .font(.system(size: 21, weight: .medium, design: .rounded))
      .padding(.horizontal, 18)
      .frame(height: 56)
      Divider()
      if model.found.isEmpty {
        Text(model.query.isEmpty ? "No windows open" : "Nothing matches").foregroundStyle(.secondary)
          .frame(maxWidth: .infinity, maxHeight: .infinity)
      } else {
        ScrollViewReader { scroll in
          ScrollView {
            LazyVStack(spacing: 2) { ForEach(model.found) { row($0) } }.padding(8)
          }
          .onChange(of: model.selected) { if let id = $0 { scroll.scrollTo(id) } }
        }
      }
    }
    .frame(width: 620, height: 420)
    // the welcome's night blue, over a little of what is behind
    .background(navy.opacity(0.82))
    .background(.ultraThinMaterial)
    .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
    .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).strokeBorder(.white.opacity(0.16), lineWidth: 1.5))
    .environment(\.colorScheme, .dark)
    .animation(still ? nil : .easeOut(duration: 0.12), value: model.selected)
    .onAppear { typing = true }
  }

  private func row(_ item: SearchItem) -> some View {
    let on = item.id == model.selected
    return HStack(spacing: 10) {
      Group {
        if let icon = item.icon {
          Image(nsImage: icon).resizable().aspectRatio(contentMode: .fit)
        } else {
          Image(systemName: "command").foregroundStyle(.secondary)
        }
      }
      .frame(width: 22, height: 22)
      Text(item.title).fontWeight(.medium).lineLimit(1).truncationMode(.middle)
      Spacer(minLength: 12)
      Text(item.detail).font(.callout).foregroundStyle(on ? .white.opacity(0.8) : .secondary).lineLimit(1).fixedSize()
      if item.isCommand {  // a column of its own, so what is beside it lines up
        Text(item.keys.joined()).font(.callout).foregroundStyle(on ? .white.opacity(0.8) : .secondary)
          .frame(minWidth: 56, alignment: .trailing)
      }
    }
    .foregroundStyle(on ? Color.white : .primary)
    .padding(.horizontal, 10)
    .frame(height: 36)
    .background {
      if on {  // one highlight, which slides from row to row
        RoundedRectangle(cornerRadius: 9, style: .continuous).fill(Color.accentColor).matchedGeometryEffect(id: "on", in: rows)
      }
    }
    .contentShape(Rectangle())
    .onTapGesture {
      model.selected = item.id
      choose()
    }
    .accessibilityElement(children: .combine)
    .accessibilityAddTraits(on ? [.isButton, .isSelected] : .isButton)
  }
}
