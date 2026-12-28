import AppKit
import Desktops

extension Manager {
  func watchMissionControl() {
    missionControl.watch { [unowned self] open in
      self.missionControlOpen = open
      if open {
        self.mode = "main"
      } else {
        // Desktops may have come or gone by mouse.
        self.spaces.spaceChanged()
        self.needsFullRefresh = true
        self.schedule()
      }
      self.bind()
      self.showDesktopHints()
    }
  }

  var desktopKeysActive: Bool { missionControlOpen && config.missionControlKeys && !paused && !locked }

  func showDesktopHints() { desktopHints.show(desktopKeysActive ? DesktopHints.items(config.modes[Config.missionControl] ?? [:]) : []) }

  func addDesktop(_ call: Call) -> Outcome {
    guard let display = desktopScreen?.displayID else { return .failed("no display to add a desktop to") }
    changeDesktops(call) { self.missionControl.add(on: display, then: $0) }
    return .later
  }

  func removeDesktop(_ call: Call) -> Outcome {
    spaces.refresh()
    guard let n = call.number ?? desktopScreen.flatMap({ spaces.shown[$0] }) else { return .failed("no desktop to remove here") }
    guard let at = spaces.position(to: n), let display = at.screen.displayID else { return .failed("no desktop \(n)") }
    guard spaces.ranges[at.screen].map({ $0.count > 1 }) == true else { return .failed("a display keeps at least one desktop") }
    changeDesktops(call) { self.missionControl.remove(at.to, of: at.count, on: display, then: $0) }
    return .later
  }

  /// Goes to a desktop from inside Mission Control, which macOS's own shortcuts leave open.
  func showDesktop(_ n: Int, _ call: Call) -> Outcome {
    guard let at = spaces.position(to: n), let display = at.screen.displayID else { return .failed("no desktop \(n)") }
    missionControl.show(at.to, of: at.count, on: display) { call.finish($0?.rawValue) }
    return .later
  }

  private func changeDesktops(_ call: Call, _ change: (@escaping (MissionControl.Failure?) -> Void) -> Void) {
    let renumber = spaces.renumbering()
    change { failure in
      renumber()
      self.needsFullRefresh = true
      self.schedule()
      self.onChange()
      call.finish(failure?.rawValue)
    }
  }

  /// In Mission Control no window has focus, so the pointer says which display is meant.
  private var desktopScreen: NSScreen? {
    let pointed = missionControlOpen ? NSScreen.screens.first { $0.frame.contains(NSEvent.mouseLocation) } : nil
    return pointed ?? lastScreen ?? NSScreen.screens.first
  }
}

extension NSScreen {
  var displayID: CGDirectDisplayID? { deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? CGDirectDisplayID }
}
