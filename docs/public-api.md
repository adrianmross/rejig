# What is public API and what is not

[Back to the README](../README.md)


| Capability | Mechanism | Kind |
|---|---|---|
| Hotkeys | Carbon `RegisterEventHotKey` | documented public API |
| Find, focus, move, resize, close windows | Accessibility (`AXUIElement`, `AXObserver`) | documented public API |
| App, Space, wake, display events | `NSWorkspace` and `NSApplication` notifications | documented public API |
| Which Space is showing | the id in `CGSCopyManagedDisplaySpaces` (below). Without it: own invisible marker window per Space, `NSWindow.isOnActiveSpace` | **private API**, with a public fallback |
| Switch to Space N | posts your "Switch to Desktop N" shortcut (`CGEvent`) | user-configured shortcut |
| Switch to Space N with a short slide or none | only with `switching` set to that: posts a trackpad swipe (`CGEvent`) with undocumented fields (see `Swipe.swift`). Where macOS does not take it: the shortcut | public call, **undocumented fields** |
| Move a window to Space N | holds the title bar with a synthetic mouse press, then posts the shortcut | UI automation |
| Desktop numbers | `CGSCopyManagedDisplaySpaces` in `Spaces.swift`; read-only, found by name at run time. Without it: learned when switching by number, and read from the `com.apple.spaces` preferences at launch | **private API**, with a public fallback |
| Which desktop a window is on, when it is not showing | `CGSCopySpacesForWindows` in `Spaces.swift`; read-only, found by name at run time. Without it: only for windows Rejig has watched | **private API**, with a public fallback |
| A window's number, which `--window-id` takes | `_AXUIElementGetWindow` in `Win.swift`; read-only, found by name at run time. Without it: matched by app and frame, which can't tell two windows in the same place apart | **private API**, with a public fallback |
| The agent screen | `CGVirtualDisplay`, declared in `Sources/CVirtualDisplay`; only when an agent asks for it | **private API** |
| Viewing the agent screen | ScreenCaptureKit, in a Rejig window | documented public API; needs Screen Recording permission |
| Turning on the desktop shortcuts | writes `com.apple.symbolichotkeys`, then runs macOS's `activateSettings -u` so it applies without logging out | public call, undocumented keys and tool |
| Move a Space to another display | not possible | private API only; Mission Control lifts a desktop for a synthetic drag but refuses the drop on another display |
| Add, remove or go to a desktop in Mission Control | presses its buttons through Accessibility, in `Sources/Desktops` | documented public API, undocumented elements |
| Reorder desktops, and move windows between them | drags their thumbnails in Mission Control with synthetic mouse events | UI automation |
| Open or close Mission Control for a command | `CoreDockSendNotification`, found by name at run time | **private API** |
| Notice Mission Control opening | an invisible window that it hides (`.transient`), and `NSWindow.didChangeOcclusionStateNotification` | documented public API |
| Permission-granted event | `com.apple.accessibility.api` distributed notification | public API, undocumented name |
| Borders | own click-through overlay windows below and above normal windows | documented public API |

macOS's own window tiling can only be driven through menu items and covers
halves and quarters, not n-way splits, gaps or accordions, so placement here is
custom, through Accessibility.

Nothing polls, except that while Mission Control is open Rejig checks five times a second whether it still is. A reconcile runs only after an event, coalesced over 50 ms, asks
only the app that raised it (every app after a Space, display or configuration
change), and writes a window's frame only when it differs from the layout.

