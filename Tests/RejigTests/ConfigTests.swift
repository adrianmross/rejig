import XCTest

@testable import rejig

final class ConfigTests: XCTestCase {
  private func config(_ json: String) throws -> Config {
    try Config.decode(Data(json.utf8))
  }

  func testAnEmptyFileIsTheDefaults() throws {
    let c = try config("{}")
    XCTAssertEqual(c.style, "highlight")
    XCTAssertTrue(c.cycle)
    XCTAssertFalse(c.edgeSnap)
    XCTAssertEqual(c.gaps.top, 7)
    XCTAssertEqual(c.modes["main"]?["ctrl-alt-left"], ["focus left"])
  }

  func testJSON5CommentsAndTrailingCommasRead() throws {
    let c = try config("""
      {
        "$schema": "https://raw.githubusercontent.com/adrianmross/rejig/main/config.schema.json",
        // a comment
        gaps: { inner: 12, },
      }
      """)
    XCTAssertEqual(c.gaps.inner, 12)
  }

  func testSearchCanBeLeftToALauncherOrToNobody() throws {
    XCTAssertTrue(try config("{}").searchPanel)
    XCTAssertTrue(try config(#"{"searchPanel": false, "launcher": "alt-space"}"#).searches)
    XCTAssertFalse(try config(#"{"searchPanel": false, "launcher": "none"}"#).searches)
    XCTAssertTrue(try config(#"{"launcher": "none"}"#).searches)
    // The search key itself, with its modifiers in another order.
    XCTAssertFalse(try config(#"{"searchPanel": false, "launcher": "alt-ctrl-p"}"#).searches)
  }

  func testRejigShowsInTheMenuBarUnlessToldNotTo() throws {
    XCTAssertTrue(try config("{}").menuBarShown)
    XCTAssertFalse(try config(#"{"menuBarShown": false}"#).menuBarShown)
  }

  func testThePaceStretchesAGlide() throws {
    XCTAssertEqual(try config("{}").stretch, 1)
    XCTAssertLessThan(try config(#"{"pace": "quick"}"#).stretch, 1)
    XCTAssertGreaterThan(try config(#"{"pace": "slow"}"#).stretch, 1)
    XCTAssertEqual(try config(#"{"pace": "whatever"}"#).stretch, 1)
  }

  func testADisplayHasGapsOfItsOwn() throws {
    let c = try config(#"{"gaps": {"inner": 12}, "displayGaps": {"dell": {"top": 40}, "DELL U27": {"top": 50}, "lg": {"tpo": 1}}}"#)
    XCTAssertEqual(c.gaps(on: "Built-in Retina Display").top, 7)
    XCTAssertEqual(c.gaps(on: "DELL P24").top, 40)
    XCTAssertEqual(c.gaps(on: "DELL U2720Q").top, 50)
    XCTAssertEqual(c.gaps(on: "DELL U2720Q").inner, 12)
    XCTAssertEqual(c.complaints.count, 1)
  }

  func testAWidthIsNotLessThanNothing() throws {
    XCTAssertEqual(try config(#"{"gaps": {"solo": -5}}"#).complaints.count, 1)
    XCTAssertEqual(try config(#"{"displayGaps": {"dell": {"solo": -5}}}"#).complaints.count, 1)
    XCTAssertEqual(try config(#"{"gaps": {"solo": 900}}"#).complaints, [])
  }

  func testWorkspacesSlideUnlessToldOtherwise() throws {
    XCTAssertEqual(try config("{}").switching, "slide")
    XCTAssertEqual(try config(#"{"switching": "short"}"#).switching, "short")
    XCTAssertEqual(try config(#"{"switching": "none"}"#).switching, "slide")
  }

  func testAnAppHasAWorkspace() throws {
    let c = try config(#"{"workspaces": {"5": ["Mail"], "3": ["com.tinyspeck.slackmacgap", "mail"], "x": []}}"#)
    XCTAssertEqual(c.home(of: ["com.apple.mail", "Mail"]), 3)
    XCTAssertEqual(c.home(of: ["COM.tinyspeck.slackmacgap"]), 3)
    XCTAssertNil(c.home(of: ["Safari"]))
    XCTAssertEqual(c.complaints.count, 1)
  }

  func testARuleFitsByAppAndTitle() throws {
    let c = try config(
      #"{"rules": [{"app": "Slack", "run": ["move-node-to-workspace 3 --stay"]}, {"app": "com.apple.Safari", "title": "^down", "run": ["layout floating", "snap center"]}]}"#)
    XCTAssertEqual(c.complaints, [])
    XCTAssertTrue(c.rules[0].fits(["com.tinyspeck.slackmacgap", "slack"], ""))
    XCTAssertFalse(c.rules[0].fits(["Safari"], "Slack"))
    XCTAssertTrue(c.rules[1].fits(["com.apple.Safari", "Safari"], "Downloads"))
    XCTAssertFalse(c.rules[1].fits(["com.apple.Safari", "Safari"], "My downloads"))
  }

  func testAFaultyRuleIsLeftOutAndTheRestStay() throws {
    let c = try config(
      """
      {"rules": [{"run": ["minimize"]}, {"app": "a"}, {"app": "a", "titel": "b", "run": ["minimize"]}, {"title": "[", "run": ["minimize"]},
        {"app": "a", "run": ["snap lfet-half"]}, {"app": "a", "run": ["minimize --window-id 3"]}, {"app": "good", "run": ["minimize"]}]}
      """)
    XCTAssertEqual(c.rules.map(\.app), ["good"])
    XCTAssertEqual(c.complaints.count, 6)
  }

  func testOneGapLeavesTheOthers() throws {
    let c = try config(#"{"gaps": {"inner": 12}}"#)
    XCTAssertEqual(c.gaps.inner, 12)
    XCTAssertEqual(c.gaps.top, 7)
  }

  func testAReboundKeyKeepsTheRestAndAnEmptyListUnbinds() throws {
    let c = try config(#"{"keys": "vim", "modes": {"main": {"alt-enter": ["fullscreen"], "alt-tab": []}}}"#)
    XCTAssertEqual(c.modes["main"]?["alt-enter"], ["fullscreen"])
    XCTAssertEqual(c.modes["main"]?["alt-tab"], [])
    XCTAssertEqual(c.modes["main"]?["alt-h"], ["focus left"])
    // This preset doesn't use Control-Option-arrows for focus.
    XCTAssertEqual(c.modes["main"]?["ctrl-alt-left"], ["snap left-half"])
  }

  func testOlderSwitchesStillRead() throws {
    XCTAssertEqual(try config(#"{"highlight": false}"#).style, "plain")
    XCTAssertEqual(try config(#"{"highlight": false, "style": "shadow"}"#).style, "shadow")
    XCTAssertEqual(try config(#"{"showWorkspaces": false}"#).menuBar, "icon")
  }

  func testOtherWindowsAreOutlinedOnlyWhenAskedFor() throws {
    XCTAssertFalse(try config("{}").border.others)
    XCTAssertFalse(try config(##"{"border": {"active": "#FFFFFF"}}"##).border.others)
    // Older config without `others`.
    XCTAssertTrue(try config(##"{"border": {"inactive": "#494D64"}}"##).border.others)
    XCTAssertFalse(try config(##"{"border": {"inactive": "#494D64", "others": false}}"##).border.others)
  }

  func testMovingWindowsAreMarkedOnlyWhenAskedFor() throws {
    XCTAssertFalse(try config("{}").border.moving)
    XCTAssertTrue(try config(#"{"border": {"moving": true}}"#).border.moving)
  }

  func testEveryDefaultKeyCanBeRegistered() {
    for preset in ["macos", "vim", "rex"] {
      for (mode, keys) in Config.defaultModes(preset) {
        for key in keys.keys { XCTAssertNotNil(Hotkeys.parse(key), "\(preset) \(mode) \(key)") }
      }
    }
  }

  func testKeyNames() {
    XCTAssertEqual(Hotkeys.parse("alt-shift-h")?.0, 4)
    XCTAssertNil(Hotkeys.parse("alt-nonsense"))
    XCTAssertNil(Hotkeys.parse("hyper-h"))
  }

  func testAMistakeCostsOnlyItsOwnSetting() throws {
    let c = try config(#"{"pace": "whatever", "animate": "yes", "gaps": {"inner": 12, "outer": 3}, "stile": "plain", "edgeSnap": true}"#)
    XCTAssertEqual(c.pace, "normal")
    XCTAssertTrue(c.animate)
    XCTAssertEqual(c.gaps.inner, 12)
    XCTAssertTrue(c.edgeSnap)
    for name in ["pace", "animate", "outer", "stile"] { XCTAssertTrue(c.complaints.contains { $0.contains(name) }, name) }
    XCTAssertEqual(c.complaints.count, 4)
  }

  func testABindingThatRunsNothingIsComplainedOf() throws {
    let c = try config(#"{"modes": {"main": {"alt-x": ["snap lfet-half"], "alt-y": ["mode nowhere"], "alt-z": ["focus left"]}}}"#)
    XCTAssertEqual(c.complaints.count, 2)
    XCTAssertTrue(c.complaints[0].contains("lfet-half"))
  }

  func testAGoodFileHasNoComplaints() throws {
    XCTAssertEqual(try config("{}").complaints, [])
    XCTAssertEqual(try config(#"{"highlight": false, "keys": "mine", "presets": {"mine": {"main": {}}}, "modes": {"main": {"alt-tab": []}}}"#).complaints, [])
  }

  func testAFileThatCantBeReadSaysWhere() {
    XCTAssertThrowsError(try config(#"{"pace": "#)) { XCTAssertFalse(Config.reason($0).isEmpty) }
  }

  /// German layout: these type brackets, braces and the bar.
  func testKeysThatTypeCodeAreLeftToTheKeyboard() {
    let german: Set = ["alt-5", "alt-6", "alt-7", "alt-8", "alt-9", "alt-l", "alt-shift-7"]
    for preset in ["macos", "vim"] {
      let main = Config.defaultModes(preset, types: german.contains)["main"]!
      for key in german { XCTAssertNil(main[key], "\(preset) \(key)") }
      // All nine move together.
      for n in 1...9 {
        XCTAssertEqual(main["ctrl-alt-\(n)"], ["workspace \(n)"], preset)
        XCTAssertEqual(main["ctrl-alt-shift-\(n)"], ["move-node-to-workspace \(n)"], preset)
      }
      XCTAssertEqual(main["alt-d"], ["split right"])
      let before = Config.defaultModes(preset, types: { _ in false })["main"]!
      XCTAssertEqual(Set(main.values), Set(before.values))
    }
  }

  func testTheSameKeysInAnotherOrder() {
    XCTAssertTrue(Hotkeys.same("ctrl-alt-p", "alt-ctrl-p"))
    XCTAssertFalse(Hotkeys.same("ctrl-alt-p", "ctrl-alt-shift-p"))
    XCTAssertFalse(Hotkeys.same("nonsense", "nonsense"))
  }
}
