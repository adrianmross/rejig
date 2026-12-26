import AppKit
import TileCore

/// Allows frames behind the menu bar, which NSWindow would otherwise move down.
private final class Overlay: NSWindow {
  override func constrainFrameRect(_ frame: NSRect, to _: NSScreen?) -> NSRect { frame }
}

/// Draws borders in two click-through overlays per display:
///
/// - One below normal windows draws all borders. Windows cover everything except the gaps.
/// - One above them redraws the focused window's border at full strength, since window shadows dim the lower
///   one. It is kept as small as possible (see `overlayFrame`).
///
/// Floating windows only get a border while focused.
final class Borders {
  private var overlays: [(window: NSWindow, view: BorderView, screen: Int)] = []
  private var layout = (screens: [CGRect](), on: false)

  struct Mark: Equatable {
    var id: Int
    var rect: CGRect
    var active: Bool
  }

  /// `covers` are windows in front of the focused one, to be cut out of its border. `sweep` is the area it
  /// crosses while gliding.
  func update(_ marks: [Mark], _ style: Config.Border, glow: Bool = false, covers: [CGRect] = [], sweep: CGRect? = nil) {
    let screens = NSScreen.screens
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
      // If the focused window fills the display, its overlay would too. Hide it then and draw the glow in the
      // lower one.
      var box = mark.map { $0.rect.insetBy(dx: -margin, dy: -margin).intersection(area.insetBy(dx: 1, dy: 1)) }
      let covering = box.map { $0.width >= area.width - 8 && $0.height >= area.height - 8 } ?? false
      if o.view.above {
        guard let mark, !covering else {
          o.window.orderOut(nil)
          o.view.show(nil)
          continue
        }
        // While gliding, use one window for the whole path so the ring can't lag behind it.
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
        // Only this display's windows, or a glow at the edge would spill over.
        let here = marks.filter { area.contains($0.rect.centre) && ($0.active ? !glow || covering : style.others && !glow) }
        let frame = screen.flipped(o.window.frame)
        o.view.show(.init(style: style, glow: glow, origin: frame.origin, size: frame.size, marks: here))
      }
      if o.window.alphaValue == 0 {
        CATransaction.flush()  // commit first, or the previous content flashes
        o.window.alphaValue = 1
      }
    }
  }

  /// Hides the focused border immediately, without redrawing.
  func dim() { overlays.filter { $0.view.above }.forEach { $0.window.alphaValue = 0 } }

  /// One point smaller than the display. Mission Control treats an overlay that covers the whole screen as
  /// the desktop itself and leaves the real windows out of its thumbnail.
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
    // .transient hides them in Mission Control.
    w.collectionBehavior = [.canJoinAllSpaces, .transient, .ignoresCycle]
    w.contentView = view
    if !rect.isEmpty { w.orderFrontRegardless() }
    return (w, view, screen)
  }
}

/// Uses layers so that the window server does the animating.
private final class BorderView: NSView {
  /// In Accessibility coordinates. Drawing the same value again is a no-op.
  struct Drawing: Equatable {
    var style: Config.Border
    var glow: Bool  // glow around the focused window instead of borders
    var origin: CGPoint
    var size: CGSize
    var covers: [CGRect] = []
    var marks: [Borders.Mark] = []
  }
  let above: Bool
  private var drawing: Drawing?
  private var layers: [Int: Ring] = [:]
  private let stage = CALayer()  // inside the flipped root layer, so its mask is flipped too
  private static let fade = 0.05

  // macOS doesn't report corner radii. This errs on the large side, so the overlay never covers a corner.
  private static let radius: CGFloat = 18

  init(above: Bool) {
    self.above = above
    super.init(frame: .zero)
    // Set before `wantsLayer` to make this a layer-hosting view.
    let root = CALayer()
    root.addSublayer(stage)
    layer = root
    wantsLayer = true
  }

  required init?(coder _: NSCoder) { nil }

  // Overrides the flag on the root layer.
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
      ring.zPosition = mark.active ? 1 : 0  // the focused border wins where two overlap
    }
  }

  /// Masks out `rects`, which may overlap.
  static func hole(_ rects: [CGRect], in bounds: CGRect) -> CAShapeLayer {
    let mask = CAShapeLayer()
    mask.path = rects.reduce(CGPath(rect: bounds, transform: nil)) { $0.subtracting(CGPath(rect: $1, transform: nil)) }
    return mask
  }
}

private final class Ring: CALayer {
  private let ring = CAShapeLayer()
  private let halo = CALayer()
  private let outside = CAShapeLayer()  // keeps the halo off the window itself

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
    // Animate colours but not positions, which are set every frame.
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
    // The lower ring extends under the window to fill in its rounded corners.
    path.addPath(above ? window : rounded(rect.insetBy(dx: 8, dy: 8), 6))
    ring.contentsScale = scale
    ring.path = path
    ring.fillColor = (active ? d.style.activeColor : d.style.inactiveColor).cgColor
  }
}

/// Preview of where a dragged window will snap.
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

  /// `rect` is in Accessibility coordinates. Nil hides the preview.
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
