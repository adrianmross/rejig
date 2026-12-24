import XCTest

@testable import rejig

final class NoticeTests: XCTestCase {
  private func block(_ name: String, _ payload: String) -> Data {
    Data(
      #"{"type":"session_event","payload":{"session_id":"session:1","event":{"type":"block_event","payload":{"block_id":"block:2","creator_name":"com.superlogical.terminal","name":"\#(name)","payload":\#(payload)}}}}"#
        .utf8)
  }

  func testRexSaysATerminalIsBlocked() {
    let e = Rex.read(
      block(
        "program_status_changed",
        #"{"id":"","record":{"state":"blocked","kind":"permission","app":"probe","title":"Probe","msg":"Allow it?","owner":{"pid":1}},"reason":"report"}"#
      ))
    XCTAssertEqual(e?.session, "session:1")
    XCTAssertEqual(e?.block, "block:2")
    XCTAssertEqual(
      e?.status, Rex.Status(id: "", state: "blocked", kind: "permission", title: "Probe", message: "Allow it?", app: "probe"))
  }

  func testRexSaysATerminalEnded() {
    XCTAssertEqual(Rex.read(block("child_exited", #"{"exit_code":3,"error":"exit status 3"}"#))?.exit, 3)
    XCTAssertEqual(Rex.read(block("program_status_removed", #"{"ids":["part/one"],"reason":"clear"}"#))?.gone, ["part/one"])
    let closed = #"{"type":"session_event","payload":{"session_id":"session:1","event":{"type":"block_closed","payload":{"block_id":"block:2"}}}}"#
    XCTAssertEqual(Rex.read(Data(closed.utf8))?.block, "block:2")
  }

  func testWhatIsCopiedInRexIsNeverPassedOn() {
    for name in ["clipboard_written", "selection_copied", "title_changed", "pwd_changed", "url_clicked"] {
      XCTAssertNil(Rex.read(block(name, #"{"text":"secret"}"#)), name)
    }
    XCTAssertNil(Rex.read(Data("not json".utf8)))
  }

  func testRexSessionsByName() {
    XCTAssertEqual(Rex.sessions(Data(#"{"sessions":[{"session_id":"session:1","label":"web"}]}"#.utf8)), ["session:1": "web"])
  }

  private func notice(_ source: String, _ state: Notice.State, _ message: String = "") -> Notice {
    Notice(source: source, state: state, title: source, message: message, by: "t")
  }

  func testTheMostPressingComesFirst() {
    var n = Notices()
    for (source, state) in [("a", Notice.State.done), ("b", .blocked), ("c", .error), ("d", .blocked)] {
      XCTAssertNotNil(n.put(notice(source, state)))
    }
    XCTAssertEqual(n.all.map(\.source), ["b", "d", "c", "a"])
  }

  func testALaterWordTakesTheEarlierOnesPlace() {
    var n = Notices()
    let first = n.put(notice("a", .blocked, "one"))
    XCTAssertNil(n.put(notice("a", .blocked, "one")), "the same again is no news")
    let second = n.put(notice("a", .done, "two"))
    XCTAssertNotEqual(first?.number, second?.number)
    XCTAssertEqual(n.all.map(\.message), ["two"])
    XCTAssertEqual(n.take { $0.source == "a" }.count, 1)
    XCTAssertTrue(n.isEmpty)
  }

  func testFlagsAreToldFromWords() {
    let (words, flags) = Manager.parse("notify done Build\u{A0}finished --by my\u{A0}agent")
    XCTAssertEqual(words, ["notify", "done", "Build\u{A0}finished"])
    XCTAssertEqual(flags, ["--by": "my agent"])
  }
}
