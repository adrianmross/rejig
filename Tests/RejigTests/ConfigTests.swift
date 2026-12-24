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
    // search's own key, however it is written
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
    // the arrows are free in this preset, so they take the halves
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
    // a colour chosen before there was a switch
    XCTAssertTrue(try config(##"{"border": {"inactive": "#494D64"}}"##).border.others)
    XCTAssertFalse(try config(##"{"border": {"inactive": "#494D64", "others": false}}"##).border.others)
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
}
