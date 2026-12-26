import AppKit
import SwiftUI
import TileCore

struct StyleThumb: View {
  let style: String
  let colour: Color
  let others: Bool

  var body: some View {
    HStack(spacing: 5) {
      pane.overlay(RoundedRectangle(cornerRadius: 4).stroke(colour, lineWidth: style == "highlight" ? 2 : 0))
        .shadow(color: style == "shadow" ? colour : .clear, radius: 5)
      pane.overlay(RoundedRectangle(cornerRadius: 4).stroke(Color.gray, lineWidth: style == "highlight" && others ? 1 : 0))
    }
    .padding(10)
    .frame(width: 130, height: 78)
    .background(RoundedRectangle(cornerRadius: 8).fill(Color.black.opacity(0.35)))
  }

  private var pane: some View { RoundedRectangle(cornerRadius: 4).fill(Color.gray.opacity(0.45)) }
}

/// A diagram of the gaps, with the size on each.
struct Blueprint: View {
  let gaps: Gaps
  let border: CGFloat
  let others: Bool
  let style: String
  let colour: Color

  var body: some View {
    Canvas { ctx, size in
      let blue = Color(red: 0.2, green: 0.55, blue: 1)
      func px(_ gap: CGFloat) -> CGFloat { 12 + min(gap, 60) * 0.7 }  // exaggerated for visibility
      let h = size.height - 8, w = min(size.width - 8, h * 1.75)
      let screen = CGRect(x: (size.width - w) / 2, y: 4, width: w, height: h)
      let outline = Path(roundedRect: screen, cornerRadius: 9)
      ctx.fill(outline, with: .color(.black.opacity(0.35)))
      ctx.stroke(outline, with: .color(.secondary.opacity(0.6)), lineWidth: 1)
      ctx.clip(to: outline)
      let bar: CGFloat = 9  // menu bar
      ctx.fill(Path(CGRect(x: screen.minX, y: screen.minY, width: w, height: bar)), with: .color(.white.opacity(0.12)))

      let work = CGRect(x: screen.minX, y: screen.minY + bar, width: w, height: h - bar)
      let t = px(gaps.top), l = px(gaps.left), b = px(gaps.bottom), r = px(gaps.right), i = px(gaps.inner)
      let area = CGRect(x: work.minX + l, y: work.minY + t, width: work.width - l - r, height: work.height - t - b)
      let left = CGRect(x: area.minX, y: area.minY, width: (area.width - i) / 2, height: area.height)
      let right = left.offsetBy(dx: left.width + i, dy: 0)

      for (rect, focused) in [(left, true), (right, false)] {
        let path = Path(roundedRect: rect, cornerRadius: 6)
        if focused, style == "shadow" {
          ctx.drawLayer { glow in
            glow.addFilter(.shadow(color: colour, radius: 6))
            glow.fill(path, with: .color(Color(white: 0.3)))
          }
        }
        ctx.fill(path, with: .color(Color(white: 0.3)))
        if style == "highlight", focused || others {
          ctx.stroke(path, with: .color(focused ? colour : .gray), lineWidth: max(1.5, border * 0.5))
        }
        for (n, dot) in [Color.red, .yellow, .green].enumerated() {
          let c = CGRect(x: rect.minX + 7 + CGFloat(n) * 7, y: rect.minY + 7, width: 4, height: 4)
          ctx.fill(Path(ellipseIn: c), with: .color(dot.opacity(0.7)))
        }
      }

      let bands = [
        (CGRect(x: work.minX, y: work.minY, width: work.width, height: t), gaps.top),
        (CGRect(x: work.minX, y: area.maxY, width: work.width, height: b), gaps.bottom),
        (CGRect(x: work.minX, y: area.minY, width: l, height: area.height), gaps.left),
        (CGRect(x: area.maxX, y: area.minY, width: r, height: area.height), gaps.right),
        (CGRect(x: left.maxX, y: area.minY, width: i, height: area.height), gaps.inner),
      ]
      for (band, _) in bands {
        ctx.fill(Path(band), with: .color(blue.opacity(0.22)))
        ctx.stroke(Path(band.insetBy(dx: 0.5, dy: 0.5)), with: .color(blue), style: StrokeStyle(lineWidth: 0.8, dash: [3, 2]))
      }
      for (band, value) in bands {
        let text = ctx.resolve(
          Text("\(Int(value))").font(.system(size: 10, weight: .semibold).monospacedDigit()).foregroundColor(.white))
        let s = text.measure(in: size)
        let pill = CGRect(
          x: band.midX - s.width / 2 - 5, y: band.midY - s.height / 2 - 2, width: s.width + 10, height: s.height + 4)
        ctx.fill(Path(roundedRect: pill, cornerRadius: pill.height / 2), with: .color(blue))
        ctx.draw(text, at: CGPoint(x: band.midX, y: band.midY))
      }
    }
  }
}
