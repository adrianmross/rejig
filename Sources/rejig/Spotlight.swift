import Foundation

/// Makes commands and windows searchable in Spotlight by writing a small file for each, which opens with
/// Rejig. CoreSpotlight isn't an option, because macOS 27 silently ignores entries from apps outside the App
/// Store.
final class Spotlight {
  static let folder = FileManager.default.homeDirectoryForCurrentUser
    .appendingPathComponent("Library/Application Support/rejig/Spotlight", isDirectory: true)
  private static let kind = "rejigcommand"  // must match Info.plist
  private let search: SearchPanel
  private let disk = DispatchQueue(label: "rejig.spotlight", qos: .utility)
  private var there: [String: String]?  // file name -> content, nil before the first update
  private var due = false

  init(_ search: SearchPanel) { self.search = search }

  /// Debounced, since events come in bursts.
  func refresh() {
    guard !due else { return }
    due = true
    DispatchQueue.main.asyncAfter(deadline: .now() + 2) {
      self.due = false
      self.update()
    }
  }

  func clear() {
    there = nil
    disk.sync { try? FileManager.default.removeItem(at: Spotlight.folder) }
  }

  /// Reads the command from a file. Only accepts files in our folder, so that others can't run commands.
  static func command(_ file: URL, in folder: URL = folder) -> String? {
    let file = file.resolvingSymlinksInPath()
    guard file.pathExtension == kind, file.deletingLastPathComponent().path == folder.resolvingSymlinksInPath().path,
      let command = (try? String(contentsOf: file, encoding: .utf8))?.split(separator: "\n").first.map(String.init),
      !SearchItem.drastic.contains(command)
    else { return nil }
    return command
  }

  /// File contents: the command, followed by search terms.
  static func files(_ items: [SearchItem]) -> [String: String] {
    var files: [String: String] = [:]
    // Skip destructive commands, which Spotlight wouldn't confirm, and notices, which are too short-lived.
    for item in items where !item.isNotice {
      guard let command = item.command, !SearchItem.drastic.contains(command) else { continue }
      // Replace characters that aren't allowed in file names, and stay under the 255 byte limit.
      var name = item.title.map { $0 == "/" || $0 == ":" || $0.isNewline ? "-" : String($0) }.joined()
      while name.hasPrefix(".") { name.removeFirst() }
      while name.utf8.count > 200 { name.removeLast() }
      if name.isEmpty { name = "Untitled" }
      var free = name, n = 1
      while files["\(free).\(kind)"] != nil { (n, free) = (n + 1, "\(name) \(n + 1)") }
      files["\(free).\(kind)"] = "\(command)\n\(item.detail)\nRejig \(item.isCommand ? "command" : "window")\n"
    }
    return files
  }

  /// Syncs the folder with `files`, leaving unchanged ones alone.
  static func write(_ files: [String: String], to folder: URL) {
    let fm = FileManager.default
    // Private, since file names can be window titles.
    try? fm.createDirectory(at: folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
    for old in (try? fm.contentsOfDirectory(atPath: folder.path)) ?? [] where files[old] == nil {
      try? fm.removeItem(at: folder.appendingPathComponent(old))
    }
    for (name, text) in files {
      let file = folder.appendingPathComponent(name)
      if (try? String(contentsOf: file, encoding: .utf8)) != text { try? text.write(to: file, atomically: true, encoding: .utf8) }
    }
  }

  private func update() {
    let wanted = manager.config.spotlight
    if wanted == "off" {
      if there != [:] { clear() }
      return there = [:]
    }
    // Windows can't be listed while locked.
    if wanted == "windows", manager.locked { return }
    let files = Spotlight.files(wanted == "windows" ? search.items() : search.commands())
    guard files != there else { return }
    there = files
    disk.async {
      Spotlight.write(files, to: Spotlight.folder)
      // Spotlight doesn't index ~/Library on its own.
      _ = try? Process.run(URL(fileURLWithPath: "/usr/bin/mdimport"), arguments: ["-i", Spotlight.folder.path])
    }
  }
}
