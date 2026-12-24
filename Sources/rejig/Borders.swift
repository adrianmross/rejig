import AppKit
import TileCore

/// Borders around tiled windows, with public API only. Two click-through
/// overlays per display:
///
/// - one just below normal windows draws every border. Windows cover all of it
///   but the part in the gaps, so nothing has to be ordered against the window a
///   border belongs to. Window shadows fall on it and dim it.
/// - one just above normal windows redraws the focused window's border, outside
///   its frame only, so the active colour is exact. The focused window is in
///   front, so this never covers another window's content. It is only ever as
///   big as the mark needs: a window above everything that covers a whole
///   Space reads to Mission Control as the Space's surface, and its strip
///   thumbnail paints just that.
///
/// A floating window is marked only while it has focus: any other time its
/// border would sit under, or over, whatever it overlaps.
final class Borders {
  private var overlays: [(window: NSWindow, view: BorderView, screen: Int)] = []
  private var layout = (screens: [CGRect](), on: false)

  /// `covers`: the windows in front of the focused one, which its mark must not be painted across.
  func update(
    _ rects: [(rect: CGRect, active: Bool)], _ style: Config.Border, glow: Bool = false, covers: [CGRect] = []
  ) {
    let screens = NSScreen.screens
    // a window above everything that covers a whole Space reads to Mission
    // Control as the Space's surface, and its strip thumbnail paints just
    // that — leaving the real windows out. The underlay stays put below
    // every window where it's harmless; the overlay with the focused
    // window's mark is only ever as big as the mark needs.
    let want = (screens.map(overlayFrame), style.width > 0)
    if layout != want {
      layout = want
      overlays.forEach { $0.window.close() }
      overlays = style.width > 0
        ? screens.indices.flatMap { i in
          [overlay(i, above: false, rect: overlayFrame(screens[i])), overlay(i, above: true)]
        } : []
    }
    for o in overlays {
      let area = screens[o.screen].axFrame
      var drawing = BorderView.Drawing(style: style, glow: glow)
      // the mark needs a window just wide enough for the ring or halo past
      // the frame, clamped a point shy of the display so it can never cover
      // the Space. When the focused window fills the display anyway, that
      // box still covers it — the mark is hidden and the halo falls back to
      // the underlay, peeking out from under the window at the edges.
      let mark = rects.first(where: { $0.active && area.contains($0.rect.centre) })?.rect
      let box = mark.map {
        $0.insetBy(dx: -style.width * 4 - 16, dy: -style.width * 4 - 16).intersection(area.insetBy(dx: 1, dy: 1))
      }
      let covering = box.map { $0.width >= area.width - 8 && $0.height >= area.height - 8 } ?? false
      if o.view.above {
        guard let mark, let box, !covering else {
          o.window.orderOut(nil)
          o.view.drawing = nil
          continue
        }
        o.window.setFrame(screens[o.screen].flipped(box), display: false)
        o.window.orderFrontRegardless()
        let origin = screens[o.screen].flipped(o.window.frame).origin
        drawing.size = box.size
        drawing.covers = covers.map { $0.offsetBy(dx: -origin.x, dy: -origin.y) }
        drawing.marks = [.init(rect: mark.offsetBy(dx: -origin.x, dy: -origin.y), active: true)]
      } else {
        drawing.underGlow = covering
        let origin = screens[o.screen].flipped(o.window.frame).origin
        // each display draws its own windows only: a halo at the edge would spill onto the display next door
        drawing.marks = rects.filter { area.contains($0.rect.centre) }
          .map { .init(rect: $0.rect.offsetBy(dx: -origin.x, dy: -origin.y), active: $0.active) }
      }
      o.view.drawing = drawing
      if o.window.alphaValue == 0 {
        o.view.displayIfNeeded()  // never a frame of what was drawn before
        o.window.alphaValue = 1
      }
    }
  }

  /// The focused window's mark off at once: nothing is drawn, the window server just stops showing it.
  func dim() { overlays.filter { $0.view.above }.forEach { $0.window.alphaValue = 0 } }

  /// The display's frame, one point shy on every side. An overlay exactly
  /// covering the screen reads to Mission Control as the Space's surface, and
  /// every redraw then rewrites the desktop's strip thumbnail to just what we
  /// paint — leaving its real windows out. One point off keeps it a mere window.
  private func overlayFrame(_ screen: NSScreen) -> CGRect {
    screen.frame.insetBy(dx: 1, dy: 1)
  }

  private func overlay(_ screen: Int, above: Bool, rect: CGRect = .zero) -> (NSWindow, BorderView, Int) {
    let w = NSWindow(contentRect: rect, styleMask: .borderless, backing: .buffered, defer: false)
    let view = BorderView()
    view.above = above
    w.isReleasedWhenClosed = false
    w.isOpaque = false
    w.backgroundColor = .clear
    w.hasShadow = false
    w.ignoresMouseEvents = true
    w.level = NSWindow.Level(rawValue: NSWindow.Level.normal.rawValue + (above ? 1 : -1))
    // transient: put away with the windows when Mission Control shows them all
    w.collectionBehavior = [.canJoinAllSpaces, .transient, .ignoresCycle]
    w.contentView = view
    if !rect.isEmpty { w.orderFrontRegardless() }
    return (w, view, screen)
  }
}

private final class BorderView: NSView {
  struct Mark: Equatable {
    var rect: CGRect
    var active: Bool
  }
  /// Everything a drawing depends on: the same again is not drawn again, and a display's worth of
  /// borders is asked for on every look round.
  struct Drawing: Equatable {
    var style: Config.Border
    var glow: Bool  // a soft halo round the focused window instead of hard borders
    var underGlow = false  // the mark window can't fly: the halo shows under it instead
    var size = CGSize.zero
    var covers: [CGRect] = []
    var marks: [Mark] = []
  }
  var above = false
  var drawing: Drawing? { didSet { if drawing != oldValue { needsDisplay = true } } }
  override var isFlipped: Bool { true }  // top-left origin, like Accessibility frames

  override func draw(_: NSRect) {
    guard let drawing else { return }
    let style = drawing.style
    // ponytail: macOS doesn't report a window's corner radius. 18 is a guess on
    // the round side, so the top overlay never paints over a window's corner.
    let radius: CGFloat = 18
    // one clip per window in front, each cutting its own frame out: they may overlap one another
    for cover in drawing.covers {
      let clip = NSBezierPath(rect: bounds)
      clip.append(NSBezierPath(rect: cover))
      clip.windingRule = .evenOdd
      clip.addClip()
    }
    // inactive first, so the active colour wins where neighbours share a gap
    for mark in drawing.marks.sorted(by: { !$0.active && $1.active }) {
      let (rect, active) = (mark.rect, mark.active)
      if drawing.glow {
        guard above || drawing.underGlow, active else { continue }
        let window = NSBezierPath(roundedRect: rect, xRadius: radius, yRadius: radius)
        let outside = NSBezierPath(rect: bounds)
        outside.append(window)
        outside.windingRule = .evenOdd
        NSGraphicsContext.saveGraphicsState()
        outside.addClip()  // the halo never paints over the window itself
        let halo = NSShadow()
        halo.shadowBlurRadius = style.width * 3
        halo.shadowColor = style.activeColor
        halo.set()
        style.activeColor.setFill()
        window.fill()
        NSGraphicsContext.restoreGraphicsState()
        continue
      }
      let ring = NSBezierPath(
        roundedRect: rect.insetBy(dx: -style.width, dy: -style.width), xRadius: radius + style.width,
        yRadius: radius + style.width)
      // below, the ring reaches under the window to fill the slivers at its
      // rounded corners; above, it stops at the frame
      ring.append(
        above
          ? NSBezierPath(roundedRect: rect, xRadius: radius, yRadius: radius)
          : NSBezierPath(roundedRect: rect.insetBy(dx: 8, dy: 8), xRadius: 6, yRadius: 6))
      ring.windingRule = .evenOdd
      (active ? style.activeColor : style.inactiveColor).setFill()
      ring.fill()
    }
  }
}

/// Where a window dragged to a screen edge will land, shown while the button is still down.
final class Footprint {
  private lazy var window: NSWindow = {
    let w = NSWindow(contentRect: .zero, styleMask: .borderless, backing: .buffered, defer: false)
    w.isReleasedWhenClosed = false
    w.isOpaque = false
    w.backgroundColor = .clear
    w.ignoresMouseEvents = true
    w.level = .floating
    w.collectionBehavior = [.transient, .ignoresCycle]
    let box = NSBox()
    box.boxType = .custom
    box.cornerRadius = 14
    box.borderWidth = 2
    box.borderColor = .controlAccentColor
    box.fillColor = NSColor.controlAccentColor.withAlphaComponent(0.22)
    w.contentView = box
    return w
  }()

  /// `rect` in Accessibility coordinates (top-left origin); nil takes it away.
  func show(_ rect: CGRect?) {
    guard let rect else { return window.orderOut(nil) }
    window.setFrame(
      CGRect(x: rect.minX, y: NSScreen.top - rect.maxY, width: rect.width, height: rect.height),
      display: true)
    window.orderFrontRegardless()
  }
}
