import Foundation
import TileCore

/// How a command is written: read here, and refused here when it is not one of ours. A word or a flag that
/// is not understood stops the command, since without it the command would act on some other window.
enum Grammar {
  typealias Read = (words: [String], flags: [String: String])

  /// Not a command; `why` is for whoever wrote it.
  struct Refusal: Error, Equatable { let why: String }

  /// Flags that are followed by a value, and those that stand alone.
  private static let valued: Set = ["--window-id", "--rex-session", "--frame", "--workspace", "--by", "--owner-pid"]
  private static let bare: Set = ["--stay", "--agent-screen", "--tile", "--wrap-around", "--toggle"]
  /// Any command can be told which window, as a launcher does with all of them; those about none make nothing of it.
  private static let which: Set = ["--window-id", "--rex-session"]
  private static let own: [String: Set<String>] = [
    "move": ["--frame"], "move-node-to-workspace": ["--stay"], "fetch": ["--workspace"], "notify": ["--by"],
    "hold": ["--by", "--agent-screen", "--workspace", "--owner-pid"], "ignore": ["--by", "--agent-screen", "--workspace", "--owner-pid"],
    "practice": ["--agent-screen", "--tile"], "move-workspace-to-monitor": ["--wrap-around"], "open": ["--toggle"],
  ]

  /// A command's words, and its flags with what follows them: `--by reel` or `--by=reel`.
  static func read(_ command: String) throws -> Read {
    var words: [String] = [], flags: [String: String] = [:]
    var rest = command.split(separator: " ").map(String.init)[...]
    let name = rest.first ?? ""
    while let word = rest.popFirst() {
      guard word.hasPrefix("--") else {
        words.append(word)
        continue
      }
      let cut = word.split(separator: "=", maxSplits: 1, omittingEmptySubsequences: false).map(String.init)
      let flag = cut[0]
      let allowed = (own[name] ?? []).union(which)
      guard valued.contains(flag) || bare.contains(flag) else { throw Refusal(why: "unknown option: \(flag)") }
      guard allowed.contains(flag) || !known(name) else { throw Refusal(why: "\(name) does not take \(flag)") }
      guard flags[flag] == nil else { throw Refusal(why: "\(flag) is given twice") }
      if bare.contains(flag) {
        guard cut.count == 1 else { throw Refusal(why: "\(flag) takes no value") }
        flags[flag] = ""
        continue
      }
      let value = cut.count > 1 ? cut[1] : rest.first.flatMap { $0.hasPrefix("--") ? nil : $0 } ?? ""
      if cut.count == 1, !value.isEmpty { rest.removeFirst() }
      guard !value.isEmpty else { throw Refusal(why: "\(flag) needs a value") }
      flags[flag] = value.replacingOccurrences(of: "\u{A0}", with: " ")
    }
    try check(words, flags)
    return (words, flags)
  }

  /// Why this is not a command; nil when it is one.
  static func fault(_ command: String) -> String? {
    do { _ = try read(command) } catch { return (error as? Refusal)?.why ?? "\(error)" }
    return nil
  }

  private static let ways = ["left", "down", "up", "right"]
  private static let steps = ["next", "prev"]
  private static let switches = ["toggle", "on", "off"]

  /// What may follow each command: nil for anything at all. An empty string among them means nothing need.
  private static let after: [String: [String]?] = [
    "focus": ways + ["recent", ""], "move": ways, "join-with": ways, "split": ["right", "down"], "stack": steps, "move-to-display": steps,
    "move-workspace-to-monitor": steps + [""], "tiling": switches, "pause": switches + [""], "agent-screen": ["", "show", "tile", "off"],
    "style": ["highlight", "shadow", "plain"], "practice": ["", "open", "close"],
    "open": nil, "mode": nil, "settings": nil, "search": nil, "notify": nil, "welcome": nil, "tip": nil,
    "snap": nil, "workspace": nil, "move-node-to-workspace": nil, "attend": nil, "resize": nil, "layout": nil,
    "minimize": [""], "fullscreen": [""], "workspace-back-and-forth": [""], "fetch": [""], "hold": [""], "ignore": [""], "release": [""],
    "unignore": [""], "reveal": [""], "list-windows": [""], "list-workspaces": [""], "reload-config": [""], "enable-desktop-shortcuts": [""],
    "flatten-workspace-tree": [""], "balance": [""], "close-all-windows-but-current": [""], "marks": [""], "status": [""], "diagnostics": [""], "items": [""],
    "menu": [""], "onboarding": [""],
  ]

  static func known(_ name: String) -> Bool { after.keys.contains(name) }

  static func isPlace(_ name: String) -> Bool {
    ["restore", "maximize-height", "maximize-width"].contains(name)
      || place(name, in: CGRect(x: 0, y: 0, width: 1200, height: 800), inner: 0, size: .zero) != nil
  }

  private static func check(_ words: [String], _ flags: [String: String]) throws {
    guard let name = words.first else { throw Refusal(why: "no command") }
    guard let fits = after[name] else { throw Refusal(why: "unknown command: \(name)") }
    let rest = Array(words.dropFirst()), last = rest.last ?? ""
    func usage(_ how: String) -> Refusal { Refusal(why: "usage: \(name) \(how)") }
    if let fits {
      if name == "move", flags["--frame"] != nil {
        guard rest.isEmpty else { throw usage("--frame x,y,w,h, with no direction") }
        return
      }
      guard rest.count < 2, fits.contains(last) else {
        let choice = fits.filter { !$0.isEmpty }.joined(separator: "|")
        throw choice.isEmpty ? Refusal(why: "\(name) does not take \(rest.joined(separator: " "))") : usage(fits.contains("") ? "[\(choice)]" : choice)
      }
      return
    }
    switch name {
    case "open": guard !rest.isEmpty else { throw usage("<app> [--toggle]") }
    case "snap":
      guard rest.count == 1 else { throw usage("<place>, such as left-half") }
      guard isPlace(last) else { throw Refusal(why: "no such place: \(last)") }
    case "workspace": guard rest.count == 1, steps.contains(last) || Int(last).map({ $0 > 0 }) == true else { throw usage("<n>|next|prev") }
    case "move-node-to-workspace": guard rest.count == 1, Int(last).map({ $0 > 0 }) == true else { throw usage("<n> [--stay]") }
    case "attend": guard rest.isEmpty || rest.count == 1 && Int(last) != nil else { throw usage("[n]") }
    case "mode", "tip", "settings", "welcome": guard rest.count < 2 else { throw usage("[name]") }
    case "resize":
      // "smart" may be left out
      guard Int(last) != nil, rest.count == 1 || rest.count == 2 && rest[0] == "smart" else { throw usage("smart <n>") }
    case "layout":
      let all = ["tiles", "accordion", "floating", "tiling", "horizontal", "vertical"]
      guard let first = rest.first, all.prefix(4).contains(first), rest.allSatisfy(all.contains) else {
        throw usage("floating|tiling, or tiles|accordion horizontal vertical")
      }
    default: break  // words of the user's own
    }
  }
}
