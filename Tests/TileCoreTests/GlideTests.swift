import XCTest

@testable import TileCore

final class GlideTests: XCTestCase {
  let a = CGRect(x: 0, y: 0, width: 400, height: 300), b = CGRect(x: 600, y: 100, width: 500, height: 600)

  func testStartsWhereItWasAndEndsExactlyThere() {
    let g = Glide(from: a, to: b, start: 10, length: 0.3)
    XCTAssertEqual(g.frame(at: 9), a)  // still waiting its turn
    XCTAssertEqual(g.frame(at: 10), a)
    XCTAssertEqual(g.frame(at: 10.3), b)
    XCTAssertEqual(g.frame(at: 99), b)
    XCTAssertFalse(g.over(at: 10.29))
    XCTAssertTrue(g.over(at: 10.3))
  }

  func testMostOfTheWayIsCoveredEarlyAndItNeverTurnsBack() {
    let g = Glide(from: a, to: b, start: 0, length: 1)
    XCTAssertGreaterThan(g.frame(at: 0.3).minX, 450)
    let xs = stride(from: 0.0, through: 1, by: 0.05).map { g.frame(at: $0).minX }
    XCTAssertEqual(xs, xs.sorted())
  }

  func testNeighboursKeepTheirGapOnTheWay() {
    // a tile grows, the one beside it gives way
    let l = Glide(from: CGRect(x: 5, y: 7, width: 492, height: 588), to: CGRect(x: 5, y: 7, width: 591, height: 588), start: 0, length: 1)
    let r = Glide(from: CGRect(x: 502, y: 7, width: 493, height: 588), to: CGRect(x: 601, y: 7, width: 394, height: 588), start: 0, length: 1)
    for t in stride(from: 0.0, through: 1, by: 0.01) {
      XCTAssertEqual(r.frame(at: t).minX - l.frame(at: t).maxX, 5, accuracy: 1)
      XCTAssertEqual(r.frame(at: t).maxX, 995)
    }
  }
}
