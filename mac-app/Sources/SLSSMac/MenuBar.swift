import SwiftUI
import AppKit

/// The menu-bar readout: what the bench is doing, without the window.
///
/// Like AlDente's: one short label in the menu bar, a small panel on click.
/// The window can be closed while a test runs; the link, the supervision and
/// the alerts live in the app, not in the window.
struct MenuBarLabel: View {
    @ObservedObject var device: DeviceController
    @ObservedObject var session: TestSession

    var body: some View {
        Text(text).monospacedDigit()
    }

    private var text: String {
        if device.isSimulated { return "Plateau · no pack" }
        if device.isDischarging, let ah = session.measuredAh { return String(format: "TEST %.2f Ah", ah) }
        if let r1 = device.r1, r1.chargerEngaged {
            let v = device.packVoltage.map { String(format: " %.1f V", $0) } ?? ""
            return ((r1.endOfChargeRamp ?? 0) >= 3000 ? "FULL" : "CHG") + v
        }
        if device.stopReason != nil { return "STOP" }
        return device.packVoltage.map { String(format: "%.1f V", $0) } ?? "Plateau"
    }
}

struct MenuBarPanel: View {
    @ObservedObject var device: DeviceController
    @ObservedObject var session: TestSession
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(tr("PLATEAU")).font(.system(size: 11, weight: .bold, design: .monospaced)).kerning(2)
            row(tr("Link"), device.isSimulated ? "replay" : (device.link.isConnected ? "live" : "none"))
            row(tr("Pack"), device.packVoltage.map { String(format: "%.2f V", $0) } ?? "--")
            row(tr("Charger"), device.r1.map { $0.chargerEngaged ? ($0.chargeMode == "2A" ? "on · 2 A" : "on · 0.6 A") : "off" } ?? "--")
            row(tr("Load"), device.isDischarging ? "on" : "off")
            if session.isRecording || session.archived != nil {
                row(tr("Time"), session.elapsedText)
                row(tr("Ah"), session.measuredAh.map { String(format: "%.2f", $0) } ?? "--")
                row(tr("Wh"), session.wattHours.map { String(format: "%.0f", $0) } ?? "--")
            }
            if let low = device.r2?.cellsVolts.filter({ $0 > 0 }).min() {
                row(tr("Lowest cell"), String(format: "%.2f V", low))
            }
            if let reason = device.stopReason {
                Text(reason).font(.system(size: 11)).foregroundStyle(.red).fixedSize(horizontal: false, vertical: true)
            }
            Divider()
            HStack {
                Button(tr("Open window")) {
                    NSApp.activate(ignoringOtherApps: true)
                    if let w = NSApp.windows.first(where: { $0.canBecomeMain && $0.isVisible }) {
                        w.makeKeyAndOrderFront(nil)
                    } else {
                        openWindow(id: "main")
                    }
                }
                Spacer()
                Button(tr("Stop everything")) { device.run(.allStop) }
                    .help("Charger and load off at once")
                    .foregroundStyle(.red)
            }
        }
        .padding(14)
        .frame(width: 260)
    }

    private func row(_ k: String, _ v: String) -> some View {
        HStack { Text(k).foregroundStyle(.secondary); Spacer(); Text(v).monospacedDigit() }
            .font(.system(size: 12, design: .monospaced))
    }
}
