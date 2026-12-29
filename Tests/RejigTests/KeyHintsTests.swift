import XCTest

@testable import rejig

final class KeyHintsTests: XCTestCase {
  func testHintsNameThePlainKeysInEveryPreset() {
    for preset in ["macos", "vim", "rex"] {
      let modes = Config.defaultModes(preset)
      func groups(_ undo: String?, _ hasEmpty: Bool) -> [KeyHints.Group] {
        KeyHints.missionControl(modes[Config.missionControl]!, main: modes["main"]!, app: "Safari", undo: undo, hasEmpty: hasEmpty)
      }
      let all = groups("Undo new", true)
      XCTAssertEqual(all.map(\.title), ["Desktops", "Remove", "Layout", "Safari"], preset)
      XCTAssertEqual(all.map { $0.items.map(\.keys) }, [["N", "1–\u{2060}9", "R", "U"], ["X", "⇧1–\u{2060}9", "E"], ["B", glyphs("backspace")], ["F", "M"]], preset)
      XCTAssertEqual(all[0].items.last?.does, "Undo new", preset)
      let less = groups(nil, false)
      XCTAssertEqual(less[0].items.map(\.does), ["New", "Go to", "Name"], preset)
      XCTAssertEqual(less[1].items.map(\.does), ["This one", "Another"], preset)
    }
  }

  func testAKeyOfMainStandsInForAMissingOne() {
    let groups = KeyHints.missionControl([:], main: ["alt-ctrl-f": ["layout floating tiling"]], app: "Safari")
    XCTAssertEqual(groups.map { $0.items.map(\.keys) }, [[glyphs("alt-ctrl-f")]])
  }

  func testWithoutAWindowThereAreNoWindowKeys() {
    XCTAssertEqual(KeyHints.missionControl(Config.defaultModes("macos")[Config.missionControl]!).map(\.title), ["Desktops", "Remove", "Layout"])
  }

  func testAnUnboundKeyHasNoHint() {
    XCTAssertEqual(KeyHints.missionControl(["n": [], "a": ["workspace new"]]).flatMap(\.items).map(\.does), ["New"])
    XCTAssertEqual(KeyHints.missionControl([:]), [])
  }

  func testTheFourDirectionsShareAHint() {
    let items = KeyHints.mode(Config.defaultModes("vim")["service"]!)
    XCTAssertEqual(items.filter { $0.does == "Join with" }.map(\.keys), ["⌥⇧HJKL"])
    XCTAssertFalse(items.contains { $0.does.contains("mode main") })
  }

  func testAPresetFromAnOlderVersionGetsTheKeys() {
    let modes = Config.defaultModes("mine", ["mine": ["main": [:]]])
    XCTAssertEqual(modes[Config.missionControl]?["n"], ["workspace new"])
  }
}
