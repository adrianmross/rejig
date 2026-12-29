import XCTest

@testable import rejig

final class ChangelogTests: XCTestCase {
  private let repo = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()

  func testParsesSections() throws {
    let found = Release.parse("# Changelog\n\nAbout this file.\n\n## 1.1 (2026-12-26)\n\nShort.\n\n### New\n\n- **One** thing.\n\n## 1.0\n")
    XCTAssertEqual(found.map(\.version), ["1.1", "1.0"])
    XCTAssertEqual(found[0].blocks, [.text("Short."), .heading("New"), .item("**One** thing.")])
    XCTAssertEqual(found[0].date, ISO8601DateFormatter().date(from: "2026-12-26T00:00:00Z"))
    XCTAssertNil(found[1].date)
  }

  func testChangelogStartsWithThisVersion() throws {
    let found = Release.parse(try String(contentsOf: repo.appendingPathComponent("CHANGELOG.md"), encoding: .utf8))
    let info = NSDictionary(contentsOf: repo.appendingPathComponent("Info.plist"))
    XCTAssertEqual(found.first?.version, info?["CFBundleShortVersionString"] as? String)
    for release in found {
      XCTAssertNotNil(release.date, release.version)
      XCTAssertFalse(release.blocks.isEmpty, release.version)
    }
  }
}
