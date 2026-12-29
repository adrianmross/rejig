import XCTest

@testable import rejig

final class KeyHintsTests: XCTestCase {
  func testHintsNameTheDefaultKeys() {
    let items = KeyHints.missionControl(Config.defaultModes("macos")[Config.missionControl]!)
    XCTAssertEqual(items.map(\.keys), ["N", "M", "X", "U", "R", "E", "1–\u{2060}9", "⇧1–\u{2060}9"])
  }

  func testAnUnboundKeyHasNoHint() {
    XCTAssertEqual(KeyHints.missionControl(["n": [], "a": ["workspace new"]]).map(\.does), ["New desktop"])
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
