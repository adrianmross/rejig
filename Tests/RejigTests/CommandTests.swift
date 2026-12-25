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

  func testALauncherIsToldWhatToRun() {
    let window = SearchItem(id: "window 3", title: "Notes", words: "", command: "reveal --window-id 42") {}
    XCTAssertEqual(window.offer?["kind"] as? String, "window")
    XCTAssertEqual(window.offer?["command"] as? String, "reveal --window-id 42")
    XCTAssertNil(window.offer?["confirm"])
    // no number yet: nothing a launcher could open it by
    XCTAssertNil(item("a").offer)
    let close = SearchItem(id: "c", title: "Close", isCommand: true, words: "", command: "close-all-windows-but-current") {}
    XCTAssertEqual(close.offer?["confirm"] as? Bool, true)
  }

  func testSpotlightFindsAFileForEachCommand() throws {
    func item(_ title: String, _ command: String?) -> SearchItem {
      SearchItem(id: title, title: title, isCommand: true, words: "", command: command) {}
    }
    let folder = FileManager.default.temporaryDirectory.appendingPathComponent("rejig-spotlight-\(UUID().uuidString)", isDirectory: true)
    defer { try? FileManager.default.removeItem(at: folder) }
    func there() throws -> Set<String> { Set(try FileManager.default.contentsOfDirectory(atPath: folder.path)) }
    let files = Spotlight.files([
      item("Left third", "left-third"), item("a/b", "reveal --window-id 1"), item("a:b", "reveal --window-id 2"), item("No number", nil),
      item("Close", "close-all-windows-but-current"),
    ])
    Spotlight.write(files, to: folder)
    XCTAssertEqual(try there(), ["Left third.rejigcommand", "a-b.rejigcommand", "a-b 2.rejigcommand"])
    let left = folder.appendingPathComponent("Left third.rejigcommand")
    XCTAssertEqual(Spotlight.command(left, in: folder), "left-third")
    // the same file anywhere else runs nothing
    XCTAssertNil(Spotlight.command(left, in: folder.appendingPathComponent("other")))
    Spotlight.write(Spotlight.files([item("Left third", "left-third")]), to: folder)
    XCTAssertEqual(try there(), ["Left third.rejigcommand"])
  }

  func testTheFindersDesktopIsNotAWindowToGoTo() {
    let display = CGRect(x: 0, y: 0, width: 1512, height: 982)
    func seen(_ f: CGRect, fullscreen: Bool = false, standard: Bool = false) -> Manager.Seen { (1, f, fullscreen, true, standard) }
    XCTAssertTrue(Manager.isDesktop(seen(display), [display]))
    XCTAssertFalse(Manager.isDesktop(seen(display, fullscreen: true), [display]))
    XCTAssertFalse(Manager.isDesktop(seen(display, standard: true), [display]))
    XCTAssertFalse(Manager.isDesktop(seen(CGRect(x: 0, y: 38, width: 1512, height: 944)), [display]))
  }

  func testWindowsAreListedFrontToBack() {
    XCTAssertEqual(ServerWindow.list().filter(\.onScreen).map(\.number), ServerWindow.list(.optionOnScreenOnly).map(\.number))
  }

  func testAWindowIsTheOneShowingAtItsFrame() {
    let m = Manager(), frame = CGRect(x: 5, y: 40, width: 1502, height: 937)
    m.wins[1] = Win(el: AXUIElementCreateApplication(99_999_999), pid: 99_999_999)
    func listed(_ number: CGWindowID, showing: Bool) -> ServerWindow? {
      ServerWindow([
        kCGWindowNumber as String: number, kCGWindowOwnerPID as String: pid_t(99_999_999), kCGWindowIsOnscreen as String: showing,
        kCGWindowBounds as String: frame.dictionaryRepresentation,
      ])
    }
    let list = [listed(7, showing: false), listed(8, showing: true)].compactMap { $0 }
    XCTAssertEqual(m.windowNumbers(list, [1: frame]), [8: 1])
  }
}
