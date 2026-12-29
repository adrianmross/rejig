import AppKit
import Desktops
import TileCore

/// What `workspace undo` can take back.
enum DesktopChange {
  case removed([RemovedDesktop])  // in the order they went
  case added(Int)  // by Space id, like these
  case moved(CGWindowID, from: Int, to: Int, added: Bool)  // `added` if the desktop was made for it

  var undoing: String {
    switch self {
    case .removed: return "Undo remove"
    case .added: return "Undo new"
    case .moved: return "Undo move"
    }
  }
}

/// A desktop as it was before its removal.
struct RemovedDesktop {
  let display: CGDirectDisplayID
  let index: Int
  let showing: Bool
  let name: String?
  let windows: [CGWindowID: pid_t]
  let layout: Memory.Desk?
}

extension Manager {
  func watchMissionControl() {
    Task { @MainActor [unowned self] in
      self.missionControl.watch { open in
        self.missionControlOpen = open
        if open {
          self.mode = "main"
          self.targetTitle = nil  // it may have changed
        } else if !self.rearranging {
          // Desktops may have come or gone by mouse.
          self.spaces.spaceChanged()
          self.needsFullRefresh = true
          self.schedule()
        }
        self.bind()
      }
    }
  }

  var desktopKeysActive: Bool { missionControlOpen && config.missionControlKeys && !paused && !locked }

  func showKeyHints() {
    guard config.keyHints, !paused else { return keyHints.show([]) }
    guard desktopKeysActive else { return keyHints.show(mode == "main" ? [] : [.init(items: KeyHints.mode(config.modes[mode] ?? [:]))]) }
    // Halfway through a change the one before can look as if it couldn't be undone.
    let undo = rearranging ? desktopChanges.last : lastUndoable()
    let target = rearranging ? nil : missionControlTarget
    keyHints.show(
      KeyHints.missionControl(
        config.modes[Config.missionControl] ?? [:], main: config.modes["main"] ?? [:], window: target.map(describeTarget), undo: undo?.undoing,
        hasEmpty: !emptyDesktops().isEmpty), window: target?.frame)
    if followingPointer == nil {
      let timer = Timer(timeInterval: 0.1, repeats: true) { [unowned self] _ in self.followPointer() }
      RunLoop.main.add(timer, forMode: .common)
      followingPointer = timer
    }
  }

  /// Nothing says when the pointer reaches another window, or when Mission Control moves things.
  private func followPointer() {
    guard desktopKeysActive, config.keyHints else {
      followingPointer?.invalidate()
      followingPointer = nil
      return
    }
    let at = NSEvent.mouseLocation
    pointerRested = at == lastPointer ? pointerRested + 1 : 0
    lastPointer = at
    // With the pointer at rest, twice a second is enough.
    guard !rearranging, pointerRested < 5 || pointerRested % 5 == 0 else { return }
    let target = missionControlTarget
    keyHints.update(window: target.map { KeyHints.window(config.modes[Config.missionControl] ?? [:], main: config.modes["main"] ?? [:], describeTarget($0)) }, at: target?.frame)
  }

  typealias Target = (id: Int, frame: CGRect, alone: Bool)

  /// The window that commands act on in Mission Control, where none has focus: the one under the pointer, or else the
  /// one used last.
  var missionControlTarget: Target? {
    MainActor.assumeIsolated {
      guard let screen = desktopScreen, let display = screen.displayID, let space = spaces.shown[screen].flatMap(spaces.space) else { return nil }
      let ids = Dictionary(numbers.map { ($0.value, $0.key) }, uniquingKeysWith: { a, _ in a })
      let windows = missionControl.windows(on: display, space: space).compactMap { w in ids[w.id].map { (id: $0, frame: w.frame) } }
      let at = NSScreen.pointer
      guard let one = windows.last(where: { $0.frame.contains(at) }) ?? recent.lazy.compactMap({ id in windows.first { $0.id == id } }).first else { return nil }
      return (one.id, one.frame, windows.filter { wins[$0.id]?.pid == wins[one.id]?.pid }.count < 2)
    }
  }

  private func describeTarget(_ target: Target) -> KeyHints.Window {
    let app = names[target.id] ?? "Window", tiled = active.contains { $0.tree.enabled && $0.tree.contains(target.id) }
    guard !target.alone, let w = wins[target.id], !unresponsive.contains(w.pid) else { return .init(title: app, tiled: tiled) }
    if targetTitle?.id != target.id { targetTitle = (target.id, w.get(kAXTitleAttribute) ?? "") }
    return .init(title: KeyHints.name(app, targetTitle?.title ?? ""), tiled: tiled)
  }

  // MARK: commands

  func addDesktop(_ call: Call) -> Outcome {
    guard let display = desktopScreen?.displayID else { return .failed("no display to add a desktop to") }
    return rearrange(call) {
      if let new = try await self.addedDesktop(on: display) { self.desktopChanges.append(.added(new)) }
    }
  }

  func removeDesktop(_ call: Call) -> Outcome {
    spaces.refresh()
    guard let n = call.number ?? desktopScreen.flatMap({ spaces.shown[$0] }) else { return .failed("no desktop to remove here") }
    guard let desktop = spaces.place(n), let row = row(of: n) else { return .failed("no desktop \(n)") }
    guard row.count > 1 else { return .failed("a display keeps at least one desktop") }
    return rearrange(call) {
      try await self.missionControl.whileOpen(on: desktop.display) {
        let record = self.record(n, desktop)
        let here = self.shown(on: desktop.display)
        let beside = n > row.lowerBound ? n - 1 : n + 1
        // macOS sends the windows to the first desktop itself.
        if !record.windows.isEmpty, beside != row.lowerBound, let target = self.spaces.place(beside) {
          try await self.showInside(n)
          _ = try await self.move(Set(record.windows.keys), from: desktop, to: target)
        }
        let back = here.map { $0 == n ? beside : $0 }.flatMap(self.spaces.space)
        try await self.missionControl.remove(desktop)
        self.desktopChanges.append(.removed([record]))
        self.spaces.refresh()
        if let back, let to = self.spaces.number(of: back) { try await self.showInside(to) }
      }
    }
  }

  private func fullDesktops() -> Set<Int> { spaces.occupied(by: unseenWindows(ServerWindow.list(), besides: []).map(\.number)) }

  /// Those that `remove-empty` takes: not showing, and without a name.
  private func emptyDesktops() -> [Int] {
    spaces.refresh()
    let full = fullDesktops()
    return spaces.ranges.values.joined().filter { !full.contains($0) && !spaces.shown.values.contains($0) && spaces.name(of: $0) == nil }
  }

  func removeEmptyDesktops(_ call: Call) -> Outcome {
    let empty = emptyDesktops()
    guard !empty.isEmpty else { return .failed("no empty desktops") }
    guard let display = empty.first.flatMap(spaces.place)?.display else { return .failed("no empty desktops") }
    return rearrange(call) {
      var gone: [RemovedDesktop] = []
      defer { if !gone.isEmpty { self.desktopChanges.append(.removed(gone)) } }
      try await self.missionControl.whileOpen(on: display) {
        // From the last one, so that the numbers of the others stay right.
        for n in empty.sorted(by: >) {
          guard let desktop = self.spaces.place(n) else { continue }
          let record = self.record(n, desktop)
          guard record.windows.isEmpty else { continue }
          try await self.missionControl.remove(desktop)
          gone.append(record)
        }
      }
    }
  }

  func undoDesktops(_ call: Call) -> Outcome {
    guard let last = lastUndoable() else { return .failed("nothing to undo") }
    switch last {
    case .removed(let desktops):
      guard let display = desktops.last?.display, NSScreen.screens.contains(where: { $0.displayID == display }) else {
        return .failed("its display is not connected")
      }
      return rearrange(call) {
        self.desktopChanges.removeLast()
        var left = desktops
        do {
          try await self.missionControl.whileOpen(on: display) {
            while let old = left.last {
              guard let new = try await self.addedDesktop(on: display) else { throw MissionControl.Failure.refused }
              left.removeLast()
              try await self.refill(new, as: old)
            }
          }
        } catch {
          if !left.isEmpty { self.desktopChanges.append(.removed(left)) }
          throw error
        }
      }
    case .added(let space):
      guard let desktop = spaces.number(of: space).flatMap(spaces.place) else { return .failed("nothing to undo") }
      return rearrange(call) {
        try await self.missionControl.remove(desktop)
        self.desktopChanges.removeLast()
      }
    case .moved(let window, let from, let to, let added):
      guard let n = spaces.number(of: to), let source = spaces.place(n), let target = spaces.number(of: from).flatMap(spaces.place) else {
        return .failed("nothing to undo")
      }
      return rearrange(call) {
        try await self.missionControl.whileOpen(on: source.display) {
          let here = self.shown(on: source.display).flatMap(self.spaces.space)
          try await self.showInside(n)
          guard try await self.move([window], from: source, to: target).isEmpty else { throw Refused(why: "the window did not go back") }
          self.desktopChanges.removeLast()
          self.spaces.refresh()
          let emptied = added && !self.fullDesktops().contains(n)
          if emptied { try await self.missionControl.remove(source) }
          self.spaces.refresh()
          if let back = (emptied && here == to ? from : here).flatMap(self.spaces.number) { try await self.showInside(back) }
        }
      }
    }
  }

  /// Forgets changes that can't be undone any more.
  private func lastUndoable() -> DesktopChange? {
    spaces.refresh()
    while let last = desktopChanges.last {
      switch last {
      case .removed: return last
      case .added(let space):
        if let n = spaces.number(of: space), (row(of: n)?.count ?? 0) > 1, !fullDesktops().contains(n) { return last }
      case .moved(let window, let from, let to, _):
        if spaces.isOn(to, window), let a = spaces.number(of: from).flatMap(spaces.place), let b = spaces.number(of: to).flatMap(spaces.place),
          a.display == b.display
        { return last }
      }
      desktopChanges.removeLast()
    }
    return nil
  }

  /// Makes a new desktop what a removed one was. Mission Control has to be open.
  @MainActor private func refill(_ new: Int, as old: RemovedDesktop) async throws {
    let here = shown(on: old.display).flatMap(spaces.space)
    if let n = spaces.number(of: new), let uuid = spaces.uuid(of: n) { DesktopNames.set(old.name, uuid) }
    if let desktop = spaces.number(of: new).flatMap(spaces.place), old.index < desktop.count {
      // At the end of the row is good enough if this fails.
      try? await missionControl.reorder(desktop, to: old.index) {
        self.spaces.refresh()
        return self.spaces.number(of: new).flatMap(self.spaces.place)?.index
      }
    }
    // `recall` lays the windows out when the desktop is shown.
    if let layout = old.layout {
      remembered.desks[new] = layout
      for (window, pid) in old.windows { remembered.owners[Int(window)] = pid }
    }
    let alive = Set(ServerWindow.list().filter { old.windows[$0.number] == $0.pid }.map(\.number))
    for (space, windows) in Dictionary(grouping: alive, by: { self.spaces.desktop(of: $0).flatMap(self.spaces.space) }) {
      spaces.refresh()
      guard let space, space != new, let from = spaces.number(of: space), let source = spaces.place(from),
        let target = spaces.number(of: new).flatMap(spaces.place), source.display == target.display
      else { continue }
      try await showInside(from)
      _ = try await move(Set(windows), from: source, to: target)
    }
    spaces.refresh()
    if let n = (old.showing ? new : here).flatMap(spaces.number) { try await showInside(n) }
  }

  func moveToNewDesktop(_ call: Call) -> Outcome {
    spaces.refresh()
    guard let id = call.id, let window = numbers[id] ?? windowNumbers().first(where: { $0.value == id })?.key else { return .failed("no window to move") }
    guard let n = spaces.desktop(of: window), let source = spaces.place(n) else { return .failed("this window is not on one desktop") }
    let stay = call.flags["--stay"] != nil
    return rearrange(call) {
      try await self.missionControl.whileOpen(on: source.display) {
        let here = self.shown(on: source.display)
        guard let new = try await self.addedDesktop(on: source.display), let target = self.spaces.number(of: new).flatMap(self.spaces.place),
          let from = self.spaces.place(n)
        else { throw MissionControl.Failure.refused }
        try await self.showInside(n)
        if try await !self.move([window], from: from, to: target).isEmpty {
          try? await self.missionControl.remove(target)
          throw Refused(why: "the window did not go to a new desktop")
        }
        self.desktopChanges.append(.moved(window, from: source.space, to: new, added: true))
        if stay {
          if let here { try await self.showInside(here) }
        } else {
          try await self.missionControl.show(target)
        }
      }
      if !stay { self.activate(id) }
    }
  }

  /// Drags the window's thumbnail, and stays in Mission Control on the same desktop.
  func sendInside(_ call: Call) -> Outcome {
    spaces.refresh()
    guard let n = call.number, let id = call.id, let window = numbers[id] else { return .failed("no window to move") }
    guard let target = spaces.place(n) else { return .failed(noDesktop(n)) }
    guard let from = spaces.desktop(of: window), let source = spaces.place(from) else { return .failed("this window is not on one desktop") }
    guard from != n else { return .failed("the window is on desktop \(n) already") }
    guard source.display == target.display else { return .failed("desktop \(n) is on another display, where Mission Control can't send windows") }
    return rearrange(call) {
      try await self.missionControl.whileOpen(on: source.display) {
        let here = self.shown(on: source.display)
        try await self.showInside(from)
        guard try await self.move([window], from: source, to: target).isEmpty else { throw Refused(why: "the window did not go to desktop \(n)") }
        self.desktopChanges.append(.moved(window, from: source.space, to: target.space, added: false))
        if let here { try await self.showInside(here) }
      }
    }
  }

  func nameDesktop(_ call: Call) -> Outcome {
    spaces.refresh()
    var rest = Array(call.words.dropFirst(2))
    let numbered = rest.first.flatMap(Int.init)
    if numbered != nil { rest.removeFirst() }
    guard let screen = desktopScreen, let n = numbered ?? spaces.shown[screen], let uuid = spaces.uuid(of: n) else {
      return .failed(numbered.map { "no desktop \($0)" } ?? "no desktop to name here")
    }
    let text = rest.joined(separator: " ").replacingOccurrences(of: "\u{A0}", with: " ")
    if call.flags["--clear"] != nil || !text.isEmpty {
      DesktopNames.set(text, uuid)
      onChange()
      return .done()
    }
    Task { @MainActor in
      await missionControl.close()  // it takes the keyboard
      namePrompt.ask("Name for desktop \(n)", was: DesktopNames.name(uuid) ?? "", on: screen) {
        DesktopNames.set($0, uuid)
        self.onChange()
      }
    }
    return .done()
  }

  /// Goes to a desktop from inside Mission Control, which macOS's own shortcuts leave open.
  func showDesktop(_ n: Int, _ call: Call) -> Outcome {
    guard let desktop = spaces.place(n) else { return .failed("no desktop \(n)") }
    Task { @MainActor in
      do {
        try await missionControl.show(desktop)
        call.finish(nil)
      } catch { call.finish(reason(error)) }
    }
    return .later
  }

  // MARK: steps

  private struct Refused: Error { let why: String }

  private func reason(_ error: Error) -> String { (error as? MissionControl.Failure)?.rawValue ?? (error as? Refused)?.why ?? "\(error)" }

  /// Holds the layout still meanwhile, since windows and desktops are on the move.
  private func rearrange(_ call: Call, _ work: @escaping @MainActor () async throws -> Void) -> Outcome {
    guard !rearranging else { return .failed("desktops are still being rearranged") }
    rearranging = true
    if missionControlOpen { showKeyHints() }
    let renumber = spaces.renumbering()
    Task { @MainActor in
      var failure: String?
      do { try await work() } catch { failure = reason(error) }
      rearranging = false
      renumber()
      needsFullRefresh = true
      schedule()
      if missionControlOpen { showKeyHints() }  // there may be something else to undo now
      onChange()
      call.finish(failure)
    }
    return .later
  }

  private func record(_ n: Int, _ desktop: MissionControl.Desktop) -> RemovedDesktop {
    let windows = unseenWindows(ServerWindow.list(), besides: []).filter { spaces.desktop(of: $0.number) == n }
    let tree = trees[desktop.space]
    let shape = tree?.shape { self.numbers[$0].map(Int.init) }
    return RemovedDesktop(
      display: desktop.display, index: desktop.index, showing: spaces.shown.values.contains(n), name: spaces.name(of: n),
      windows: Dictionary(windows.map { ($0.number, $0.pid) }, uniquingKeysWith: { a, _ in a }),
      layout: tree.flatMap { tree in shape.map { .init(enabled: tree.enabled, shape: $0) } } ?? remembered.desks[desktop.space])
  }

  /// The new desktop's Space id.
  @MainActor private func addedDesktop(on display: CGDirectDisplayID) async throws -> Int? {
    spaces.refresh()
    let before = spaces.all
    try await missionControl.add(on: display)
    spaces.refresh()
    return spaces.all.subtracting(before).first
  }

  @MainActor private func move(_ windows: Set<CGWindowID>, from: MissionControl.Desktop, to: MissionControl.Desktop) async throws -> Set<CGWindowID> {
    try await missionControl.move(windows, from: from, to: to) { window in
      if let w = self.numbers.first(where: { $0.value == window }).flatMap({ self.wins[$0.key] }) { AXUIElementPerformAction(w.el, kAXRaiseAction as CFString) }
    } arrived: { self.spaces.isOn(to.space, $0) }
  }

  /// Shows a desktop and leaves Mission Control open.
  @MainActor private func showInside(_ n: Int) async throws {
    guard let desktop = spaces.place(n), shown(on: desktop.display) != n else { return }
    if spaces.pressShortcut(n) {
      for _ in 0..<30 {
        try? await Task.sleep(nanoseconds: 40_000_000)
        spaces.refresh()
        if spaces.isShowing(desktop.space) { return }
      }
    }
    // Without a shortcut the only way is through its thumbnail, which closes Mission Control.
    try await missionControl.show(desktop)
    try await missionControl.ready(on: desktop.display)
  }

  private func shown(on display: CGDirectDisplayID) -> Int? {
    spaces.ranges.values.joined().first { n in spaces.space(of: n).map(spaces.isShowing) == true && spaces.place(n)?.display == display }
  }

  private func row(of n: Int) -> Range<Int>? { spaces.ranges.values.first { $0.contains(n) } }

  /// In Mission Control no window has focus, so the pointer says which display is meant.
  var desktopScreen: NSScreen? {
    let pointed = missionControlOpen ? NSScreen.screens.first { $0.frame.contains(NSEvent.mouseLocation) } : nil
    return pointed ?? lastScreen ?? NSScreen.screens.first
  }
}

extension Spaces {
  func place(_ n: Int) -> MissionControl.Desktop? {
    guard let at = position(to: n), let display = at.screen.displayID, let space = space(of: n) else { return nil }
    return .init(display: display, index: at.to, count: at.count, space: space)
  }
}

extension NSScreen {
  var displayID: CGDirectDisplayID? { deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? CGDirectDisplayID }
}
