import XCTest

@testable import rejig

final class GrammarTests: XCTestCase {
  private func fault(_ c: String) -> String? { Grammar.fault(c) }

  /// Ignoring these would run the command on the wrong window, or on all of them.
  func testWhatIsNotUnderstoodStopsTheCommand() {
    for c in [
      "minimize --help", "close-all-windows-but-current --help", "release --windowid 812", "resize smart -50 --windowid 812", "minimize --window 5",
      "snap left-half 812", "minimize 812", "focus lfet", "move lfet", "tiling of", "layout tilse", "split up", "workspace nine", "workspace 0",
      "resize smart much", "snap left-hlaf", "bogus", "", "minimize --stay", "pause now", "press cmd-v", "drag 1,1 2,2", "move left --frame 1,1,2,2",
      "hold --by --agent-screen", "minimize --window-id", "minimize --window-id 1 --window-id 2", "open", "open --toggle", "focus left --toggle", "balance 3", "move-node-to-workspace 3 --stay=no",
      "wait", "wait window", "wait widnow --app Slack", "wait workspace", "wait workspace x", "wait unlocked --app Slack", "wait window-closed --title a",
      "wait window --title [", "wait window --window-id abc", "wait window --state blocked", "wait focus-changed now", "wait unlocked --timeout soon",
      "wait unlocked --timeout 0", "minimize --timeout 3", "focus left --app Slack",
    ] { XCTAssertNotNil(fault(c), c) }
  }

  func testAFlagReadsWithASpaceOrAnEqualsSign() throws {
    for c in ["minimize --window-id 812", "minimize --window-id=812"] {
      let r = try Grammar.read(c)
      XCTAssertEqual(r.words, ["minimize"])
      XCTAssertEqual(r.flags, ["--window-id": "812"])
    }
    let r = try Grammar.read("hold --by my\u{A0}agent --agent-screen --window-id=4")
    XCTAssertEqual(r.flags, ["--by": "my agent", "--agent-screen": "", "--window-id": "4"])
    XCTAssertEqual(try Grammar.read("move --frame -100,0,800,600").flags["--frame"], "-100,0,800,600")
  }

  func testWhatScriptsAndLaunchersSendIsUnderstood() {
    for c in [
      "focus", "focus left", "focus recent", "open Safari", "open Visual Studio Code --toggle", "balance", "workspace 3 --window-id 5", "focus --window-id 3", "move left", "move --frame 1,2,3,4 --window-id 3", "snap restore", "snap top-center-sixth",
      "reveal --window-id 42", "attend", "attend 3", "tiling off", "tiling toggle", "layout floating", "layout tiling --window-id 3",
      "resize smart +50", "resize -50", "move-node-to-workspace 3 --stay --rex-session build", "fetch --window-id 3 --workspace 2",
      "hold --by reel --owner-pid 12 --workspace 4", "release", "release --window-id 3", "agent-screen", "agent-screen show", "practice --agent-screen --tile",
      "practice close", "settings Keybindings", "search gh pr", "notify blocked Which\u{A0}account? --by deploy", "notify clear", "pause", "pause off", "status",
      "diagnostics", "items", "marks", "menu", "tip snap", "welcome play", "style plain",
      "wait window --app Slack --title general --timeout 2.5", "wait no-window --window-id 812", "wait focus --rex-session build", "wait workspace 3",
      "wait unlocked", "wait window-opened", "wait needs-you --by deploy --state error", "wait terminal-status --state idle",
    ] { XCTAssertNil(fault(c), c) }
  }

  func testEveryCommandOfOursIsOne() {
    for preset in ["macos", "vim", "rex"] {
      for table in Config.defaultModes(preset).values { for c in table.values.joined() { XCTAssertNil(fault(c), c) } }
    }
    for c in Config.unbound { XCTAssertNil(fault(c), c) }
    for tip in Tips.all { for s in tip.steps where !s.typed { XCTAssertNil(fault(s.command), s.command) } }
  }

  func testEveryCommandHasHelpOfItsOwn() {
    for name in ["minimize", "close-all-windows-but-current", "hold", "onboarding", "practice", "pause"] {
      XCTAssertTrue(help(name).hasPrefix("rejig "), name)
      XCTAssertNotEqual(help(name), usage, name)
    }
    XCTAssertEqual(help("bogus"), usage)
  }
}
