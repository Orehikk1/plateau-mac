import SwiftUI

/// The original application's own colour ramps.
///
/// These are not an interpretation. `Zellen.bmp` and `Temp.bmp` ship inside
/// every SL-SS-GUI download and are the exact bitmaps the vendor's waterfall
/// and temperature diagrams read their colours from. Both were sampled pixel
/// by pixel; see `reference/extracted/vendor_color_ramps.json` for the full
/// resolution data and `ORIGINAL-UI.md` section 4 for the method.
///
/// Reproducing them exactly matters more than taste here. An operator who has
/// read hundreds of these diagrams recognises a failing cell by its shade, and
/// a ramp that is merely similar breaks that recognition.
enum VendorRamp {

    /// Cell charge, 130 % at the top down to 0 % at the bottom.
    ///
    /// Sampled pixel by pixel from the vendor's own `Zellen.bmp`, which ships
    /// with every SL-SS-GUI build and is the lookup ramp the original uses.
    /// Ordered from the top of the legend downward.
    static let cellRamp: [(value: Double, rgb: UInt32)] = [
        (130, 0xFF0500),
        (126.609, 0xFF1000),
        (123.217, 0xFC2500),
        (119.826, 0xF63E00),
        (116.435, 0xF15700),
        (113.043, 0xEC6D00),
        (109.652, 0xE68600),
        (106.261, 0xE29B00),
        (102.87, 0xDCB400),
        (99.478, 0xD6CD00),
        (97.217, 0xD3DB00),
        (93.826, 0xCEF400),
        (90.435, 0x05FD00),
        (87.043, 0x05F900),
        (83.652, 0x05F500),
        (80.261, 0x04F100),
        (76.87, 0x04ED00),
        (73.478, 0x04E900),
        (70.087, 0x04E500),
        (66.696, 0x04E200),
        (63.304, 0x04DD00),
        (59.913, 0x03DA00),
        (56.522, 0x03D600),
        (53.13, 0x03D100),
        (49.739, 0x03CE00),
        (46.348, 0x03C800),
        (42.957, 0x02C200),
        (39.565, 0x02BB00),
        (36.174, 0x02B400),
        (32.783, 0x02AD00),
        (30.522, 0x02A800),
        (27.13, 0x02A200),
        (23.739, 0x019B00),
        (20.348, 0x018D00),
        (16.957, 0x017700),
        (13.565, 0x016200),
        (10.174, 0x015000),
        (6.783, 0x013A00),
        (3.391, 0x002800),
        (0, 0x001200),
    ]

    /// Temperature, 50 °C at the top down to 10 °C at the bottom.
    ///
    /// Sampled pixel by pixel from the vendor's own `Temp.bmp`, which ships
    /// with every SL-SS-GUI build and is the lookup ramp the original uses.
    /// Ordered from the top of the legend downward.
    static let tempRamp: [(value: Double, rgb: UInt32)] = [
        (50, 0xFF0000),
        (48.879, 0xF70A00),
        (48.131, 0xF01400),
        (47.009, 0xE02900),
        (45.888, 0xD93300),
        (44.766, 0xD13D00),
        (44.019, 0xC94700),
        (42.897, 0xBA5C00),
        (41.776, 0xB26600),
        (40.654, 0xAB7000),
        (39.907, 0xA37A00),
        (38.785, 0x948F00),
        (37.664, 0x8C9900),
        (36.542, 0x85A300),
        (35.794, 0x7DAD00),
        (34.673, 0x6EC200),
        (33.551, 0x66CC00),
        (32.43, 0x57CF00),
        (31.682, 0x57CF00),
        (30.561, 0x47D300),
        (29.439, 0x40D400),
        (28.318, 0x30D800),
        (27.57, 0x29DA00),
        (26.449, 0x21DB00),
        (25.327, 0x1ADD00),
        (24.206, 0x0AE000),
        (23.458, 0x03E200),
        (22.336, 0x00E400),
        (21.215, 0x00E600),
        (20.093, 0x00E900),
        (19.346, 0x00EB00),
        (18.224, 0x00EC00),
        (17.103, 0x00F000),
        (15.981, 0x00F100),
        (15.234, 0x00F300),
        (14.112, 0x00F500),
        (12.991, 0x00F800),
        (11.869, 0x00FA00),
        (11.121, 0x00FC00),
        (10, 0x00FD00),
    ]

    /// Colour for a cell at a given percentage, 0 to 130.
    static func cellColor(percent: Double) -> Color {
        lookup(cellRamp, percent)
    }

    /// Colour for a temperature in degrees Celsius, on the vendor's 10–50 scale.
    /// Colour by how far a cell sits from the pack's own median, in millivolts.
    ///
    /// The vendor's `Zellen` ramp cannot show a weak cell, and this is not an
    /// opinion — it is in the ramp data. The colour only leaves green above
    /// 92 % of a 4.0 V full scale, i.e. above 3.68 V per cell, which a LiFePO4
    /// cell never reaches in service. Everything from a healthy 3.30 V down to
    /// a collapsed 1.50 V is green; it merely gets darker, by about 5 % per
    /// 0.1 V. Nobody sees that. A pack in this archive with a 492 mV spread
    /// still draws as a flat green field on the vendor's own printout.
    ///
    /// So this is offered *alongside* his ramp, never instead of it —
    /// `archive/DESIGN.md` keeps the vendor encoding because operators already read
    /// it. This one answers the different question an operator actually has:
    /// which cell is out of line with the rest?
    ///
    /// Median, not mean, because the outlier is exactly what we are looking
    /// for and it should not be allowed to drag the reference it is measured
    /// against.
    ///
    /// Thresholds are working values, not vendor figures, and the millivolt
    /// number is always shown beside the colour so the reading can be
    /// disagreed with:  under 20 mV normal · 20-50 amber · over 50 red.
    static func deviationColor(cellVolts v: Double, median: Double) -> Color {
        let mv = abs(v - median) * 1000
        switch mv {
        case ..<20:  return Color(red: 0.24, green: 0.84, blue: 0.55)
        case ..<50:  return Color(red: 0.96, green: 0.65, blue: 0.14)
        default:     return Color(red: 0.90, green: 0.28, blue: 0.31)
        }
    }

    /// The median of whatever cells were read, or nil if none were.
    static func median(_ cells: [Double]) -> Double? {
        guard !cells.isEmpty else { return nil }
        let s = cells.sorted()
        return s.count % 2 == 1 ? s[s.count/2] : (s[s.count/2 - 1] + s[s.count/2]) / 2
    }

    static func tempColor(celsius: Double) -> Color {
        lookup(tempRamp, celsius)
    }

    /// Cell percentage from a cell voltage: 4,0 V is 100 %, 0 V is 0 %.
    ///
    /// Measured, not assumed. The first attempt here read the `<=100%` label
    /// in the vendor's screenshots as a scale gradation and put 100 % at
    /// 3,5 V. Measuring the label's pixel position showed it tracks the top of
    /// the green fill, so it is a pointer at the current level and carries no
    /// scale information at all.
    ///
    /// What settled it was the vendor's own waterfall. Sampling the mean
    /// colour across the Entladen screenshot's waterfall at two points in the
    /// run, and matching those colours back against `cellRamp`, gives 79 % and
    /// 62 %. Reading the blue discharge trace on the same screenshot at the
    /// same two moments gives 3,205 V and 2,634 V per cell. Two points, two
    /// unknowns:
    ///
    ///     100 % lands at 3,91 V and 0 % at 0,55 V
    ///
    /// which within the measurement error of both readings is 4,0 V and 0 V.
    /// That also makes the legend coherent: 130 % is 5,2 V, a voltage no
    /// healthy cell reaches, which is why red means a fault rather than a
    /// state of charge, and 0 % is a collapsed cell — the black band the
    /// vendor's fourth example shows after a pack was driven past its own
    /// electronics.
    ///
    /// This is an inference from measurement, not a documented figure. It is
    /// the best available and it is reproducible from files in `reference/`.
    static func percent(forCellVolts v: Double) -> Double {
        v / 4.0 * 100
    }

    /// Linear interpolation across a ramp that is ordered high value first.
    private static func lookup(_ ramp: [(value: Double, rgb: UInt32)], _ v: Double) -> Color {
        guard let first = ramp.first, let last = ramp.last else { return .black }
        if v >= first.value { return Color(hex: first.rgb) }
        if v <= last.value { return Color(hex: last.rgb) }
        for i in 0..<(ramp.count - 1) {
            let a = ramp[i], b = ramp[i + 1]
            if v <= a.value && v >= b.value {
                let span = a.value - b.value
                let t = span == 0 ? 0 : (a.value - v) / span
                return blend(a.rgb, b.rgb, t)
            }
        }
        return Color(hex: last.rgb)
    }

    private static func blend(_ a: UInt32, _ b: UInt32, _ t: Double) -> Color {
        func ch(_ x: UInt32, _ shift: UInt32) -> Double { Double((x >> shift) & 0xFF) / 255 }
        return Color(
            .sRGB,
            red: ch(a, 16) + (ch(b, 16) - ch(a, 16)) * t,
            green: ch(a, 8) + (ch(b, 8) - ch(a, 8)) * t,
            blue: ch(a, 0) + (ch(b, 0) - ch(a, 0)) * t,
            opacity: 1
        )
    }
}
