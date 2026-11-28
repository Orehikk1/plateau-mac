import SwiftUI
import AppKit

/// The Segway InfoKey's battery gauge (IDEAS M11). The body is a designed
/// vector drawing (design/key2/key-body.svg, rendered to KeyBody.png); only
/// the 8 bars and the % are drawn live on its LCD. The bars are the pack's own
/// BMS estimate (R2[14] against the original's 8 thresholds).
struct KeyGauge: View {
    let bars: Int?
    let percent: Int?

    private static let body: NSImage? = AppResources.url("KeyBody", "png").flatMap { NSImage(contentsOf: $0) }

    var body: some View {
        GeometryReader { g in
            let k = min(g.size.width, g.size.height) / 600     // drawing units: 600 x 600
            ZStack(alignment: .topLeading) {
                if let img = Self.body { Image(nsImage: img).resizable().interpolation(.high) }
                Canvas { ctx, _ in
                    // As on the real InfoKey: one straight column of equal bars on
                    // the left, a thin divider, the number at the top. Unlit
                    // segments stay faintly visible, like an LCD.
                    let ink = Color(red: 0.10, green: 0.12, blue: 0.08)
                    let barW = 78.0, barH = 15.0, gap = 9.0
                    let x0 = 200.0, yBottom = 420.0
                    for i in 0..<8 {
                        let y = yBottom - Double(i) * (barH + gap) - barH
                        let r = CGRect(x: x0 * k, y: y * k, width: barW * k, height: barH * k)
                        ctx.fill(Path(r), with: .color(ink.opacity((bars ?? 0) > i ? 0.9 : 0.09)))
                    }
                    var div = Path()
                    div.move(to: CGPoint(x: 296 * k, y: 228 * k)); div.addLine(to: CGPoint(x: 296 * k, y: 424 * k))
                    ctx.stroke(div, with: .color(ink.opacity(0.75)), lineWidth: 3 * k)
                    ctx.draw(Text(percent.map { "\($0)" } ?? "--").font(.system(size: 72 * k, weight: .semibold, design: .monospaced)).kerning(-2 * k).foregroundColor(ink),
                             at: CGPoint(x: 372 * k, y: 300 * k))
                    ctx.draw(Text("%").font(.system(size: 30 * k, weight: .bold, design: .monospaced)).foregroundColor(ink.opacity(0.75)),
                             at: CGPoint(x: 372 * k, y: 358 * k))
                }
            }
            .frame(width: 600 * k, height: 600 * k)
        }
        .aspectRatio(1, contentMode: .fit)
        .accessibilityLabel("Key \(bars ?? 0) of 8 bars, \(percent ?? 0) percent")
    }
}
