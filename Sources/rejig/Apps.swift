import AppKit

/// Apps by name: going to one, and the workspaces they belong to.
enum Apps {
  /// The names an app may be called by in the config: its bundle ID, its name here, and its file's.
  static func names(_ app: NSRunningApplication) -> [String] {
    [app.bundleIdentifier, app.localizedName, app.bundleURL?.deletingPathExtension().lastPathComponent].compactMap { $0 }
  }

  static func running(_ name: String) -> NSRunningApplication? {
    let all = NSWorkspace.shared.runningApplications.filter { app in names(app).contains { $0.caseInsensitiveCompare(name) == .orderedSame } }
    // helpers can share a name with the app they help
    return all.first { $0.activationPolicy == .regular } ?? all.first
  }

  /// Where an app is on this Mac, by bundle ID or name.
  static func find(_ name: String) -> URL? {
    if let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: name) { return url }
    let home = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Applications").path
    // a name is a name, not a way to somewhere else
    guard !name.contains("/") else { return nil }
    return ["/Applications", home, "/System/Applications", "/System/Applications/Utilities", "/Applications/Utilities", "/System/Library/CoreServices"]
      .map { URL(fileURLWithPath: $0).appendingPathComponent("\(name).app") }
      .first { FileManager.default.fileExists(atPath: $0.path) }
  }

  private static var called: [String: String] = [:]
  /// "com.apple.Safari" -> "Safari"; a name stays as it is written.
  static func title(_ name: String) -> String {
    if let known = called[name] { return known }
    let out = NSWorkspace.shared.urlForApplication(withBundleIdentifier: name)?.deletingPathExtension().lastPathComponent ?? name
    called[name] = out
    return out
  }

  static func launch(_ url: URL, then: @escaping (String?) -> Void = { _ in }) {
    NSWorkspace.shared.openApplication(at: url, configuration: .init()) { _, error in
      DispatchQueue.main.async { then(error?.localizedDescription) }
    }
  }
}

extension Manager {
  /// Goes to an app: its window last used, on whatever desktop; again, its next one. Opened if it is not running,
  /// on the workspace it is for. With `toggle`, one already in front is hidden instead.
  func open(_ name: String, toggle: Bool, then: @escaping (String?) -> Void) {
    guard let app = Apps.running(name) else {
      guard let url = Apps.find(name) else { return then("no app called \(name)") }
      let file = url.deletingPathExtension().lastPathComponent
      spaces.refresh()
      guard let n = config.home(of: [name, file, Bundle(url: url)?.bundleIdentifier].compactMap { $0 }), !spaces.shown.values.contains(n),
        spaces.exists(n), spaces.switchTo(n, then: { _ in Apps.launch(url, then: then) })
      else { return Apps.launch(url, then: then) }
      return
    }
    let pid = app.processIdentifier, front = focusedID()
    let inFront = NSWorkspace.shared.frontmostApplication?.processIdentifier == pid
    if toggle, inFront {
      app.hide()
      return then(nil)
    }
    if app.isHidden {
      app.unhide()
      return back(app) {
        if app.isHidden { return then("\(name) stays hidden") }
        // asked again only if it did not come to the front by itself, or it would go on to its next window
        if NSWorkspace.shared.frontmostApplication?.processIdentifier == pid { return then(nil) }
        self.open(name, toggle: false, then: then)
      }
    }
    spaces.refresh()
    // tabs that are not chosen are windows too, to macOS, but on no desktop
    let list = ServerWindow.list(), there = Set(list.map(\.number))
    var windows = wins.keys.filter { id in
      guard wins[id]?.pid == pid, ignored[id] == nil else { return false }
      if cache[pid]?.contains(where: { $0.id == id }) == true { return true }
      return numbers[id].map { there.contains($0) && spaces.desktop(of: $0) != nil } ?? false
    }.map { (id: Int?.some($0), number: numbers[$0]) }
    windows += unmet(list, besides: Set(numbers.values)).filter { $0.pid == pid && spaces.desktop(of: $0.number) != nil }
      .map { (id: nil, number: $0.number) }
    windows.sort { ($0.id ?? .max, $0.number ?? 0) < ($1.id ?? .max, $1.number ?? 0) }
    let to: (id: Int?, number: CGWindowID?)?
    if inFront, let at = windows.firstIndex(where: { $0.id != nil && $0.id == front }) {
      guard windows.count > 1 else { return then(nil) }  // already there
      to = windows[(at + 1) % windows.count]
    } else {
      to = recent.lazy.compactMap { id in windows.first { $0.id == id } }.first ?? windows.first
    }
    if let to { return reveal(to.id, number: to.number, then: then) }
    // running with no window: opened again, it makes one or brings one back from the Dock
    guard let url = app.bundleURL else { return then("\(name) has no window") }
    Apps.launch(url, then: then)
  }

  /// Waits for a hidden app to be back, up to a second: put in front any sooner, it stays behind.
  private func back(_ app: NSRunningApplication, tries: Int = 50, then: @escaping () -> Void) {
    guard app.isHidden, tries > 0 else { return then() }
    DispatchQueue.main.asyncAfter(deadline: .now() + 0.02) { self.back(app, tries: tries - 1, then: then) }
  }

  /// On a workspace with apps of its own, opens those that are not running, once you have stayed a moment.
  func openWhatBelongs() {
    guard !config.workspaces.isEmpty, !paused, !locked else { return }
    let showing = Set(spaces.shown.values).subtracting(lastShowing)
    lastShowing = Set(spaces.shown.values)
    for n in showing {
      guard let apps = config.workspaces["\(n)"] else { continue }
      DispatchQueue.main.asyncAfter(deadline: .now() + 0.7) {
        guard self.spaces.shown.values.contains(n), !self.paused, !self.locked else { return }
        for app in apps where Apps.running(app) == nil {
          if let url = Apps.find(app) { Apps.launch(url) } else { self.note("workspaces: no app called \(app)") }
        }
      }
    }
  }
}
