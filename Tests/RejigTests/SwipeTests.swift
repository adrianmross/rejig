import XCTest

@testable import rejig

final class SwipeTests: XCTestCase {
  /// The records macOS reads, byte for byte: one of the wrong length and the event is thrown away.
  func testThePayloadIsAsLongAsItSays() {
    let first = Swipe.payload(phase: 1, sign: -1, at: 5), last = Swipe.payload(phase: 4, sign: 1, at: 5)
    XCTAssertEqual(first.count, 28 + 40)
    XCTAssertEqual(last.count, 28 + 40 + 28)
    XCTAssertEqual(Array(first.prefix(8)), [5, 0, 0, 0, 0, 0, 0, 0])
    XCTAssertEqual(first[24], 1)
    XCTAssertEqual(last[24], 2)
    XCTAssertEqual(first[28], 40)
    XCTAssertEqual(last[39], 4)  // the phase, in the top byte
    XCTAssertEqual(Array(first.suffix(4)), [0xFF, 0xFF, 0xFF, 0xFF])  // the least there is, to the left
    XCTAssertEqual(last[68], 28)
    XCTAssertEqual(Array(Swipe.payload(phase: 2, sign: 1, far: 0.5, at: 5).suffix(4)), [0, 0x80, 0, 0])
  }

  func testAnEventWrittenAnotherWayIsLeftAlone() {
    XCTAssertNil(Swipe.carrying(Data([1]), Data([0, 0, 0, 3, 9])))
    XCTAssertEqual(Swipe.carrying(Data([1]), Data([0, 0, 0, 2, 9])), Data([0, 0, 0, 2, 9, 0, 1, 0x10, 0x6D, 1]))
  }
}
