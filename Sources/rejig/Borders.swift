import AppKit
import TileCore

/// A window that stays where it is put. macOS moves one that reaches behind the menu bar down to the bar's
/// lower edge when it is shown, and a mark drawn in it would come down with it.
private final class Overlay: NSWindow {
  override func constrainFrameRect(_ frame: NSRect, to _: NSScreen?) -> NSRect { frame }
}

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

  /// One window's outline.
  struct Mark: Equatable {
    var id: Int
    var rect: CGRect
    var active: Bool
  }

  /// `covers`: the windows in front of the focused one, which its mark must not be painted across.
  /// `sweep`: all the ground the focused window will cover, while it is on its way somewhere.
  func update(_ marks: [Mark], _ style: Config.Border, glow: Bool = false, covers: [CGRect] = [], sweep: CGRect? = nil) {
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
    let margin = style.width * 4 + 16
    for o in overlays {
      let screen = screens[o.screen], area = screen.axFrame
      let mark = marks.first { $0.active && area.contains($0.rect.centre) }
      // the mark needs a window just wide enough for the ring or halo past
      // the frame, clamped a point shy of the display so it can never cover
      // the Space. When the focused window fills the display anyway, that
      // box still covers it — the mark is hidden and the halo falls back to
      // the underlay, peeking out from under the window at the edges.
      var box = mark.map { $0.rect.insetBy(dx: -margin, dy: -margin).intersection(area.insetBy(dx: 1, dy: 1)) }
      let covering = box.map { $0.width >= area.width - 8 && $0.height >= area.height - 8 } ?? false
      if o.view.above {
        guard let mark, !covering else {
          o.window.orderOut(nil)
          o.view.show(nil)
          continue
        }
        // on the move, one window for the whole way: only the ring in it moves, so the two can't come apart
        if let sweep {
          let way = sweep.insetBy(dx: -margin, dy: -margin).intersection(area.insetBy(dx: 1, dy: 1))
          let whole = way.width >= area.width - 8 && way.height >= area.height - 8
          box = whole ? way.intersection(area.insetBy(dx: 5, dy: 5)) : way
        }
        let to = screen.flipped(box!)
        if o.window.frame != to { o.window.setFrame(to, display: false) }
        if !o.window.isVisible { o.window.orderFrontRegardless() }
        o.view.show(.init(style: style, glow: glow, origin: box!.origin, size: box!.size, covers: covers, marks: [mark]))
      } else {
        // each display draws its own windows only: a halo at the edge would spill onto the display next door
        let here = marks.filter { area.contains($0.rect.centre) && ($0.active ? !glow || covering : style.others && !glow) }
        let frame = screen.flipped(o.window.frame)
        o.view.show(.init(style: style, glow: glow, origin: frame.origin, size: frame.size, marks: here))
      }
      if o.window.alphaValue == 0 {
        CATransaction.flush()  // never a frame of what was drawn before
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
    let w = Overlay(contentRect: rect, styleMask: .borderless, backing: .buffered, defer: false)
    let view = BorderView(above: above)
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

/// Draws the marks as layers, which the window server moves, fades and recolours by itself: a ring that
/// follows a gliding window costs no drawing of ours.
private final class BorderView: NSView {
  /// Everything a drawing depends on, in Accessibility coordinates: the same again changes nothing.
  struct Drawing: Equatable {
    var style: Config.Border
    var glow: Bool  // a soft halo round the focused window instead of hard borders
    var origin: CGPoint
    var size: CGSize
    var covers: [CGRect] = []
    var marks: [Borders.Mark] = []
  }
  let above: Bool
  private var drawing: Drawing?
  private var layers: [Int: Ring] = [:]
  private let stage = CALayer()  // inside the turned-over layer, so its mask is turned over with it
  private static let fade = 0.05

  // ponytail: macOS doesn't report a window's corner radius. 18 is a guess on
  // the round side, so the top overlay never paints over a window's corner.
  private static let radius: CGFloat = 18

  init(above: Bool) {
    self.above = above
    super.init(frame: .zero)
    // a layer of our own, set before `wantsLayer`, is ours to fill
    let root = CALayer()
    root.addSublayer(stage)
    layer = root
    wantsLayer = true
  }

  required init?(coder _: NSCoder) { nil }

  // top-left origin, like Accessibility frames. AppKit sets the root layer's own flag from this, over any we give it
  override var isFlipped: Bool { true }

  func show(_ new: Drawing?) {
    guard new != drawing else { return }
    drawing = new
    CATransaction.begin()
    defer { CATransaction.commit() }
    CATransaction.setAnimationDuration(BorderView.fade)
    let marks = new?.marks ?? []
    for (id, ring) in layers where !marks.contains(where: { $0.id == id }) {
      ring.removeFromSuperlayer()
      layers[id] = nil
    }
    guard let new else { return }
    let scale = window?.backingScaleFactor ?? 2
    let bounds = CGRect(origin: .zero, size: new.size)
    stage.mask = new.covers.isEmpty ? nil : BorderView.hole(new.covers.map { $0.offsetBy(dx: -new.origin.x, dy: -new.origin.y) }, in: bounds)
    for mark in marks {
      let fresh = layers[mark.id] == nil
      let ring = layers[mark.id] ?? Ring()
      ring.draw(mark.rect.offsetBy(dx: -new.origin.x, dy: -new.origin.y), mark.active, new, above: above, radius: BorderView.radius, scale: scale)
      if fresh {
        layers[mark.id] = ring
        stage.addSublayer(ring)
        let fade = CABasicAnimation(keyPath: "opacity")
        fade.fromValue = 0
        fade.duration = BorderView.fade
        ring.add(fade, forKey: "fade")
      }
      ring.zPosition = mark.active ? 1 : 0  // the active colour wins where neighbours share a gap
    }
  }

  /// A mask that shows all of `bounds` but these; they may overlap one another.
  static func hole(_ rects: [CGRect], in bounds: CGRect) -> CAShapeLayer {
    let mask = CAShapeLayer()
    mask.path = rects.reduce(CGPath(rect: bounds, transform: nil)) { $0.subtracting(CGPath(rect: $1, transform: nil)) }
    return mask
  }
}

/// One mark: a hard ring, or a halo.
private final class Ring: CALayer {
  private let ring = CAShapeLayer()
  private let halo = CALayer()
  private let outside = CAShapeLayer()  // the halo never paints over the window itself

  override init() {
    super.init()
    outside.fillRule = .evenOdd
    ring.fillRule = .evenOdd
    let holder = CALayer()
    holder.mask = outside
    holder.addSublayer(halo)
    halo.shadowOffset = .zero
    addSublayer(holder)
    addSublayer(ring)
    // colours ease from one to the other; places are ours to set, frame by frame
    let still: [String: CAAction] = ["path": NSNull(), "shadowPath": NSNull(), "position": NSNull(), "bounds": NSNull(), "zPosition": NSNull(), "hidden": NSNull()]
    for l in [self, holder, halo, ring, outside] { l.actions = still }
  }

  override init(layer: Any) { super.init(layer: layer) }
  required init?(coder _: NSCoder) { nil }

  func draw(_ rect: CGRect, _ active: Bool, _ d: BorderView.Drawing, above: Bool, radius: CGFloat, scale: CGFloat) {
    func rounded(_ r: CGRect, _ radius: CGFloat) -> CGPath {
      let most = max(0, min(radius, r.width / 2, r.height / 2))
      return CGPath(roundedRect: r, cornerWidth: most, cornerHeight: most, transform: nil)
    }
    let width = d.style.width
    ring.isHidden = d.glow
    halo.isHidden = !d.glow
    let window = rounded(rect, radius)
    if d.glow {
      let around = CGMutablePath()
      around.addRect(rect.insetBy(dx: -width * 8 - 32, dy: -width * 8 - 32))
      around.addPath(window)
      outside.path = around
      halo.shadowPath = window
      halo.shadowRadius = width * 1.5
      halo.shadowOpacity = 1
      halo.shadowColor = d.style.activeColor.cgColor
      return
    }
    let path = CGMutablePath()
    path.addPath(rounded(rect.insetBy(dx: -width, dy: -width), radius + width))
    // below, the ring reaches under the window to fill the slivers at its
    // rounded corners; above, it stops at the frame
    path.addPath(above ? window : rounded(rect.insetBy(dx: 8, dy: 8), 6))
    ring.contentsScale = scale
    ring.path = path
    ring.fillColor = (active ? d.style.activeColor : d.style.inactiveColor).cgColor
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

  /// `rect` in Accessibility coordinates (top-left origin); nil takes it away. It grows out of the
  /// place itself, and slides from one place to the next.
  func show(_ rect: CGRect?) {
    guard let rect else { return window.orderOut(nil) }
    let to = CGRect(x: rect.minX, y: NSScreen.top - rect.maxY, width: rect.width, height: rect.height)
    if !window.isVisible {
      window.setFrame(to.insetBy(dx: to.width * 0.04, dy: to.height * 0.04), display: true)
      window.alphaValue = 0
      window.orderFrontRegardless()
    }
    NSAnimationContext.runAnimationGroup { c in
      c.duration = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion ? 0 : 0.2
      c.timingFunction = CAMediaTimingFunction(controlPoints: 0.16, 1, 0.3, 1)
      window.animator().setFrame(to, display: true)
      window.animator().alphaValue = 1
    }
  }
}
