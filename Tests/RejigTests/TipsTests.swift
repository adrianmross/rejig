import XCTest

@testable import rejig

final class TipsTests: XCTestCase {
  /// Every step needs a key in every preset, and its own command must complete it.
  func testEveryKeyedStepHasAKeyAndTicksItself() {
    for preset in ["macos", "vim", "rex"] {
      let modes = Config.defaultModes(preset)
      let bound = Set((modes["main"] ?? [:]).values.compactMap(\.first) + (modes["service"] ?? [:]).values.compactMap(\.first))
      for tip in Tips.all {
        for step in tip.steps {
          let sent = step.typed ? String(step.command.dropFirst("rejig ".count)) : step.command
          XCTAssertTrue(sent.hasPrefix(step.match ?? step.command), "\(tip.id): \(step.title)")
          for c in [step.command] + step.pad.joined() where !step.typed && Tip.appKeys[c] == nil {
            XCTAssertTrue(bound.contains(c), "\(preset) \(tip.id): no key for \(c)")
          }
        }
      }
    }
  }

  func testIdsAreUnique() {
    XCTAssertEqual(Set(Tips.all.map(\.id)).count, Tips.all.count)
  }
}
