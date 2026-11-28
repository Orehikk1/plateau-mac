import SwiftUI
import CoreImage.CIFilterBuiltins
import AppKit

/// The 20 x 10 mm pack sticker (Niimbot thermal, black on white).
///
/// Two designs the owner chose on 2026-10-19:
/// - **A, block**: grade as a big white letter on black, then the owner's own
///   format: "4,13 Ah" / "302 Wh · Bal 68 OK" / date and %.
/// - **C, QR**: a QR that holds the pack passport as text (no website
///   needed), the grade, Ah, Wh, cutoff and date.
/// Numbers only, no advice (owner's rule).
struct PackLabel: View {
    enum Style: String, CaseIterable { case block = "A", qr = "C" }
    let test: StoredTest
    let grade: String
    let style: Style

    /// 10 points per mm, so the view is 200 x 100 and renders crisp at any scale.
    var body: some View {
        ZStack {
            Color.white
            switch style {
            case .block: block
            case .qr: qr
            }
        }
        .frame(width: 200, height: 100)
        .foregroundStyle(Color.black)
    }

    private var ah: String { String(format: "%.2f", test.ahTotal).replacingOccurrences(of: ".", with: ",") }
    private var wh: String { String(format: "%.0f Wh", test.wattHours) }
    private var pct: String { String(format: "%.0f%%", test.ahTotal / max(0.1, test.referenceCapacityAh) * 100) }
    private var cutoff: String {
        if test.isImported { return String(format: "Bal %.0f OK", test.cutoffVolts) }
        return test.isBalance68 ? "Bal 68 OK" : String(format: "%.0f V OK", test.cutoffVolts)
    }
    private var date: String {
        let f = DateFormatter(); f.dateFormat = "dd.MM.yyyy"; return f.string(from: test.startedAt)
    }

    private var block: some View {
        HStack(spacing: 8) {
            RoundedRectangle(cornerRadius: 5).fill(Color.black)
                .frame(width: 44, height: 88)
                .overlay(Text(grade).font(.system(size: 64, weight: .heavy)).foregroundStyle(Color.white))
            VStack(alignment: .leading, spacing: 3) {
                Text("\(ah) Ah").font(.system(size: 26, weight: .bold)).lineLimit(1).minimumScaleFactor(0.6)
                Text("\(wh) · \(cutoff)").font(.system(size: 12, design: .monospaced)).lineLimit(1).minimumScaleFactor(0.6)
                Rectangle().frame(height: 1.5)
                HStack {
                    Text(date)
                    Spacer(minLength: 2)
                    Text(pct)
                }
                .lineLimit(1).minimumScaleFactor(0.7)
                .font(.system(size: 14, design: .monospaced))
            }
        }
        .padding(6)
    }

    /// Design C. Every line is bold and at least 13 units (1.3 mm) tall: the
    /// Niimbot prints at 203 dpi, and 11-unit regular text came out unreadable
    /// on the first real prints (owner, 19 Oct 2026).
    private var qr: some View {
        HStack(alignment: .center, spacing: 6) {
            Image(nsImage: Self.qrImage(shortCode))
                .interpolation(.none).resizable()
                .frame(width: 76, height: 76)
            VStack(alignment: .leading, spacing: 0) {
                HStack(alignment: .center, spacing: 5) {
                    RoundedRectangle(cornerRadius: 4).fill(Color.black).frame(width: 24, height: 25)
                        .overlay(Text(grade).font(.system(size: 22, weight: .heavy)).foregroundStyle(Color.white))
                    (Text(ah).font(.system(size: 22, weight: .heavy)) + Text(" Ah").font(.system(size: 13, weight: .bold)))
                        .lineLimit(1).fixedSize()
                }
                Spacer(minLength: 0)
                Text(wh).font(.system(size: 16, weight: .bold)).lineLimit(1).minimumScaleFactor(0.8)
                Spacer(minLength: 0)
                Text(cutoff).font(.system(size: 16, weight: .bold)).lineLimit(1).minimumScaleFactor(0.8)
                Spacer(minLength: 0)
                Text(date).font(.system(size: 13, weight: .semibold)).lineLimit(1).minimumScaleFactor(0.8)
            }
            .frame(height: 78)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 7).padding(.vertical, 10)
    }

    /// What the sticker's QR carries. A 20 x 10 mm label at 203 dpi only fits
    /// a version-2 code (25 modules, about 2.5 dots each), so about 30
    /// characters: serial, Ah, Wh, grade, date, cutoff.
    var shortCode: String {
        let f = DateFormatter(); f.dateFormat = "ddMMyy"
        let cut = test.isImported ? "B\(Int(test.cutoffVolts))" : "\(Int(test.cutoffVolts))V"
        return "\(test.serial) \(String(format: "%.2f", test.ahTotal))Ah \(Int(test.wattHours.rounded()))Wh \(grade) \(f.string(from: test.startedAt)) \(cut)"
    }

    /// The full passport as text, for a larger label or a report.
    var passportText: String {
        var lines = [
            "PLATEAU PACK PASSPORT",
            "Serial: \(test.serial)",
            "Grade: \(grade) (\(pct) of \(String(format: "%.1f", test.referenceCapacityAh)) Ah)",
            "Capacity: \(ah) Ah, \(wh)",
            "Test: \(date), \(String(format: "%.1f", test.dischargeCurrentAmps)) A to \(test.isImported ? "Balance \(Int(test.cutoffVolts)) (original scale)" : "\(Int(test.cutoffVolts)) V")",
        ]
        if let v = test.minCellVolts { lines.append(String(format: "Weakest cell at end: %.2f V", v)) }
        if let s = test.cellSpreadVolts { lines.append(String(format: "Cell spread at end: %.2f V", s)) }
        if let y = test.packYear { lines.append("Label year: \(y)") }
        if let c = test.cellsReplacedYear { lines.append("Cells replaced: \(c)\(test.cellsReplacedKind.map { " (\($0))" } ?? "")") }
        lines.append("Measured values from one bench test. Not a guarantee of range, life or safety.")
        return lines.joined(separator: "\n")
    }

    static func qrImage(_ text: String) -> NSImage {
        let f = CIFilter.qrCodeGenerator()
        f.message = Data(text.utf8)
        f.correctionLevel = "L"
        guard let ci = f.outputImage?.transformed(by: CGAffineTransform(scaleX: 8, y: 8)) else { return NSImage() }
        let rep = NSCIImageRep(ciImage: ci)
        let img = NSImage(size: rep.size); img.addRepresentation(rep)
        return img
    }

    /// Writes the label as PNG at the printer's own resolution (203 dpi:
    /// 160 x 80 px) and a 600 dpi copy for other printers. Returns the folder.
    @MainActor
    static func save(test: StoredTest, grade: String, style: Style) -> URL? {
        let folder = BatteryLibrary.folder.deletingLastPathComponent().appendingPathComponent("Labels", isDirectory: true)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let stem = "\(BatteryLibrary.safe(test.serial.isEmpty ? "unknown" : test.serial))_\(style.rawValue)"
        for (suffix, scale) in [("203dpi", 0.8), ("600dpi", 2.36)] {
            let r = ImageRenderer(content: PackLabel(test: test, grade: grade, style: style))
            r.scale = scale
            guard let cg = r.cgImage else { continue }
            let rep = suffix == "203dpi" ? Self.blackAndWhite(cg) : NSBitmapImageRep(cgImage: cg)
            guard let png = rep.representation(using: .png, properties: [:]) else { continue }
            try? png.write(to: folder.appendingPathComponent("\(stem)_\(suffix).png"))
        }
        return folder
    }

    /// Thermal printers print a dot or no dot. Grey edges from anti-aliasing
    /// get dithered into fuzz, so the printer-resolution file is cut to pure
    /// black and white here, at a threshold that keeps thin strokes.
    private static func blackAndWhite(_ cg: CGImage) -> NSBitmapImageRep {
        let w = cg.width, h = cg.height
        guard let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: w, pixelsHigh: h, bitsPerSample: 8,
                                         samplesPerPixel: 1, hasAlpha: false, isPlanar: false,
                                         colorSpaceName: .deviceWhite, bytesPerRow: w, bitsPerPixel: 8),
              let ctx = NSGraphicsContext(bitmapImageRep: rep) else { return NSBitmapImageRep(cgImage: cg) }
        ctx.cgContext.setFillColor(gray: 1, alpha: 1)
        ctx.cgContext.fill(CGRect(x: 0, y: 0, width: w, height: h))
        ctx.cgContext.draw(cg, in: CGRect(x: 0, y: 0, width: w, height: h))
        if let d = rep.bitmapData {
            for i in 0..<(w * h) { d[i] = d[i] < 140 ? 0 : 255 }
        }
        return rep
    }
}
