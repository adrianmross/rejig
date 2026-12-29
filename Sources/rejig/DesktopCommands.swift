import AppKit
import Desktops
import TileCore

/// A desktop as it was before its removal, for `workspace undo`.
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
    if desktopKeysActive {
      let app = lastShowing.flatMap { wins[$0]?.pid }.flatMap { NSRunningApplication(processIdentifier: $0) }?.localizedName
      keyHints.show(KeyHints.missionControl(config.modes[Config.missionControl] ?? [:], main: config.modes["main"] ?? [:], app: app))
    } else {
      keyHints.show(mode == "main" ? [] : [.init(items: KeyHints.mode(config.modes[mode] ?? [:]))])
    }
  }

  /// In Mission Control no window has focus, so commands take the one used last.
  var lastShowing: Int? { recent.first { id in numbers[id].flatMap(spaces.desktop).map(spaces.shown.values.contains) ?? false } }

  // MARK: commands

  func addDesktop(_ call: Call) -> Outcome {
    guard let display = desktopScreen?.displayID else { return .failed("no display to add a desktop to") }
    return rearrange(call) { try await self.missionControl.add(on: display) }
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
        self.removedDesktops.append(record)
        self.spaces.refresh()
        if let back, let to = self.spaces.number(of: back) { try await self.showInside(to) }
      }
    }
  }

  func removeEmptyDesktops(_ call: Call) -> Outcome {
    spaces.refresh()
    let full = spaces.occupied(by: unseenWindows(ServerWindow.list(), besides: []).map(\.number))
    let empty = spaces.ranges.values.joined().filter { !full.contains($0) && !spaces.shown.values.contains($0) && spaces.name(of: $0) == nil }
    guard !empty.isEmpty else { return .failed("no empty desktops") }
    guard let display = empty.first.flatMap(spaces.place)?.display else { return .failed("no empty desktops") }
    return rearrange(call) {
      try await self.missionControl.whileOpen(on: display) {
        // From the last one, so that the numbers of the others stay right.
        for n in empty.sorted(by: >) {
          guard let desktop = self.spaces.place(n) else { continue }
          let record = self.record(n, desktop)
          guard record.windows.isEmpty else { continue }
          try await self.missionControl.remove(desktop)
          self.removedDesktops.append(record)
        }
      }
    }
  }

  func undoRemoval(_ call: Call) -> Outcome {
    guard let old = removedDesktops.last else { return .failed("no removed desktop to bring back") }
    guard NSScreen.screens.contains(where: { $0.displayID == old.display }) else { return .failed("its display is not connected") }
    return rearrange(call) {
      try await self.missionControl.whileOpen(on: old.display) {
        let here = self.shown(on: old.display).flatMap(self.spaces.space)
        guard let new = try await self.addedDesktop(on: old.display) else { throw MissionControl.Failure.refused }
        self.removedDesktops.removeLast()
        if let n = self.spaces.number(of: new), let uuid = self.spaces.uuid(of: n) { DesktopNames.set(old.name, uuid) }
        if let desktop = self.spaces.number(of: new).flatMap(self.spaces.place), old.index < desktop.count {
          // At the end of the row is good enough if this fails.
          try? await self.missionControl.reorder(desktop, to: old.index) {
            self.spaces.refresh()
            return self.spaces.number(of: new).flatMap(self.spaces.place)?.index
          }
        }
        // `recall` lays the windows out when the desktop is shown.
        if let layout = old.layout {
          self.remembered.desks[new] = layout
          for (window, pid) in old.windows { self.remembered.owners[Int(window)] = pid }
        }
        let alive = Set(ServerWindow.list().filter { old.windows[$0.number] == $0.pid }.map(\.number))
        for (space, windows) in Dictionary(grouping: alive, by: { self.spaces.desktop(of: $0).flatMap(self.spaces.space) }) {
          self.spaces.refresh()
          guard let space, space != new, let from = self.spaces.number(of: space), let source = self.spaces.place(from),
            let target = self.spaces.number(of: new).flatMap(self.spaces.place), source.display == target.display
          else { continue }
          try await self.showInside(from)
          _ = try await self.move(Set(windows), from: source, to: target)
        }
        self.spaces.refresh()
        if let n = (old.showing ? new : here).flatMap(self.spaces.number) { try await self.showInside(n) }
      }
    }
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
        if stay {
          if let here { try await self.showInside(here) }
        } else {
          try await self.missionControl.show(target)
        }
      }
      if !stay { self.activate(id) }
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
    let renumber = spaces.renumbering()
    Task { @MainActor in
      var failure: String?
      do { try await work() } catch { failure = reason(error) }
      rearranging = false
      renumber()
      needsFullRefresh = true
      schedule()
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
