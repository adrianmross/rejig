# Limitations

[Back to the README](../README.md)

What Rejig can't do, and what has had little or no testing. Checked on macOS
27.2.

## By design

- **Switching workspaces plays the macOS slide.** Workspaces are real Spaces.
  `switching` can shorten or skip the slide, see
  [configuration](configuration.md).
- **Sending a window to another workspace takes the pointer** for about half a
  second, because it drags the title bar while the desktop changes. A window
  without a title bar can stay behind.
- **Adding or removing a desktop shows Mission Control.** macOS has no public way
  to do it, so Rejig presses Mission Control's own buttons. A workspace number
  with no desktop is refused.
- **A Space can't move to another display.** `move-workspace-to-monitor` moves
  its tiled windows instead. macOS itself remembers which desktops belong to
  which display.
- **Full-screen apps are left alone.** `fullscreen` fills the workspace rather
  than making a full-screen Space.
- **Focus goes to the nearest window** in a direction, floating ones included. It
  doesn't walk the layout tree.
- **Windows that can't be resized float**, or keep their own size in the layout
  with `fixedSize: tile`.
- **Snapping by dragging needs macOS's own edge tiling off.**

## Little tested

- macOS 27.3
- More than one display
- Stage Manager's strip
- Keyboards other than US
- Tabs in apps other than TextEdit
