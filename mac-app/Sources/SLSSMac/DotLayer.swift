import SwiftUI
import AppKit

/// Dot animations run by Core Animation (21 Oct audit, part 2).
///
/// Every SwiftUI animation frame re-lays out the whole window (measured: one
/// ticking view = ~40 % CPU; outside reports agree the cost is layout, and
/// `drawingGroup()` does not help). Here SwiftUI only describes the dots once;
/// each dot is a CALayer whose animation the system runs by itself, so the app
/// does no work per frame. The dots are rebuilt only when `token` (the data)
/// or the size changes.
struct DotLayer: NSViewRepresentable {
    /// One dot. `anim` nil = still.
    struct Dot {
        var x: CGFloat, y: CGFloat, r: CGFloat
        var color: Color
        var anim: Anim? = nil
    }
    /// A repeating animation. Opacity and scale follow `keys` (0...1 of the
    /// cycle), `phase` (0...1) shifts the dot within the cycle, so a row of
    /// dots with growing phase makes a travelling wave.
    struct Anim {
        var duration: Double
        var phase: Double
        var opacity: [Double]
        var scale: [Double]? = nil
        var colors: [Color]? = nil
        var keys: [Double]
        /// Moves the dot along x by this much over the cycle (flowing dots).
        var travelX: CGFloat = 0
    }

    /// Changes whenever the dots must be rebuilt (data, colours, state).
    let token: String
    let build: (CGSize) -> [Dot]

    func makeNSView(context: Context) -> DotHostView {
        let v = DotHostView()
        v.wantsLayer = true
        v.build = build; v.token = token
        return v
    }

    func updateNSView(_ v: DotHostView, context: Context) {
        v.build = build
        if v.token != token { v.token = token; v.rebuild() }
    }

    final class DotHostView: NSView {
        var build: ((CGSize) -> [Dot])?
        var token = ""
        private var builtSize: CGSize = .zero
        override var isFlipped: Bool { true }

        override func layout() {
            super.layout()
            if bounds.size != builtSize { rebuild() }
        }
        override func viewDidChangeEffectiveAppearance() { rebuild() }

        func rebuild() {
            guard let root = layer, let build, bounds.width > 1, bounds.height > 1 else { return }
            builtSize = bounds.size
            CATransaction.begin(); CATransaction.setDisableActions(true)
            root.sublayers?.forEach { $0.removeFromSuperlayer() }
            let now = CACurrentMediaTime()
            var cg: (Color) -> CGColor = { NSColor($0).cgColor }
            effectiveAppearance.performAsCurrentDrawingAppearance {
                cg = { c in NSColor(c).usingColorSpace(.sRGB)?.cgColor ?? NSColor(c).cgColor }
            }
            for d in build(bounds.size) {
                let l = CALayer()
                l.bounds = CGRect(x: 0, y: 0, width: d.r * 2, height: d.r * 2)
                l.position = CGPoint(x: d.x, y: d.y)
                l.cornerRadius = d.r
                l.backgroundColor = cg(d.color)
                if let a = d.anim {
                    var parts: [CAAnimation] = []
                    let op = CAKeyframeAnimation(keyPath: "opacity")
                    op.values = a.opacity; op.keyTimes = a.keys.map { NSNumber(value: $0) }
                    parts.append(op)
                    if let s = a.scale {
                        let sc = CAKeyframeAnimation(keyPath: "transform.scale")
                        sc.values = s; sc.keyTimes = a.keys.map { NSNumber(value: $0) }
                        parts.append(sc)
                    }
                    if let cs = a.colors {
                        let co = CAKeyframeAnimation(keyPath: "backgroundColor")
                        co.values = cs.map { cg($0) }; co.keyTimes = a.keys.map { NSNumber(value: $0) }
                        parts.append(co)
                    }
                    if a.travelX != 0 {
                        let mv = CABasicAnimation(keyPath: "position.x")
                        mv.fromValue = d.x; mv.toValue = d.x + a.travelX
                        parts.append(mv)
                    }
                    let g = CAAnimationGroup()
                    g.animations = parts
                    g.duration = a.duration
                    g.repeatCount = .infinity
                    g.beginTime = now - a.phase * a.duration
                    g.isRemovedOnCompletion = false
                    // Slow waves need no 120 Hz: ~15 fps keeps WindowServer calm.
                    g.preferredFrameRateRange = CAFrameRateRange(minimum: 8, maximum: 20, preferred: 15)
                    l.add(g, forKey: "dot")
                    l.opacity = Float(a.opacity.first ?? 1)
                }
                root.addSublayer(l)
            }
            CATransaction.commit()
        }
    }
}

/// A sharp peak inside a cycle: keyframes for "rest, rest, peak, rest".
/// `width` is the share of the cycle the peak takes.
func peakKeys(rest: Double, peak: Double, width: Double = 0.18) -> (values: [Double], keys: [Double]) {
    ([rest, rest, peak, rest, rest], [0, 0.5 - width / 2, 0.5, 0.5 + width / 2, 1])
}


/// A soft band of light that sweeps left to right forever (charge bar),
/// run by Core Animation.
struct SweepLayer: NSViewRepresentable {
    var period: Double = 2.86
    var width: CGFloat = 60

    func makeNSView(context: Context) -> SweepHost {
        let v = SweepHost(); v.wantsLayer = true; v.period = period; v.bandWidth = width; return v
    }
    func updateNSView(_ v: SweepHost, context: Context) {}

    final class SweepHost: NSView {
        var period = 2.86, bandWidth: CGFloat = 60
        private var built: CGSize = .zero
        override var isFlipped: Bool { true }
        override func layout() {
            super.layout()
            guard let root = layer, bounds.size != built, bounds.width > 1 else { return }
            built = bounds.size
            root.sublayers?.forEach { $0.removeFromSuperlayer() }
            root.masksToBounds = true
            let g = CAGradientLayer()
            g.colors = [NSColor.clear.cgColor, NSColor.white.withAlphaComponent(0.55).cgColor, NSColor.clear.cgColor]
            g.startPoint = CGPoint(x: 0, y: 0.5); g.endPoint = CGPoint(x: 1, y: 0.5)
            g.frame = CGRect(x: -bandWidth, y: 0, width: bandWidth, height: bounds.height)
            let a = CABasicAnimation(keyPath: "position.x")
            a.fromValue = -bandWidth / 2; a.toValue = bounds.width + bandWidth / 2
            a.duration = period; a.repeatCount = .infinity
            a.preferredFrameRateRange = CAFrameRateRange(minimum: 10, maximum: 30, preferred: 24)
            g.add(a, forKey: "sweep")
            root.addSublayer(g)
        }
    }
}

/// Pre-rendered layers (owner's idea, 21 Oct): dots are drawn ONCE into a
/// picture, and only a few whole layers animate (opacity, or a moving mask).
/// Thousands of animated dot layers cost WindowServer ~45 %; a handful of
/// picture layers cost almost nothing.
struct PaintedLayers: NSViewRepresentable {
    struct Painted {
        /// Draws into a flipped context of the view's size (points).
        var draw: (CGContext, CGSize) -> Void
        /// Optional animation for the whole picture layer.
        var animate: ((CALayer, CGSize) -> Void)? = nil
        /// Optional mask (e.g. a moving band of light).
        var mask: ((CGSize) -> CALayer)? = nil
        /// When set, `draw` paints ONE tile of this size that repeats over the
        /// layer as a pattern: a few KB instead of a full-screen picture.
        var tile: CGSize? = nil
        /// Layer width when it should cover only part of the view (from the left).
        var width: CGFloat? = nil
    }
    let token: String
    let build: (CGSize) -> [Painted]

    func makeNSView(context: Context) -> Host { let v = Host(); v.wantsLayer = true; v.build = build; v.token = token; return v }
    func updateNSView(_ v: Host, context: Context) { v.build = build; if v.token != token { v.token = token; v.rebuild() } }

    final class Host: NSView {
        var build: ((CGSize) -> [Painted])?
        var token = ""
        private var builtSize: CGSize = .zero
        override var isFlipped: Bool { true }
        override func layout() { super.layout(); if bounds.size != builtSize { rebuild() } }
        override func viewDidChangeEffectiveAppearance() { rebuild() }

        func rebuild() {
            guard let root = layer, let build, bounds.width > 1, bounds.height > 1 else { return }
            builtSize = bounds.size
            let scale = window?.backingScaleFactor ?? 2
            CATransaction.begin(); CATransaction.setDisableActions(true)
            root.sublayers?.forEach { $0.removeFromSuperlayer() }
            var items: [Painted] = []
            effectiveAppearance.performAsCurrentDrawingAppearance { items = build(self.bounds.size) }
            for p in items {
                let l = CALayer()
                l.frame = CGRect(x: 0, y: 0, width: min(bounds.width, p.width ?? bounds.width), height: bounds.height)
                l.contentsScale = scale
                if let t = p.tile, let img = Self.image(size: t, scale: scale, draw: p.draw, appearance: effectiveAppearance) {
                    let ns = NSImage(cgImage: img, size: t)
                    l.backgroundColor = NSColor(patternImage: ns).cgColor
                } else {
                    l.contents = Self.image(size: bounds.size, scale: scale, draw: p.draw, appearance: effectiveAppearance)
                }
                if let m = p.mask { l.mask = m(bounds.size) }
                p.animate?(l, bounds.size)
                root.addSublayer(l)
            }
            CATransaction.commit()
        }

        static func image(size: CGSize, scale: CGFloat, draw: (CGContext, CGSize) -> Void, appearance: NSAppearance) -> CGImage? {
            let w = Int(size.width * scale), h = Int(size.height * scale)
            guard let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0,
                                      space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
            ctx.translateBy(x: 0, y: CGFloat(h)); ctx.scaleBy(x: scale, y: -scale)   // flipped, points
            appearance.performAsCurrentDrawingAppearance { draw(ctx, size) }
            return ctx.makeImage()
        }
    }
}

/// CGColor of a SwiftUI colour in the current drawing appearance.
func cgc(_ c: Color, _ alpha: CGFloat = 1) -> CGColor {
    (NSColor(c).usingColorSpace(.sRGB) ?? NSColor(c)).withAlphaComponent(NSColor(c).alphaComponent * alpha).cgColor
}

/// Repeats forever at a calm frame rate.
func calm(_ a: CAAnimation, fps: Float = 15) -> CAAnimation {
    a.repeatCount = .infinity
    a.preferredFrameRateRange = CAFrameRateRange(minimum: 8, maximum: fps + 5, preferred: fps)
    return a
}

/// A whole shape that breathes (opacity up and down), run by Core Animation.
/// Used for the 2-minute check: the card border and the busy key lamp.
struct BreathLayer: NSViewRepresentable {
    enum Shape { case border(radius: CGFloat, width: CGFloat), dot(diameter: CGFloat) }
    let shape: Shape
    let color: Color
    var period: Double = 2.6

    func makeNSView(context: Context) -> Host { let v = Host(); v.wantsLayer = true; v.spec = self; return v }
    func updateNSView(_ v: Host, context: Context) { v.spec = self; v.needsLayout = true }

    final class Host: NSView {
        var spec: BreathLayer?
        private var built: CGSize = .zero
        override var isFlipped: Bool { true }
        override func layout() {
            super.layout()
            guard let root = layer, let spec, bounds.size != built, bounds.width > 1 else { return }
            built = bounds.size
            root.sublayers?.forEach { $0.removeFromSuperlayer() }
            let l = CAShapeLayer()
            var c = NSColor(spec.color).cgColor
            effectiveAppearance.performAsCurrentDrawingAppearance { c = cgc(spec.color) }
            switch spec.shape {
            case .border(let r, let w):
                l.path = CGPath(roundedRect: bounds.insetBy(dx: w / 2, dy: w / 2), cornerWidth: r, cornerHeight: r, transform: nil)
                l.fillColor = nil; l.strokeColor = c; l.lineWidth = w
            case .dot(let d):
                l.path = CGPath(ellipseIn: CGRect(x: bounds.midX - d / 2, y: bounds.midY - d / 2, width: d, height: d), transform: nil)
                l.fillColor = c
            }
            l.shadowColor = c; l.shadowRadius = 8; l.shadowOpacity = 0.6; l.shadowOffset = .zero
            let a = CABasicAnimation(keyPath: "opacity")
            a.fromValue = 0.45; a.toValue = 1; a.duration = spec.period / 2; a.autoreverses = true
            l.add(calm(a, fps: 15), forKey: "breath")
            root.addSublayer(l)
        }
    }
}

/// "full" = all animations, "minimal" = only what shows live data (the link
/// dot, the Workshop Send/Receive lamps, the live curve). Owner, 21 Oct.
enum Motion {
    static let key = "motion"
}
