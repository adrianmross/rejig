import XCTest

@testable import rejig

final class DesktopHintsTests: XCTestCase {
  func testHintsNameTheDefaultKeys() {
    let items = DesktopHints.items(Config.defaultModes("macos")[Config.missionControl]!)
    XCTAssertEqual(items.map(\.keys), ["N", "X", "1–9", "⇧1–9"])
  }

  func testAnUnboundKeyHasNoHint() {
    XCTAssertEqual(DesktopHints.items(["n": [], "a": ["workspace new"]]).map(\.does), ["New desktop"])
    XCTAssertEqual(DesktopHints.items([:]), [])
  }

  func testAPresetFromAnOlderVersionGetsTheKeys() {
    let modes = Config.defaultModes("mine", ["mine": ["main": [:]]])
    XCTAssertEqual(modes[Config.missionControl]?["n"], ["workspace new"])
  }
}
