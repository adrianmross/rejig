import XCTest

@testable import rejig

final class WaitTests: XCTestCase {
  private func wait(_ command: String) throws -> Wait {
    let (words, flags) = try Grammar.read("wait \(command)")
    return try Wait(Array(words.dropFirst()), flags)
  }

  private let slack: [String: Any] = [
    "id": 812, "app": "Slack", "title": "general - Acme", "workspace": 3, "state": "tiled", "focused": false,
  ]
  private let rex: [String: Any] = ["id": 9, "app": "Rex", "title": "zsh - build", "workspace": NSNull(), "state": "floating", "focused": true]

  func testEveryFilterHasToFit() throws {
    XCTAssertTrue(try wait("window --app slack --title ^GENERAL --workspace 3 --state tiled --window-id 812").fits(slack))
    for c in ["--app Slac", "--title acme$x", "--workspace 2", "--state held", "--window-id 81", "--rex-session build"] {
      XCTAssertFalse(try wait("window \(c)").fits(slack), c)
    }
    XCTAssertTrue(try wait("window --rex-session build").fits(rex))
    XCTAssertFalse(try wait("window --workspace 3").fits(rex))
  }

  func testAnEventIsHeardByNameAndFilter() throws {
    let event: [String: Any] = ["event": "needs-you", "by": "deploy", "state": "error", "session": "", "id": NSNull()]
    XCTAssertTrue(try wait("needs-you --by deploy --state error").hears(event))
    XCTAssertFalse(try wait("needs-you --by deploy --state done").hears(event))
    XCTAssertFalse(try wait("needs-you-over --by deploy").hears(event))
  }

  func testAWindowStateHoldsOnceTheListShowsIt() throws {
    let all: (String) -> Any? = { $0 == "list-windows" ? [self.slack, self.rex] : nil }
    XCTAssertTrue(try XCTUnwrap(wait("window --app Slack").holds(all)).contains("812"))
    XCTAssertNil(try wait("window --app Mail").holds(all))
    XCTAssertNil(try wait("no-window --app Slack").holds(all))
    XCTAssertEqual(try wait("no-window --app Mail").holds(all), "")
    XCTAssertNil(try wait("focus --app Slack").holds(all))
    XCTAssertNotNil(try wait("focus --app Rex").holds(all))
  }

  /// Otherwise locking the screen would look like every window closing.
  func testNothingHoldsWhileTheAppCannotTell() throws {
    for c in ["no-window --app Slack", "window --app Slack", "workspace 3", "unlocked"] { XCTAssertNil(try wait(c).holds { _ in nil }, c) }
  }

  func testAWorkspaceHoldsWhileItShows() throws {
    let all: (String) -> Any? = { _ in [["number": 3, "visible": true], ["number": 4, "visible": false]] }
    XCTAssertEqual(try wait("workspace 3").holds(all), "")
    XCTAssertNil(try wait("workspace 4").holds(all))
    XCTAssertEqual(try wait("unlocked").holds { _ in ["locked": false] }, "")
  }
}
