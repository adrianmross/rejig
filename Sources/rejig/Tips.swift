import AppKit
import SwiftUI

/// Short tutorials, one feature each, like Apple's Tips: Settings lists them,
/// and one plays as the welcome's practice checklist in the corner, ticking
/// each step off as its command runs, on practice windows of its own.
struct Tip: Identifiable {
  struct Step {
    let title: String
    /// the command whose key is shown (or which is shown, typed, when no key runs it)
    let command: String
    /// what a command must start with to tick this step; the command itself by default
    var match: String? = nil
    var typed = false  // run from a terminal, not a key
    /// a pad of commands, laid out as their keys are: ticked once each has run
    var pad: [[String]] = []
  }
  /// the practice windows' own keys, as in any app: not Rejig's commands
  static let appKeys = ["practice open": ["⌘", "N"], "practice close": ["⌘", "W"]]
  let id: String
  let title: String
  let symbol: String
  let blurb: String
  var windows = 0  // practice windows to open for it
  var tiled = false  // and put into the layout
  var displays = 1  // the displays it needs
  let steps: [Step]
}

enum Tips {
  static let all: [Tip] = [
    Tip(
      id: "snap", title: "Snap a floating window", symbol: "rectangle.split.2x2",
      blurb: "A floating window snaps to corners and thirds, steps between them, and goes back to where it was.",
      windows: 1,
      steps: [
        .init(title: "Snap to the top-left corner", command: "snap top-left"),
        .init(
          title: "Try every corner", command: "snap top-left",
          pad: [["snap top-left", "snap top-right"], ["snap bottom-left", "snap bottom-right"]]),
        .init(
          title: "Step from corner to corner", command: "move left",
          pad: [["move left", "move down", "move up", "move right"]]),
        .init(
          title: "Try the thirds", command: "snap left-third",
          pad: [["snap left-third", "snap center-third", "snap right-third"]]),
        .init(
          title: "And two thirds", command: "snap left-two-thirds",
          pad: [["snap left-two-thirds", "snap right-two-thirds"]]),
        .init(title: "Zoom it to fill the screen", command: "snap maximize"),
        .init(title: "Same key to zoom back out", command: "snap maximize"),
      ]),
    Tip(
      id: "tiling", title: "Tiling, all of it", symbol: "square.grid.3x1.below.line.grid.1x2",
      blurb: "Move around the layout, rearrange it, resize it, and change its shape.",
      windows: 3, tiled: true,
      steps: [
        .init(title: "Focus along the layout", command: "focus left", pad: [["focus left", "focus right"]]),
        .init(title: "Move a window along", command: "move left", pad: [["move left", "move right"]]),
        .init(title: "Grow it", command: "resize smart +50"),
        .init(title: "Shrink it", command: "resize smart -50"),
        .init(title: "Lay the tiles the other way", command: "layout tiles horizontal vertical"),
        .init(title: "Stack them as an accordion", command: "layout accordion horizontal vertical"),
        .init(title: "Zoom one tile to fill the screen", command: "fullscreen"),
        .init(title: "Same key to zoom back out", command: "fullscreen"),
      ]),
    Tip(
      id: "float", title: "Tile or float", symbol: "rectangle.on.rectangle",
      blurb: "A window is in the layout or floats over it. Snapping floats it; one key tiles it again.",
      windows: 2,
      steps: [
        .init(title: "Put a window in the layout", command: "layout floating tiling"),
        .init(title: "Put the other one in too", command: "layout floating tiling"),
        .init(title: "Snap one out to a corner", command: "snap top-left", match: "snap "),
        .init(title: "Tile it back in", command: "layout floating tiling"),
        .init(title: "Float one out again", command: "layout floating tiling"),
        .init(title: "Centre it, floating", command: "snap center", match: "snap "),
      ]),
    Tip(
      id: "join", title: "Split and join", symbol: "rectangle.split.3x1",
      blurb: "Split a tile in two, join a window to its neighbour's tile, and flatten it all again.",
      windows: 3, tiled: true,
      steps: [
        .init(title: "Split a tile side by side", command: "split right"),
        .init(title: "Split one top and bottom", command: "split down"),
        .init(title: "Close a window: the rest fill in", command: "practice close"),
        .init(title: "Open a new one", command: "practice open"),
        .init(title: "Tile it in", command: "layout floating tiling"),
        .init(title: "Open service mode, \(serviceGlyph)", command: "mode service"),
        .init(title: "Join it with its neighbour", command: "join-with left", match: "join-with"),
        .init(title: "Flatten the layout", command: "flatten-workspace-tree"),
      ]),
    Tip(
      id: "workspaces", title: "Workspaces", symbol: "square.stack.3d.up",
      blurb: "Each desktop is a workspace. Switch between them, and send windows ahead of you.",
      windows: 1,
      steps: [
        .init(title: "Go to workspace 2", command: "workspace 2", match: "workspace "),
        .init(title: "Jump back", command: "workspace-back-and-forth"),
        .init(title: "Send a window to workspace 2", command: "move-node-to-workspace 2", match: "move-node-to-workspace"),
        .init(title: "Follow it", command: "workspace 2", match: "workspace "),
        .init(title: "Step through them in order", command: "workspace next", match: "workspace "),
      ]),
    Tip(
      id: "displays", title: "More than one display", symbol: "display.2",
      blurb: "Each display keeps its own workspace. Windows and whole workspaces move across.",
      windows: 1, displays: 2,
      steps: [
        .init(title: "Send a window to the next display", command: "move-to-display next"),
        .init(title: "And back", command: "move-to-display prev"),
        .init(title: "Focus across displays", command: "focus right", match: "focus "),
        .init(title: "Move a whole workspace across", command: "move-workspace-to-monitor --wrap-around next"),
      ]),
    Tip(
      id: "agents", title: "Agents", symbol: "sparkles.rectangle.stack",
      blurb: "Give an agent its own screen, with no monitor, where it works without moving yours. Run these in a terminal.",
      steps: [
        .init(title: "Make the agent screen and watch it", command: "rejig agent-screen show", match: "agent-screen", typed: true),
        .init(
          title: "Park a practice window there", command: "rejig hold --window-id \"$(rejig practice)\" --by me --agent-screen",
          match: "hold", typed: true),
        .init(title: "See what is held", command: "rejig list-windows", match: "list-windows", typed: true),
        .init(title: "Give it back", command: "rejig release", match: "release", typed: true),
        .init(title: "Put the agent screen away", command: "rejig agent-screen off", match: "agent-screen", typed: true),
      ]),
    Tip(
      id: "scripts", title: "Scripts", symbol: "terminal",
      blurb: "Every command runs from a terminal too, and answers in JSON. Run these in a terminal: a window's id is the number list-windows gives, shown on each practice window.",
      windows: 2, tiled: true,
      steps: [
        .init(title: "List the windows", command: "rejig list-windows", match: "list-windows", typed: true),
        .init(title: "List the workspaces", command: "rejig list-workspaces", match: "list-workspaces", typed: true),
        .init(title: "Focus a window by its id", command: "rejig focus --window-id ID1", match: "focus", typed: true),
        .init(title: "Snap one from a script", command: "rejig snap top-left --window-id ID2", match: "snap", typed: true),
      ]),
  ]

  /// Tips played to the end, kept across launches.
  static var finished: Set<String> {
    get { Set(UserDefaults.standard.stringArray(forKey: "tipsFinished") ?? []) }
    set { UserDefaults.standard.set(Array(newValue), forKey: "tipsFinished") }
  }

  /// Plays a tip: set by the app delegate, which owns the welcome window.
  static var start: (Tip) -> Void = { _ in }
}

/// The Tips tab: a card per tip.
struct TipsView: View {
  @State private var finished = Tips.finished

  var body: some View {
    ScrollView {
      HStack {
        Button("Replay the Welcome") { delegate.tour() }
        Button("Open a Practice Window") { delegate.practice() }
        Spacer()
      }
      .padding([.top, .horizontal], 20)
      LazyVGrid(columns: [GridItem(.flexible(), spacing: 14), GridItem(.flexible(), spacing: 14)], spacing: 14) {
        ForEach(Tips.all) { card($0) }
      }
      .padding(20)
    }
    .onAppear { finished = Tips.finished }
  }

  private func card(_ tip: Tip) -> some View {
    let short = NSScreen.screens.count < tip.displays
    return VStack(alignment: .leading, spacing: 8) {
      HStack {
        Image(systemName: tip.symbol).font(.system(size: 22)).foregroundStyle(Color.accentColor)
        Spacer()
        if finished.contains(tip.id) { Image(systemName: "checkmark.circle.fill").foregroundStyle(.green) }
      }
      Text(tip.title).font(.headline)
      Text(tip.blurb).font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
      Spacer(minLength: 4)
      HStack {
        Text("\(tip.steps.count) steps").font(.caption).foregroundStyle(.secondary)
        Spacer()
        Button(finished.contains(tip.id) ? "Again" : "Try It") { Tips.start(tip) }
          .disabled(short)
          .help(short ? "Needs a second display" : "Opens the steps in the corner, with practice windows to try them on")
      }
    }
    .padding(14)
    .frame(maxWidth: .infinity, minHeight: 170, alignment: .topLeading)
    .background(.quaternary.opacity(0.5), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
  }
}
