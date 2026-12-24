import TileCore
import XCTest

@testable import rejig

final class CommandTests: XCTestCase {
  /// What the menus, Settings and the search panel offer reads as words, not as a command.
  func testEveryOfferedCommandHasAPlainName() {
    for preset in ["macos", "vim", "rex"] {
      var c = Config()
      c.keys = preset
      c.modes = Config.defaultModes(preset)
      for cmds in c.commands("main") + c.commands("service") {
        XCTAssertNotEqual(title(cmds), cmds[0], preset)
      }
    }
  }

  func testEveryOfferedSnapPlaceExists() {
    let area = CGRect(x: 0, y: 0, width: 1200, height: 800)
    // measured from where the window stands, by the command itself
    let own = ["maximize-height", "maximize-width"]
    for command in Config.unbound where command.hasPrefix("snap ") {
      let name = String(command.dropFirst(5))
      if own.contains(name) { continue }
      XCTAssertNotNil(place(name, in: area, inner: 5, size: .zero), name)
    }
  }

  func testSearchHasAKeyOfItsOwnInEveryPreset() {
    for preset in ["macos", "vim", "rex"] {
      XCTAssertEqual(Config.defaultModes(preset)["main"]?["ctrl-alt-p"], ["search"], preset)
    }
  }

  func testShortcutsAreFoundByNameInAnyOrder() {
    let all = Config().commands("main")
    let found = FuzzyQuery("half left").rank(all) { Searchable(title($0)) }
    XCTAssertEqual(found.first, ["snap left-half"])
  }

  private func item(_ name: String) -> SearchItem { SearchItem(id: name, title: name, words: name) {} }

  func testSearchKeepsTheChosenRowWhenTitlesArrive() {
    let m = SearchModel()
    m.windows = [item("a"), item("b"), item("c")]
    m.find(keeping: nil)
    XCTAssertEqual(m.selected, "a")
    m.step(-1)
    XCTAssertEqual(m.selected, "c")
    m.windows = [item("b"), item("c")]
    m.find(keeping: "c")
    XCTAssertEqual(m.selected, "c")
    m.query = "b"
    XCTAssertEqual(m.found.map(\.id), ["b"])
    XCTAssertEqual(m.selected, "b")
    m.query = "zzz"
    XCTAssertNil(m.selected)
    m.step(1)  // nothing to step through
  }

  func testCommandsAreOfferedOnlyOnceSomethingIsTyped() {
    let m = SearchModel()
    m.windows = [item("Safari")]
    m.commands = [item("Split right")]
    m.find(keeping: nil)
    XCTAssertEqual(m.found.map(\.id), ["Safari"])
    m.query = "split"
    XCTAssertEqual(m.found.map(\.id), ["Split right"])
  }

  func testTheFindersDesktopIsNotAWindowToGoTo() {
    let display = CGRect(x: 0, y: 0, width: 1512, height: 982)
    func seen(_ f: CGRect, fullscreen: Bool = false, standard: Bool = false) -> Manager.Seen { (1, f, fullscreen, true, standard) }
    XCTAssertTrue(Manager.isDesktop(seen(display), [display]))
    XCTAssertFalse(Manager.isDesktop(seen(display, fullscreen: true), [display]))
    XCTAssertFalse(Manager.isDesktop(seen(display, standard: true), [display]))
    XCTAssertFalse(Manager.isDesktop(seen(CGRect(x: 0, y: 38, width: 1512, height: 944)), [display]))
  }
}
