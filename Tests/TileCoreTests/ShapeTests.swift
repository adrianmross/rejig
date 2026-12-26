import CoreGraphics
import Foundation
import XCTest

@testable import TileCore

final class ShapeTests: XCTestCase {
  private let area = CGRect(x: 0, y: 0, width: 1200, height: 800)

  /// Three windows, the last two stacked, the first made wider.
  private func tree() -> Tree {
    let t = Tree(orientation: .h)
    [1, 2].forEach(t.insert)
    t.split(2, with: 3, .v)
    _ = t.layout(in: area, gaps: Gaps())
    t.resize(1, by: 100, inner: 5)
    return t
  }

  func testALayoutComesBackAsItWas() throws {
    let old = tree()
    // written down and read again, with other ids for the same windows
    let data = try JSONEncoder().encode(old.shape { $0 + 100 })
    let shape = try JSONDecoder().decode(Shape.self, from: data)
    XCTAssertEqual(shape.windows, [101, 102, 103])
    let new = Tree(orientation: .h)
    new.take(shape) { $0 - 100 }
    XCTAssertEqual(new.layout(in: area, gaps: Gaps()), old.layout(in: area, gaps: Gaps()))
  }

  func testAWindowThatIsGoneLeavesItsRoom() {
    let new = Tree(orientation: .h)
    new.take(tree().shape { $0 }) { $0 == 3 ? nil : $0 }
    XCTAssertEqual(new.windows, [1, 2])
    XCTAssertEqual(new.layout(in: area, gaps: Gaps())[2]?.height, 788)
  }

  func testAWindowOpenedMeanwhileIsKept() {
    let new = Tree(orientation: .h)
    new.insert(9)
    new.take(tree().shape { $0 }) { $0 }
    XCTAssertEqual(new.windows.sorted(), [1, 2, 3, 9])
  }

  func testAShapeWithNoneOfItsWindowsLeftChangesNothing() {
    let new = Tree(orientation: .h)
    new.insert(9)
    new.take(tree().shape { $0 }) { _ in nil }
    XCTAssertEqual(new.windows, [9])
  }

  func testAnAccordionStaysOne() {
    let old = tree()
    old.cycle(3, .accordion)
    let new = Tree(orientation: .h)
    new.take(old.shape { $0 }) { $0 }
    XCTAssertEqual(new.pile(3), [2, 3])
  }
}
