import XCTest

@testable import rejig

final class KeyHintsTests: XCTestCase {
  func testHintsNameThePlainKeysInEveryPreset() {
    for preset in ["macos", "vim", "rex"] {
      let modes = Config.defaultModes(preset)
      func groups(_ undo: String?, _ hasEmpty: Bool) -> [KeyHints.Group] {
        KeyHints.missionControl(modes[Config.missionControl]!, main: modes["main"]!, window: .init(title: "Safari", tiled: undo == nil), undo: undo, hasEmpty: hasEmpty)
      }
      let all = groups("Undo new", true)
      let send = "⌥1–\u{2060}9"
      XCTAssertEqual(all.map(\.title), ["Desktops", nil, "Remove", "Layout", "Safari"], preset)
      XCTAssertEqual(all.map(\.place), [.underDesktops, .underDesktops, .underDesktops, .bottom, .onWindow], preset)
      XCTAssertEqual(all.map { $0.items.map(\.keys) }, [["N", "1–\u{2060}9", "R"], ["U"], ["X", "⇧1–\u{2060}9", "E"], ["B", glyphs("backspace")], ["F", send, "M"]], preset)
      XCTAssertEqual(all[1].items.map(\.does), ["Undo new"], preset)
      XCTAssertEqual(all[4].items.map(\.does), ["Tile", "Send to desktop", "Send to a new desktop"], preset)
      let less = groups(nil, false)
      XCTAssertEqual(less.map(\.title), ["Desktops", "Remove", "Layout", "Safari"], preset)
      XCTAssertEqual(less[1].items.map(\.does), ["This one", "Another"], preset)
      XCTAssertEqual(less[3].items.first?.does, "Float", preset)
    }
  }

  func testAKeyOfMainStandsInForAMissingOne() {
    let groups = KeyHints.missionControl([:], main: ["alt-ctrl-f": ["layout floating tiling"]], window: .init(title: "Safari", tiled: true))
    XCTAssertEqual(groups.map { $0.items.map(\.keys) }, [[glyphs("alt-ctrl-f")]])
  }

  func testAWindowTitleIsShortened() {
    XCTAssertEqual(KeyHints.name("Safari", ""), "Safari")
    XCTAssertEqual(KeyHints.name("Safari", "Start page"), "Safari · Start page")
    XCTAssertEqual(KeyHints.name("Safari", String(repeating: "a", count: 40)).count, 39)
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
