import Foundation

let commands: [(usage: String, does: String)] = [
  ("focus left|down|up|right", "focus the window on that side; with a window flag and no direction, that window"),
  ("focus recent", "back to the window used before this one, of those showing"),
  ("open <app> [--toggle]", "go to an app, by name or bundle ID: its window last used, on any desktop, then its next one; opens it if it is not running; --toggle hides it when it is already in front"),
  ("move left|down|up|right", "move the window: a tile within the layout, a floating one through halves and displays"),
  ("move --frame x,y,w,h", "float the window at an exact frame, in points from the main display's top-left"),
  ("snap <place>|restore", "left-half, right-half, top-half, bottom-half, top-left, top-right, bottom-left, bottom-right, left-third, center-third, right-third, left-two-thirds, right-two-thirds, first-fourth, second-fourth, third-fourth, last-fourth, top-left-sixth (and top-center, top-right, bottom-left, bottom-center, bottom-right), center, reasonable-size, maximize, almost-maximize, maximize-height, maximize-width"),
  ("move-to-display next|prev", "send the window to the next display, left to right"),
  ("stack next|prev", "focus the next window piled on the same spot as this one"),
  ("layout floating|tiling|floating tiling", "float the window, put it in the layout, or whichever of the two it is not"),
  ("layout tiles|accordion horizontal vertical", "change the layout the window is in"),
  ("join-with left|down|up|right", "put the window and the one on that side in a tile of their own"),
  ("flatten-workspace-tree", "lay this workspace's tiles out afresh, side by side and all of a size"),
  ("balance", "make this workspace's tiles the same size, the layout as it is"),
  ("close-all-windows-but-current", "close every other tiled window on this workspace; apps still ask about unsaved work"),
  ("move-workspace-to-monitor [next|prev]", "send this workspace's tiles to the next display"),
  ("minimize", "send the window to the Dock"),
  ("fullscreen", "fill the workspace, or go back"),
  ("split right|down", "the next window opened or picked takes half of this one's tile"),
  ("resize smart <n>", "grow or shrink the window by n points: a tile within the layout, a floating one about its centre"),
  ("workspace <n>|next|prev", "switch desktop; returns when it has arrived"),
  ("workspace new | workspace remove [n]", "add a desktop, or remove desktop n or the one showing, whose windows go next door; opens Mission Control for a moment"),
  ("workspace undo", "take back the last desktop added or removed, or the window sent to a new one; again for the one before"),
  ("workspace remove-empty", "remove every desktop without windows, but not one that is showing or has a name"),
  ("workspace name [n] [text | --clear]", "name desktop n, or the one showing; without text, asks for it"),
  ("move-node-to-workspace new [--stay]", "add a desktop and send the window there"),
  ("workspace-back-and-forth", "switch to the desktop you were on before"),
  ("move-node-to-workspace <n> [--stay]", "send the window to a desktop; --stay puts your desktop, focus and pointer back; in Mission Control it always stays"),
  ("fetch [--workspace <n>]", "bring a window from a hidden desktop to this one"),
  ("hold [--by <name>] [--agent-screen | --workspace <n>] [--owner-pid <pid>]", "an agent takes the window: never tiled, resized or focused until released, or until that process exits; --agent-screen also moves it to the display with no monitor"),
  ("agent-screen [show|tile|off]", "make the agent screen and print where it is as JSON; show opens a live view of it; tile lays its windows out too; off removes it"),
  ("practice [--agent-screen] [--tile] | practice close", "open a spare window and print its number; close them all"),
  ("style highlight|shadow|plain", "how tiled windows are marked, until the config is next read"),
  ("release", "give held windows back, to where they were: one with a window flag, otherwise all"),
  ("search [text]", "open the search panel, for windows on any desktop and every command, with the text typed into it; with the panel off, your launcher"),
  ("notify blocked|done|error|clear [text] [--by <name>]", "say that the window you run in, or the one named, needs its user; clear takes it back. Works while the screen is locked"),
  ("attend [n]", "go to what needs you: the most pressing, or notice n"),
  ("hook zsh", "a snippet for ~/.zshrc: a command that took a while tells you when it is done"),
  ("items", "JSON for a launcher: every window, the last used first, then every command, each with a title, a subtitle and the command that opens or runs it"),
  ("reveal --window-id <id>", "go to a window wherever it is: minimized, or on another desktop"),
  ("list-windows", "JSON: id, pid, app, title, workspace, display, frame, state, heldBy, visible, focused"),
  ("list-workspaces", "JSON: number, display, visible, focused, name"),
  ("events", "events as JSON lines until interrupted: window-opened, window-closed, focus-changed, workspace-changed, held-changed, screen-locked, screen-unlocked, needs-you, needs-you-over; and from Rex: terminal-status, terminal-exited, terminal-bell, session-opened, session-closed"),
  ("tiling on|off|toggle", "tiling for this workspace"),
  ("pause [on|off|toggle]", "stop every key and all tiling, or start again; commands still work"),
  ("status", "JSON: version, accessibility, paused, locked, mode, tiling, workspace, and problems, such as a mistake in the config"),
  ("diagnostics", "a report for troubleshooting, as Copy Diagnostics in the menu gives"),
  ("mode <name>", "listen for the keys of another mode, such as service; main goes back"),
  ("enable-desktop-shortcuts", "turn on macOS's Switch to Desktop 1 to 9, which workspaces need"),
  ("menu", "open the menu bar menu, as choosing Rejig in a launcher does"),
  ("reload-config", "read the config file again"),
  ("settings [tab] | welcome [step] | onboarding", "open Settings, the tutorial, or the setup step"),
  ("version", "Rejig's version"),
  ("api", "this list as JSON"),
  ("skill show|install", "the guide for agents, or put it where Claude Code finds it"),
]

let usage =
  """
  rejig <command> [--window-id <CGWindowID> | --rex-session <label>]
  Acts on the focused window unless told which. Exit status 1 comes with the reason on stderr.


  """ + commands.map { "  \($0.usage)\n      \($0.does)" }.joined(separator: "\n")

func help(_ command: String) -> String {
  let found = commands.filter { c in c.usage.components(separatedBy: " | ").contains { $0.split(separator: " ").first.map(String.init) == command } }
  return found.isEmpty ? usage : found.map { "rejig \($0.usage)\n    \($0.does)" }.joined(separator: "\n")
}

/// The executable may have been run through a symlink, so read Info.plist.
let version: String = {
  let app = (Bundle.main.executableURL ?? URL(fileURLWithPath: CommandLine.arguments[0])).resolvingSymlinksInPath()
  let info = NSDictionary(contentsOf: app.deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("Info.plist"))
  return info?["CFBundleShortVersionString"] as? String ?? "development build"
}()

let skill = """
  ---
  name: rejig
  description: Use the rejig CLI to arrange macOS windows, send them to other desktops, hold windows for automation, and listen for window events.
  ---

  # Rejig

  Rejig is the window manager on this Mac. Workspaces are real macOS desktops,
  numbered as Mission Control counts them. `rejig <command>` talks to the app,
  waits until the command has finished, and exits 1 with the reason on stderr
  if it failed. `rejig api` lists every command as JSON.

  ## Rules

  - Name your window. Without `--window-id <CGWindowID>` (or `--rex-session
    <label>` for a Rex window) a command acts on whatever the user has focused,
    which is theirs, not yours.
  - Take what you automate: `rejig hold --window-id ID --by <your name>
    --owner-pid $$`. A held window is never tiled, resized or focused by Rejig,
    and is released when that process exits. `rejig release --window-id ID`
    when you are done. The user sees held windows in the menu and can take
    them back; `held-changed` tells you.
  - Work on the agent screen when you can: `rejig hold --window-id ID
    --agent-screen` moves the window to a display with no monitor. Nothing
    slides and the user is not interrupted; `release` puts it back where it was.
    The user can watch it with "Show Agent Screen" in the menu.
  - Changing desktop is visible: the screen slides. `move-node-to-workspace N
    --stay` and `fetch` each slide twice and hold the title bar for half a
    second. Batch such work and ask before a long run of it.
  - A flag or word Rejig doesn't know stops the command, with exit status 1.
    `rejig <command> --help` explains one command and runs nothing.
  - Read state, don't assume it: `rejig list-windows` and `rejig
    list-workspaces` print JSON. A window on a hidden desktop that Rejig has
    never watched has state `unseen` and no title.

  ## Recipes

  Find a window:

      rejig list-windows | jq '.[] | select(.app == "Safari") | {id, title, workspace}'

  Park a window out of the user's way, work on it, bring it back:

      rejig hold --window-id "$id" --by me --owner-pid $$ --agent-screen
      rejig release --window-id "$id"

  The same on a real desktop the user can switch to (this one slides):

      rejig hold --window-id "$id" --by me --owner-pid $$ --workspace 4
      rejig fetch --window-id "$id"
      rejig release --window-id "$id"

  Give a window an exact size for a recording:

      rejig move --frame 100,100,1600,1000 --window-id "$id"

  Tell the user you are stuck, or done, when they are elsewhere (not in Rex: use
  its program status there, which Rejig hears):

      rejig notify blocked "Which account should I use?" --by me
      rejig notify clear --by me

  Everything a launcher can offer, and how to run one of them:

      rejig items | jq -r '.[] | [.title, .command] | @tsv'
      rejig "reveal --window-id $id"

  Wait for something instead of sleeping:

      rejig events | jq -c 'select(.event == "window-opened")'

  The window showing a Rex session:

      rejig move-node-to-workspace 3 --rex-session "$label" --stay

  A harmless window to test on: `rejig practice`.
  """
