import XCTest

@testable import TileCore

final class FuzzyTests: XCTestCase {
  private func rank(_ query: String, _ items: [String]) -> [String] {
    FuzzyQuery(query).rank(items, by: Searchable.init)
  }

  func testLettersInOrderMatchAndOthersDoNot() {
    XCTAssertEqual(rank("sfr", ["Safari", "Finder"]), ["Safari"])
    XCTAssertEqual(rank("rfs", ["Safari"]), [])
    XCTAssertEqual(rank("safarii", ["Safari"]), [])
  }

  func testWordsMatchInAnyOrderAndAllMust() {
    XCTAssertEqual(rank("half left", ["Left half", "Right half", "Left third"]), ["Left half"])
  }

  func testStartsOfWordsBeatTheMiddle() {
    XCTAssertEqual(rank("tr", ["Center third", "Top right quarter"]).first, "Top right quarter")
    XCTAssertEqual(rank("pr", ["Spring", "GitHub pullRequest"]).first, "GitHub pullRequest")
  }

  func testAnUnbrokenRunBeatsScatteredLetters() {
    XCTAssertEqual(rank("term", ["The eternal room", "iTerm"]).first, "iTerm")
  }

  func testTheBestPlacementIsFoundNotTheFirst() {
    // the first "m" and "a" are scattered; "Mail" at the end is what was meant
    let text = Searchable("my calendar Mail")
    XCTAssertGreaterThan(FuzzyQuery("mail").score(text)!, FuzzyQuery("mail").score(Searchable("my calendar il"))!)
  }

  func testCaseAndAccentsDoNotMatter() {
    XCTAssertEqual(rank("cafe", ["Café Notes"]), ["Café Notes"])
    XCTAssertEqual(rank("CAFÉ", ["cafe notes"]), ["cafe notes"])
  }

  func testAnEmptyQueryKeepsEverythingAsItWas() {
    XCTAssertEqual(rank("  ", ["b", "a"]), ["b", "a"])
  }

  func testEquallyGoodOnesKeepTheirOrder() {
    XCTAssertEqual(rank("note", ["Notes 2", "Notes 1"]), ["Notes 2", "Notes 1"])
  }

  func testEmptyAndShortTexts() {
    XCTAssertEqual(rank("a", ["", "a"]), ["a"])
  }

  /// 500 long titles, far more than anyone has open: about 3 ms optimised, 65 ms in a debug build.
  func testSpeed() {
    let titles = (0..<500).map { Searchable("Safari Issue \($0): the window manager forgets where a window was · GitHub") }
    let query = FuzzyQuery("gh window forg")
    measure { XCTAssertEqual(query.rank(titles, by: { $0 }).count, 500) }
  }
}
