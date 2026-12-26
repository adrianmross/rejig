import AppKit

// Command-line use: send the command to the running app and print its reply. Errors go to stderr, with exit
// status 1.
if CommandLine.arguments.count > 1 {
  let words = Array(CommandLine.arguments.dropFirst())
  // `rejig snap --help` explains the command and must not run it.
  let whole = words[0].split(separator: " ").map(String.init) + words.dropFirst()  // allows the whole command in quotes
  if whole.dropFirst().contains(where: { $0 == "--help" || $0 == "-h" }) {
    print(help(whole[0]))
    exit(0)
  }
  switch words[0] {
  case "--help", "-h", "help":
    print(words.count > 1 ? help(words[1]) : usage)
  case "--version", "-v", "version":
    print("rejig \(version)")
  case "api":
    let list = commands.map { ["usage": $0.usage, "does": $0.does] }
    print(String(data: try! JSONSerialization.data(withJSONObject: list, options: [.prettyPrinted]), encoding: .utf8)!)
  case "hook":
    guard words.count == 2, words[1] == "zsh" else {
      fputs("usage: rejig hook zsh\n", stderr)
      exit(1)
    }
    print(zshHook)
  case "skill" where words.count > 2 || !["show", "install"].contains(words.last!) && words.count > 1:
    fputs("usage: rejig skill show|install\n", stderr)
    exit(1)
  case "skill" where words.last == "install":
    // Claude Code's directory for user skills
    let dir = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".claude/skills/rejig")
    do {
      try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
      try skill.write(to: dir.appendingPathComponent("SKILL.md"), atomically: true, encoding: .utf8)
    } catch {
      fputs("could not install the guide: \(error.localizedDescription)\n", stderr)
      exit(1)
    }
    print(dir.appendingPathComponent("SKILL.md").path)
  case "skill":
    print(skill)
  default:
    // Commands are split on spaces, so spaces inside an argument are sent as no-break spaces. The first word
    // may be a whole quoted command and is left as is.
    let rest = words.dropFirst().map { $0.replacingOccurrences(of: " ", with: "\u{A0}") }
    Socket.call(([words[0]] + rest).joined(separator: " "))
  }
  exit(0)
}

let delegate = AppDelegate()
NSApplication.shared.delegate = delegate
NSApp.setActivationPolicy(.accessory)
NSApp.run()
