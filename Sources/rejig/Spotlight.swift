import Foundation

/// The search panel's list in Spotlight, so that what Rejig can do is found where everything else is: a folder with
/// a small file for each, named as it reads, which Spotlight finds like any other and opens with Rejig.
/// Not CoreSpotlight: macOS 27 takes entries from the App Store's apps alone, and says so only in its log.
final class Spotlight {
  static let folder = FileManager.default.homeDirectoryForCurrentUser
    .appendingPathComponent("Library/Application Support/rejig/Spotlight", isDirectory: true)
  private static let kind = "rejigcommand"  // as in Info.plist
  private let search: SearchPanel
  private let disk = DispatchQueue(label: "rejig.spotlight", qos: .utility)
  private var there: [String: String]?  // the files, name -> text; nil before the first time
  private var due = false

  init(_ search: SearchPanel) { self.search = search }

  /// Brings the folder up to date, soon: one event is seldom the last of its kind.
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

  /// The command a chosen file stands for. Only one of Rejig's own: a file from anywhere else must not run anything.
  static func command(_ file: URL, in folder: URL = folder) -> String? {
    let file = file.resolvingSymlinksInPath()
    guard file.pathExtension == kind, file.deletingLastPathComponent().path == folder.resolvingSymlinksInPath().path,
      let command = (try? String(contentsOf: file, encoding: .utf8))?.split(separator: "\n").first.map(String.init),
      !SearchItem.drastic.contains(command)
    else { return nil }
    return command
  }

  /// The files for a list: the command first, then what else to find it by.
  static func files(_ items: [SearchItem]) -> [String: String] {
    var files: [String: String] = [:]
    // nothing asks first in Spotlight; and what needs you is over before Spotlight would forget it
    for item in items where !item.isNotice {
      guard let command = item.command, !SearchItem.drastic.contains(command) else { continue }
      // a name can't hold a slash, a colon is one to the Finder, a leading dot hides it, and 255 bytes is the most there is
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

  /// Makes a folder hold these files and no others, leaving alone those that already read so.
  static func write(_ files: [String: String], to folder: URL) {
    let fm = FileManager.default
    // its names are window titles, maybe: nobody else's to read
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
    // the windows can't be read then, which is not to say they are gone
    if wanted == "windows", manager.locked { return }
    let files = Spotlight.files(wanted == "windows" ? search.items() : search.commands())
    guard files != there else { return }
    there = files
    disk.async {
      Spotlight.write(files, to: Spotlight.folder)
      // told of it: Spotlight does not look into ~/Library by itself
      _ = try? Process.run(URL(fileURLWithPath: "/usr/bin/mdimport"), arguments: ["-i", Spotlight.folder.path])
    }
  }
}
