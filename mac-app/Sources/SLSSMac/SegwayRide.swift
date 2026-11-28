import SwiftUI
import AppKit

/// The discharge picture (owner 2026-10-22: "create something new, a Segway
/// whose wheel spins and handlebar moves slightly"). A side-view Segway PT
/// rides along a road marked in km. Its position is the range the test has
/// taken out so far (Ah x 38 km / 5.2 Ah, the same rule as the sticker), so
/// where it stops at the end is how far this pack would go. Flags mark a new
/// pack (38 km) and this pack's last test.
///
/// Core Animation only (rule: no ticking SwiftUI views): the wheel, the lean
/// of the stem and the dust are layer animations; a new reading only moves
/// the rider's position, which glides over one second.
struct SegwayRide: View {
    /// km so far.
    let km: Double
    /// km of this pack's previous test, if any.
    var lastKm: Double? = nil
    /// false when the test has ended: the Segway stands still where it stopped.
    let moving: Bool
    @AppStorage(Motion.key) private var motion = "full"

    static let roadKm = 40.0
    static let newPackKm = 38.0

    var body: some View {
        RideHost(km: km, lastKm: lastKm, moving: moving && motion != "minimal")
            .accessibilityLabel(String(format: "About %.1f km so far", km))
    }
}

private struct RideHost: NSViewRepresentable {
    let km: Double
    let lastKm: Double?
    let moving: Bool

    func makeNSView(context: Context) -> Host { let v = Host(); v.wantsLayer = true; v.spec = self; return v }
    func updateNSView(_ v: Host, context: Context) { v.spec = self; v.update() }

    final class Host: NSView {
        var spec: RideHost?
        override var isFlipped: Bool { true }

        private var builtSize: CGSize = .zero
        private var builtKey = ""
        private let road = CALayer()          // dotted road, ticks, flags
        private let travelled = CALayer()     // clips the bright part of the road
        private let travelledLine = CALayer()
        private let rig = CALayer()           // the Segway: wheel, body, dust
        private let bodyLayer = CALayer()
        private let wheel = CALayer()
        private let label = CATextLayer()
        private var dust: [CALayer] = []
        private var animating = false

        // Geometry of the Segway picture (points). Axle = the pivot.
        private let rigSize = CGSize(width: 90, height: 136)
        private let axle = CGPoint(x: 36, y: 136 - 24 * 0.6)
        private let wheelR: CGFloat = 24 * 0.6
        private let margin: CGFloat = 40

        private var groundY: CGFloat { bounds.height - 26 }

        override func layout() { super.layout(); if bounds.size != builtSize { rebuild() } else { update() } }
        override func viewDidChangeEffectiveAppearance() { rebuild() }

        private func x(forKm k: Double) -> CGFloat {
            margin + CGFloat(min(max(k, 0), SegwayRide.roadKm) / SegwayRide.roadKm) * (bounds.width - 2 * margin)
        }

        private func rebuild() {
            guard let root = layer, let s = spec, bounds.width > 120, bounds.height > 60 else { return }
            builtSize = bounds.size
            builtKey = "\(s.lastKm ?? -1)"
            let scale = window?.backingScaleFactor ?? 2
            CATransaction.begin(); CATransaction.setDisableActions(true)
            root.sublayers?.forEach { $0.removeFromSuperlayer() }
            animating = false

            road.frame = bounds; road.contentsScale = scale
            road.contents = image(bounds.size, scale) { ctx, size in self.drawRoad(ctx, size, lastKm: s.lastKm) }
            root.addSublayer(road)

            travelled.anchorPoint = .zero
            travelled.frame = CGRect(x: 0, y: 0, width: x(forKm: s.km), height: bounds.height)
            travelled.masksToBounds = true
            travelledLine.frame = bounds; travelledLine.contentsScale = scale
            travelledLine.contents = image(bounds.size, scale) { ctx, size in self.drawTravelled(ctx, size) }
            travelled.sublayers?.forEach { $0.removeFromSuperlayer() }
            travelled.addSublayer(travelledLine)
            root.addSublayer(travelled)

            // The Segway. The rig's anchor is the axle, so `position` = axle.
            rig.bounds = CGRect(origin: .zero, size: rigSize)
            rig.anchorPoint = CGPoint(x: axle.x / rigSize.width, y: axle.y / rigSize.height)
            rig.position = CGPoint(x: x(forKm: s.km), y: groundY - wheelR)
            rig.sublayers?.forEach { $0.removeFromSuperlayer() }

            dust = (0..<4).map { _ in
                let d = CALayer()
                d.bounds = CGRect(x: 0, y: 0, width: 3, height: 3); d.cornerRadius = 1.5
                d.backgroundColor = cgc(P.dim); d.opacity = 0
                d.position = CGPoint(x: axle.x - 10, y: axle.y + wheelR - 2)
                rig.addSublayer(d)
                return d
            }

            bodyLayer.bounds = CGRect(origin: .zero, size: rigSize)
            bodyLayer.anchorPoint = CGPoint(x: axle.x / rigSize.width, y: axle.y / rigSize.height)
            bodyLayer.position = axle
            bodyLayer.contentsScale = scale
            bodyLayer.contents = image(rigSize, scale) { ctx, _ in self.drawBody(ctx) }
            rig.addSublayer(bodyLayer)

            let wd = (wheelR + 1) * 2
            wheel.bounds = CGRect(x: 0, y: 0, width: wd, height: wd)
            wheel.position = axle
            wheel.contentsScale = scale
            wheel.contents = image(CGSize(width: wd, height: wd), scale) { ctx, size in self.drawWheel(ctx, size) }
            rig.addSublayer(wheel)

            label.contentsScale = scale
            label.font = NSFont.monospacedSystemFont(ofSize: 11, weight: .bold)
            label.fontSize = 11
            label.alignmentMode = .left
            label.foregroundColor = cgc(P.orange)
            label.backgroundColor = cgc(P.display); label.cornerRadius = 3
            label.bounds = CGRect(x: 0, y: 0, width: 90, height: 14)
            // Beside the rider's head, inside the picture: never over the
            // numbers above the road (owner screenshot 22 Oct).
            label.position = CGPoint(x: axle.x + 26 + 45, y: 30)
            label.string = String(format: "%.1f km", s.km)
            rig.addSublayer(label)

            root.addSublayer(rig)
            CATransaction.commit()
            setAnimating(s.moving)
        }

        func update() {
            guard let s = spec, bounds.size == builtSize, builtSize != .zero else { rebuild(); return }
            if builtKey != "\(s.lastKm ?? -1)" { rebuild(); return }
            // Glide to the new place, at a capped frame rate and only when it
            // moved a visible amount: an implicit 60-120 fps move after every
            // reading kept the screen busy (WindowServer +25 %, 22 Oct).
            let nx = x(forKm: s.km)
            if abs(nx - rig.position.x) >= 0.5 {
                func glide(_ l: CALayer, _ key: String, from: CGFloat, to: CGFloat) {
                    let a = CABasicAnimation(keyPath: key)
                    a.fromValue = from; a.toValue = to; a.duration = 0.8
                    a.preferredFrameRateRange = CAFrameRateRange(minimum: 8, maximum: 20, preferred: 15)
                    l.add(a, forKey: key)
                }
                glide(rig, "position.x", from: rig.position.x, to: nx)
                glide(travelled, "bounds.size.width", from: travelled.bounds.width, to: nx)
            }
            CATransaction.begin(); CATransaction.setDisableActions(true)
            rig.position = CGPoint(x: nx, y: groundY - wheelR)
            travelled.bounds.size.width = nx
            label.string = String(format: "%.1f km", s.km)
            CATransaction.commit()
            setAnimating(s.moving)
        }

        private func setAnimating(_ on: Bool) {
            guard on != animating else { return }
            animating = on
            if !on {
                [wheel, bodyLayer].forEach { $0.removeAllAnimations() }
                dust.forEach { $0.removeAllAnimations(); $0.opacity = 0 }
                return
            }
            // Wheel: one turn every 1.1 s, clockwise (riding right).
            let spin = CABasicAnimation(keyPath: "transform.rotation.z")
            spin.fromValue = 0; spin.toValue = 2 * Double.pi
            spin.duration = 1.1
            wheel.add(calm(spin, fps: 24), forKey: "spin")
            // Stem and handlebar rock gently around the axle, as a rider
            // balances: a little forward, a little back.
            let lean = CAKeyframeAnimation(keyPath: "transform.rotation.z")
            lean.values = [0.035, 0.065, 0.02, 0.05, 0.035]
            lean.keyTimes = [0, 0.3, 0.55, 0.8, 1]
            lean.calculationMode = .cubic
            lean.duration = 3.6
            bodyLayer.add(calm(lean, fps: 20), forKey: "lean")
            // Dust: dots left behind at the tyre, drifting back and fading.
            let now = CACurrentMediaTime()
            for (i, d) in dust.enumerated() {
                let move = CABasicAnimation(keyPath: "position.x")
                move.fromValue = axle.x - 14; move.toValue = axle.x - 48
                let fade = CAKeyframeAnimation(keyPath: "opacity")
                fade.values = [0, 0.8, 0]; fade.keyTimes = [0, 0.2, 1]
                let g = CAAnimationGroup(); g.animations = [move, fade]
                g.duration = 1.2
                g.beginTime = now + Double(i) * 0.3
                g.fillMode = .backwards
                d.add(calm(g, fps: 20), forKey: "dust")
            }
        }

        // MARK: Drawing (flipped contexts, points)

        private func image(_ size: CGSize, _ scale: CGFloat, _ draw: @escaping (CGContext, CGSize) -> Void) -> CGImage? {
            PaintedLayers.Host.image(size: size, scale: scale, draw: draw, appearance: effectiveAppearance)
        }

        private func text(_ ctx: CGContext, _ s: String, at p: CGPoint, color: Color, size: CGFloat = 9, weight: NSFont.Weight = .bold, center: Bool = true) {
            let attrs: [NSAttributedString.Key: Any] = [.font: NSFont.monospacedSystemFont(ofSize: size, weight: weight),
                                                        .foregroundColor: NSColor(color), .kern: 1.0]
            let str = NSAttributedString(string: s, attributes: attrs)
            let w = str.size().width
            NSGraphicsContext.saveGraphicsState()
            NSGraphicsContext.current = NSGraphicsContext(cgContext: ctx, flipped: true)
            str.draw(at: CGPoint(x: center ? p.x - w / 2 : p.x, y: p.y))
            NSGraphicsContext.restoreGraphicsState()
        }

        private func drawRoad(_ ctx: CGContext, _ size: CGSize, lastKm: Double?) {
            let y = size.height - 26
            // dotted road
            ctx.setFillColor(cgc(P.mute, 0.45))
            var px: CGFloat = margin - 20
            while px < size.width - margin + 20 {
                ctx.fillEllipse(in: CGRect(x: px - 1.3, y: y - 1.3, width: 2.6, height: 2.6)); px += 7
            }
            // Flags stand on the road with their names under it, in place of
            // the km number they would collide with; the rider's km label
            // stays alone above.
            var flags: [(km: Double, label: String, color: Color)] = [(SegwayRide.newPackKm, tr("NEW PACK"), P.dim)]
            if let l = lastKm, l > 0.5 { flags.append((l, tr("LAST TEST"), P.orange.opacity(0.8))) }
            for k in stride(from: 0.0, through: SegwayRide.roadKm, by: 10) {
                let tx = x(forKm: k)
                ctx.setFillColor(cgc(P.dim)); ctx.fill(CGRect(x: tx - 0.75, y: y + 4, width: 1.5, height: 5))
                if !flags.contains(where: { abs($0.km - k) < 4 }) {
                    text(ctx, "\(Int(k))", at: CGPoint(x: tx, y: y + 10), color: P.dim, size: 9, weight: .semibold)
                }
            }
            text(ctx, "km", at: CGPoint(x: x(forKm: SegwayRide.roadKm) + 16, y: y + 10), color: P.dim, size: 9, weight: .semibold)
            for (i, f) in flags.enumerated() {
                let crowded = i > 0 && abs(f.km - flags[0].km) < 7
                flag(ctx, km: f.km, label: f.label, color: f.color, groundY: y, row: crowded ? 1 : 0)
            }
        }

        private func flag(_ ctx: CGContext, km: Double, label: String, color: Color, groundY: CGFloat, row: Int) {
            let fx = x(forKm: km), top = groundY - 70
            ctx.setStrokeColor(cgc(color)); ctx.setLineWidth(1.2); ctx.setLineDash(phase: 0, lengths: [2, 3])
            ctx.move(to: CGPoint(x: fx, y: groundY + 8)); ctx.addLine(to: CGPoint(x: fx, y: top)); ctx.strokePath()
            ctx.setLineDash(phase: 0, lengths: [])
            ctx.setFillColor(cgc(color))
            ctx.move(to: CGPoint(x: fx, y: top)); ctx.addLine(to: CGPoint(x: fx + 10, y: top + 4.5)); ctx.addLine(to: CGPoint(x: fx, y: top + 9)); ctx.closePath(); ctx.fillPath()
            // A flag close to another one names itself above its pennant.
            let ty = row == 0 ? groundY + 10 : top - 14
            text(ctx, String(format: "%@ %.0f", label, km), at: CGPoint(x: fx, y: ty), color: color, size: 8.5)
        }

        private func drawTravelled(_ ctx: CGContext, _ size: CGSize) {
            let y = size.height - 26
            ctx.setFillColor(cgc(P.orange))
            var px: CGFloat = margin
            while px < size.width { ctx.fillEllipse(in: CGRect(x: px - 1.6, y: y - 1.6, width: 3.2, height: 3.2)); px += 7 }
        }

        /// Side view of a Segway i2 facing right, drawn in centimetres from
        /// real photos (owner 2026-10-22: "handlebar at the chest, use real
        /// photos"): 48 cm wheel, handlebar at about 127 cm, a 175 cm rider
        /// standing upright over the axle with the stem in front of him.
        /// The rider and the stem are one layer that leans around the axle.
        private static let cm: CGFloat = 0.6

        /// y-up centimetres, origin on the ground under the axle.
        private func toCm(_ ctx: CGContext) {
            ctx.translateBy(x: axle.x, y: axle.y + 24 * Self.cm)
            ctx.scaleBy(x: Self.cm, y: -Self.cm)
        }

        private func capsule(_ ctx: CGContext, _ a: CGPoint, _ b: CGPoint, width: CGFloat, _ color: CGColor) {
            ctx.setStrokeColor(color); ctx.setLineWidth(width); ctx.setLineCap(.round)
            ctx.move(to: a); ctx.addLine(to: b); ctx.strokePath()
        }

        /// A closed curve through the points (Catmull-Rom as Bezier).
        private func smooth(_ p: [CGPoint]) -> CGPath {
            let path = CGMutablePath(), n = p.count
            path.move(to: p[0])
            for i in 0..<n {
                let p0 = p[(i - 1 + n) % n], p1 = p[i], p2 = p[(i + 1) % n], p3 = p[(i + 2) % n]
                path.addCurve(to: p2,
                              control1: CGPoint(x: p1.x + (p2.x - p0.x) / 6, y: p1.y + (p2.y - p0.y) / 6),
                              control2: CGPoint(x: p2.x - (p3.x - p1.x) / 6, y: p2.y - (p3.y - p1.y) / 6))
            }
            path.closeSubpath()
            return path
        }

        private func drawBody(_ ctx: CGContext) {
            ctx.saveGState(); toCm(ctx)
            let ink = cgc(P.dot), orange = cgc(P.orange)
            // shirt lighter than trousers, near limbs lighter than far ones
            let rider = cgc(Color(white: 0.6)), arm = cgc(Color(white: 0.74))
            let legNear = cgc(Color(white: 0.42)), legFar = cgc(Color(white: 0.25))
            // Rider: one smooth silhouette (owner 2026-10-22: "less sticks
            // and cartoon"), shirt above the waist and trousers below, the
            // far leg a darker shape behind. Points are a side-view outline
            // in cm, smoothed into curves.
            let farLeg: [CGPoint] = [(-4, 27), (-5, 50), (-1, 72), (-3, 100), (5, 112), (12, 104), (12, 80),
                                     (10, 60), (9, 40), (16, 30), (16, 26)].map { CGPoint(x: $0.0, y: $0.1) }
            ctx.addPath(smooth(farLeg)); ctx.setFillColor(legFar); ctx.fillPath()
            let outline: [CGPoint] = [
                (-13, 26), (-12, 38), (-14, 52), (-10, 70), (-12, 90), (-15, 108),   // heel, calf, back of knee, thigh, seat
                (-12, 126), (-15, 146), (-12, 162), (-6, 169),                      // lower back, shoulder blade, nape
                (-10, 181), (-4, 194), (6, 194), (11, 186), (12.5, 181),            // back of head, crown, forehead, nose
                (9, 176), (6, 172), (8, 166),                                        // chin, throat
                (12, 156), (12, 142), (9, 128), (8, 114),                            // chest, belly, hip
                (7, 92), (6, 72), (4, 52), (4, 34), (11, 30), (11, 26)               // thigh, knee, shin, shoe
            ].map { CGPoint(x: $0.0, y: $0.1) }
            let body = smooth(outline)
            ctx.addPath(body); ctx.setFillColor(rider); ctx.fillPath()
            ctx.saveGState()                                                         // trousers below the waist
            ctx.addPath(body); ctx.clip()
            ctx.setFillColor(legNear); ctx.fill(CGRect(x: -30, y: 0, width: 60, height: 116))
            ctx.setFillColor(legFar); ctx.fill(CGRect(x: -30, y: 0, width: 60, height: 33))   // shoes
            ctx.restoreGState()
            // helmet: a dome over the head with a short brim to the front
            ctx.saveGState()
            ctx.addPath(body); ctx.clip()
            ctx.setFillColor(orange); ctx.fill(CGRect(x: -20, y: 185, width: 40, height: 20))
            ctx.restoreGState()
            ctx.setFillColor(orange)
            ctx.addPath(CGPath(roundedRect: CGRect(x: 2, y: 184, width: 14, height: 3.2), cornerWidth: 1.6, cornerHeight: 1.6, transform: nil))
            ctx.fillPath()
            // stem: from the front of the base up to the control head,
            // leaning a little forward, in front of the rider
            let head = CGPoint(x: 22, y: 127)
            capsule(ctx, CGPoint(x: 8, y: 22), head, width: 7, ink)
            // near arm in front of the body: sleeve, forearm, hand on the grip
            // at belly / lower chest height, elbow bent
            let armPath: [CGPoint] = [(-4, 162), (3, 166), (9, 156), (15, 136), (21, 132), (24, 128),
                                      (21, 125), (13, 128), (5, 146), (-3, 150)].map { CGPoint(x: $0.0, y: $0.1) }
            ctx.addPath(smooth(armPath)); ctx.setFillColor(arm); ctx.fillPath()
            // LeanSteer bar end and control head (info key dock)
            ctx.addPath(CGPath(roundedRect: CGRect(x: head.x - 6, y: head.y - 4, width: 15, height: 11), cornerWidth: 4, cornerHeight: 4, transform: nil))
            ctx.setFillColor(ink); ctx.fillPath()
            ctx.setFillColor(orange); ctx.fillEllipse(in: CGRect(x: head.x - 2, y: head.y + 7, width: 7, height: 4))
            // fender over the top of the wheel
            ctx.setStrokeColor(orange); ctx.setLineWidth(4); ctx.setLineCap(.round)
            ctx.addArc(center: CGPoint(x: 0, y: 24), radius: 28, startAngle: .pi * 0.18, endAngle: .pi * 0.82, clockwise: false)
            ctx.strokePath()
            ctx.restoreGState()
        }

        /// The i2 wheel: fat black tyre, dark disc with white tick marks
        /// around the hub (the marks make the turning easy to see).
        private func drawWheel(_ ctx: CGContext, _ size: CGSize) {
            let c = CGPoint(x: size.width / 2, y: size.height / 2), k = Self.cm
            ctx.saveGState()
            ctx.translateBy(x: c.x, y: c.y); ctx.scaleBy(x: k, y: k)
            ctx.setFillColor(cgc(Color(red: 0.13, green: 0.135, blue: 0.145)))
            ctx.fillEllipse(in: CGRect(x: -24, y: -24, width: 48, height: 48))
            ctx.setStrokeColor(cgc(P.dot)); ctx.setLineWidth(2.6)
            ctx.strokeEllipse(in: CGRect(x: -22.7, y: -22.7, width: 45.4, height: 45.4))
            ctx.setFillColor(cgc(Color(red: 0.07, green: 0.075, blue: 0.08)))
            ctx.fillEllipse(in: CGRect(x: -17, y: -17, width: 34, height: 34))
            ctx.setLineCap(.round)
            for i in 0..<12 {
                let a = CGFloat(i) * 2 * .pi / 12
                ctx.setStrokeColor(cgc(i == 0 ? P.orange : P.dot, i == 0 ? 1 : 0.85)); ctx.setLineWidth(2.4)
                ctx.move(to: CGPoint(x: cos(a) * 9.5, y: sin(a) * 9.5)); ctx.addLine(to: CGPoint(x: cos(a) * 14.5, y: sin(a) * 14.5))
                ctx.strokePath()
            }
            ctx.setFillColor(cgc(P.dim)); ctx.fillEllipse(in: CGRect(x: -4.5, y: -4.5, width: 9, height: 9))
            ctx.restoreGState()
        }
    }
}
