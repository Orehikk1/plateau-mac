import SwiftUI

extension View {
    /// Page background: the plain body colour (follows the Mac's light/dark).
    func pageBackground() -> some View { background(DS.C.bg) }

    /// A frosted-glass surface. Liquid Glass on macOS 26, a material before it (IDEAS L2).
    @ViewBuilder
    func glassSurface<S: Shape>(_ shape: S, tint: Color? = nil, interactive: Bool = false) -> some View {
        if #available(macOS 26.0, *), !UserDefaults.standard.bool(forKey: "noGlass") {
            self.glassEffect(interactive ? Glass.regular.tint(tint).interactive() : Glass.regular.tint(tint), in: shape)
        } else {
            self.background(.ultraThinMaterial, in: shape)
                .overlay(shape.stroke(Color.white.opacity(0.35), lineWidth: 1))
        }
    }
}
