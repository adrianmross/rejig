import XCTest

@testable import rejig

final class KeyHintsTests: XCTestCase {
  func testHintsNameTheDefaultKeysInEveryPreset() {
    for preset in ["macos", "vim", "rex"] {
      let modes = Config.defaultModes(preset)
      let groups = KeyHints.missionControl(modes[Config.missionControl]!, main: modes["main"]!, app: "Safari")
      XCTAssertEqual(groups.map(\.title), ["Desktops", "Layout", "Safari"], preset)
      XCTAssertEqual(groups[0].items.map(\.keys), ["N", "X", "U", "R", "E", "1–\u{2060}9", "⇧1–\u{2060}9"], preset)
      XCTAssertEqual(groups[1].items.map(\.does), ["Even sizes", "Reset"], preset)
      XCTAssertEqual(groups[2].items.map(\.does), ["Float or tile", "To a new desktop"], preset)
      XCTAssertEqual(groups[2].items.last?.keys, "M", preset)
    }
  }

  func testWithoutAWindowThereAreNoWindowKeys() {
    let modes = Config.defaultModes("macos")
    XCTAssertEqual(KeyHints.missionControl(modes[Config.missionControl]!, main: modes["main"]!).map(\.title), ["Desktops", "Layout"])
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
