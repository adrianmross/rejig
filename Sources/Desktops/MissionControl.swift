import AppKit

/// Adds, removes, shows and reorders desktops, and moves windows between them, by using Mission Control the way a
/// person does: pressing its buttons through Accessibility and dragging its thumbnails. macOS has no API for it.
/// Needs the Accessibility permission.
@MainActor
public final class MissionControl {
  public enum Failure: String, Error {
    case didNotOpen = "Mission Control did not open"
    case unknownRow = "Mission Control shows other desktops than expected"
    case refused = "Mission Control did not take it"
  }

  /// `index` is the position in the display's row, from 0. `index` and `count` include full-screen Spaces.
  public struct Desktop: Equatable {
    public let display: CGDirectDisplayID
    public let index: Int
    public let count: Int
    public let space: Int  // the window server's id

    public init(display: CGDirectDisplayID, index: Int, count: Int, space: Int) {
      (self.display, self.index, self.count, self.space) = (display, index, count, space)
    }
  }

  public nonisolated init() {}

  // MARK: opening

  public var isOpen: Bool { !displays().isEmpty }

  /// Where the row of desktops ends, in Accessibility's coordinates.
  public func barBottom(on display: CGDirectDisplayID) -> CGFloat? { bar(display).map(\.frame.maxY).flatMap { $0 > 0 ? $0 : nil } }

  public func open() { if !isOpen { toggle() } }

  public func close() async {
    guard isOpen else { return }
    toggle()
    _ = await wait(1) { !self.isOpen }
  }

  private func toggle() {
    typealias Send = @convention(c) (CFString, Int32) -> Void
    guard let send = dlsym(UnsafeMutableRawPointer(bitPattern: -2), "CoreDockSendNotification") else { return }  // RTLD_DEFAULT
    unsafeBitCast(send, to: Send.self)("com.apple.expose.awake" as CFString, 0)
  }

  /// Opens Mission Control for `work` and closes it afterwards, unless it was open already.
  public func whileOpen<T>(on display: CGDirectDisplayID, _ work: @MainActor () async throws -> T) async throws -> T {
    let wasOpen = isOpen
    try await ready(on: display)
    do {
      let out = try await work()
      if !wasOpen { await close() }
      return out
    } catch {
      if !wasOpen { await close() }
      throw error
    }
  }

  /// Opens it if needed, and waits until it can be used.
  public func ready(on display: CGDirectDisplayID) async throws {
    let wasOpen = isOpen
    if !wasOpen { toggle() }
    guard await wait(2, { !self.row(display).isEmpty }) else {
      await close()
      throw Failure.didNotOpen
    }
    // It ignores a second toggle while its opening animation runs.
    if !wasOpen { await rest(0.4) }
  }

  private func rest(_ seconds: Double) async { try? await Task.sleep(nanoseconds: UInt64(seconds * 1e9)) }

  private func wait(_ seconds: Double, _ test: () -> Bool) async -> Bool {
    let end = Date() + seconds
    while !test() {
      guard Date() < end else { return false }
      await rest(0.03)
    }
    return true
  }

  // MARK: desktops

  public func add(on display: CGDirectDisplayID) async throws {
    try await whileOpen(on: display) {
      let before = row(display).count
      guard let button = bar(display, "mc.spaces.add"), button.perform(kAXPressAction), await wait(1, { self.row(display).count > before })
      else { throw Failure.refused }
    }
  }

  /// macOS sends its windows to the first desktop in the row.
  public func remove(_ desktop: Desktop) async throws {
    try await whileOpen(on: desktop.display) {
      guard try thumbnail(desktop).perform("AXRemoveDesktop"), await wait(1, { self.row(desktop.display).count < desktop.count })
      else { throw Failure.refused }
    }
  }

  /// Also closes Mission Control.
  public func show(_ desktop: Desktop) async throws {
    try await ready(on: desktop.display)
    guard try thumbnail(desktop).perform(kAXPressAction), await wait(1, { !self.isOpen }) else { throw Failure.refused }
  }

  /// Fails if the row isn't the one the caller knows, since `index` may then be another desktop.
  private func thumbnail(_ desktop: Desktop) throws -> AXUIElement {
    let row = row(desktop.display)
    guard row.count == desktop.count, row.indices.contains(desktop.index) else { throw Failure.unknownRow }
    return row[desktop.index]
  }

  // MARK: dragging

  /// Drags a desktop to another position. `position` tells where it is now.
  public func reorder(_ desktop: Desktop, to index: Int, position: () -> Int?) async throws {
    guard index != desktop.index else { return }
    try await whileOpen(on: desktop.display) {
      _ = try thumbnail(desktop)
      try await Hand.using { hand in
        var now = desktop.index
        // A long way can end a place short.
        for _ in 0..<3 {
          try await drag(desktop.display, from: now, to: index, hand)
          if await wait(1.2, { position() == index }) { return }
          guard let landed = position() else { break }
          now = landed
        }
        throw Failure.refused
      }
    }
  }

  private func drag(_ display: CGDirectDisplayID, from: Int, to: Int, _ hand: Hand) async throws {
    guard self.row(display).indices.contains(from) else { throw Failure.unknownRow }
    // Resting on the bar expands it, and only then can a thumbnail be picked up where it is drawn.
    hand.move(to: CGPoint(x: drawn(self.row(display)[from]).x, y: 45))
    guard await expanded(display) else { throw Failure.refused }
    let row = self.row(display)
    guard row.indices.contains(from), row.indices.contains(to) else { throw Failure.unknownRow }
    let over = drawn(row[to])
    hand.move(to: drawn(row[from]))
    await rest(0.03)
    hand.press()
    await rest(0.04)
    // Past the other one, so that it gives way.
    await glide(hand, to: CGPoint(x: over.x + (to > from ? 20 : -20), y: over.y), steps: 12)
    await rest(0.25)
    hand.letGo()
  }

  /// Drags windows from the desktop that is showing to another one on the same display. Returns those left behind.
  ///
  /// Windows of one app can be stacked, and a drag takes the front one of a stack. `raise` should bring a window to
  /// the front, and `arrived` tell whether it is on the new desktop.
  public func move(
    _ windows: Set<CGWindowID>, from: Desktop, to: Desktop, raise: (CGWindowID) -> Void, arrived: (CGWindowID) -> Bool
  ) async throws -> Set<CGWindowID> {
    try await whileOpen(on: from.display) {
      _ = try thumbnail(to)
      return try await Hand.using { hand in
        var left = windows, raised = Set<CGWindowID>(), failures = 0
        while !left.isEmpty, failures < 2 {
          await settled { self.thumbnails(from) }
          let here = thumbnails(from)
          var front: [String: CGWindowID] = [:]
          for t in here { front[t.identifier] = t.window }
          guard let next = here.last(where: { t in t.window.map { left.contains($0) && front[t.identifier] == $0 } ?? false }),
            let window = next.window
          else {
            guard let behind = here.compactMap(\.window).last(where: { left.contains($0) && !raised.contains($0) }) else { break }
            raised.insert(behind)
            raise(behind)
            await rest(0.3)
            continue
          }
          try await drag(next, to: to, hand)
          if await wait(1.5, { arrived(window) }) { left.remove(window) } else { failures += 1 }
        }
        return left
      }
    }
  }

  private func drag(_ thumb: AXUIElement, to desktop: Desktop, _ hand: Hand) async throws {
    let f = thumb.frame
    hand.move(to: CGPoint(x: f.midX, y: f.midY))
    await rest(0.03)
    hand.press()
    await rest(0.04)
    await glide(hand, to: CGPoint(x: drawn(try thumbnail(desktop)).x, y: 45), steps: 8)
    guard await expanded(desktop.display) else { return hand.letGo() }
    await glide(hand, to: drawn(try thumbnail(desktop)), steps: 3)
    await rest(0.08)
    hand.letGo()
  }

  private func glide(_ hand: Hand, to: CGPoint, steps: Int) async {
    let from = hand.at
    for step in 1...steps {
      let p = CGFloat(step) / CGFloat(steps)
      hand.move(to: CGPoint(x: from.x + (to.x - from.x) * p, y: from.y + (to.y - from.y) * p))
      await rest(0.008)
    }
  }

  /// The bar shows only names until the pointer is on it.
  private func expanded(_ display: CGDirectDisplayID) async -> Bool {
    let isExpanded = await wait(1.5) { (self.bar(display)?.frame.height ?? 0) > 100 }
    if isExpanded { await settled { self.row(display) } }
    return isExpanded
  }

  private func settled(_ elements: () -> [AXUIElement]) async {
    var last = elements().map(\.frame)
    for _ in 0..<30 {
      await rest(0.03)
      let now = elements().map(\.frame)
      if now == last { return }
      last = now
    }
  }

  /// A desktop's thumbnail is drawn around the top left corner of the frame it reports (macOS 27.2).
  private func drawn(_ thumbnail: AXUIElement) -> CGPoint { thumbnail.frame.origin }

  private func thumbnails(_ desktop: Desktop) -> [AXUIElement] { thumbnails(on: desktop.display, space: desktop.space) }

  private func thumbnails(on id: CGDirectDisplayID, space: Int) -> [AXUIElement] {
    // Windows of every desktop are listed, as "<bundle id>.space.<space id>", the front one last.
    display(id)?.children.filter { $0.identifier.hasSuffix(".space.\(space)") } ?? []
  }

  /// The windows of the desktop showing on a display, and where they are drawn, in Accessibility's coordinates. The
  /// front one is last.
  public func windows(on display: CGDirectDisplayID, space: Int) -> [(id: CGWindowID, frame: CGRect)] {
    thumbnails(on: display, space: space).compactMap { t in t.window.map { ($0, t.frame) } }
  }

  // MARK: its elements

  /// WindowManager draws Mission Control on macOS 27, the Dock did before.
  private func displays() -> [AXUIElement] {
    for owner in ["com.apple.WindowManager", "com.apple.dock"] {
      guard let app = NSRunningApplication.runningApplications(withBundleIdentifier: owner).first else { continue }
      let element = AXUIElementCreateApplication(app.processIdentifier)
      AXUIElementSetMessagingTimeout(element, 0.25)
      let children = element.children
      let found = (children + children.filter { $0.identifier == "mc" }.flatMap(\.children)).filter { $0.identifier == "mc.display" }
      if !found.isEmpty { return found }
    }
    return []
  }

  private func display(_ id: CGDirectDisplayID) -> AXUIElement? {
    let all = displays()
    return all.first { ($0.value("AXDisplayID") as? NSNumber)?.uint32Value == id } ?? (all.count == 1 ? all[0] : nil)
  }

  private func bar(_ id: CGDirectDisplayID) -> AXUIElement? { display(id)?.children.first { $0.identifier == "mc.spaces" } }

  private func bar(_ id: CGDirectDisplayID, _ part: String) -> AXUIElement? { bar(id)?.children.first { $0.identifier == part } }

  private func row(_ display: CGDirectDisplayID) -> [AXUIElement] { bar(display, "mc.spaces.list")?.children ?? [] }

  // MARK: noticing it

  private var sentinel: NSPanel?
  private var observers: [NSObjectProtocol] = []
  private var closing: Timer?
  private var changed: ((Bool) -> Void)?
  private var known = false

  /// Calls back when Mission Control opens or closes, however that happened. It sends no notification of its
  /// own, but it hides transient windows, so an invisible one tells.
  public func watch(_ changed: @escaping (Bool) -> Void) {
    self.changed = changed
    guard sentinel == nil else { return }
    let w = NSPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
    w.isReleasedWhenClosed = false
    w.isOpaque = false
    w.backgroundColor = .clear
    w.hasShadow = false
    w.ignoresMouseEvents = true
    w.hidesOnDeactivate = false
    w.level = .screenSaver  // nothing may cover it
    w.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient, .ignoresCycle]
    sentinel = w
    place()
    w.orderFrontRegardless()
    let center = NotificationCenter.default
    observers = [
      center.addObserver(forName: NSWindow.didChangeOcclusionStateNotification, object: w, queue: .main) { [unowned self] _ in
        Task { @MainActor in
          // Its elements appear a moment after the window is hidden.
          if await self.wait(0.6, { self.isOpen != self.known }) { self.update() }
        }
      },
      center.addObserver(forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main) { [unowned self] _ in MainActor.assumeIsolated { self.place() } },
    ]
  }

  private func place() {
    guard let origin = NSScreen.screens.first?.frame.origin else { return }
    sentinel?.setFrame(CGRect(x: origin.x + 1, y: origin.y + 1, width: 4, height: 4), display: true)
  }

  private func update() {
    let now = isOpen
    guard now != known else { return }
    known = now
    closing?.invalidate()
    // Whoever takes plain keys while it is open must not keep them, so closing doesn't rely on the window alone.
    closing = now ? Timer.scheduledTimer(withTimeInterval: 0.2, repeats: true) { [unowned self] _ in MainActor.assumeIsolated { self.update() } } : nil
    changed?(now)
  }
}

extension AXUIElement {
  fileprivate func value(_ name: String) -> AnyObject? {
    var v: AnyObject?
    AXUIElementCopyAttributeValue(self, name as CFString, &v)
    return v
  }
  fileprivate var children: [AXUIElement] { value(kAXChildrenAttribute) as? [AXUIElement] ?? [] }
  fileprivate var frame: CGRect {
    var r = CGRect.zero
    if let v = value("AXFrame"), CFGetTypeID(v) == AXValueGetTypeID() { AXValueGetValue(v as! AXValue, .cgRect, &r) }
    return r
  }
  /// The window a thumbnail stands for.
  fileprivate var window: CGWindowID? { (value("wid") as? NSNumber)?.uint32Value }
  fileprivate var identifier: String { value(kAXIdentifierAttribute) as? String ?? "" }
  fileprivate func perform(_ action: String) -> Bool { AXUIElementPerformAction(self, action as CFString) == .success }
}
