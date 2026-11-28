import SwiftUI
import AppKit

/// First-launch welcome, five short pages (owner asked for one like his
/// MarketPulse app, 2026-10-19), in Plateau's style: black display, one
/// orange, mono type. Shown once; reopen it from Help.
struct WelcomeView: View {
    var onDone: () -> Void
    @State private var page = 0
    @State private var appeared = false
    @State private var pulse = false
    @AppStorage("hideWelcome") private var hideWelcome = false

    private struct Step { let icon: String; let title: String; let text: String }
    private let steps: [Step] = [
        Step(icon: "logo", title: tr("PLATEAU"),
             text: tr("Tests Segway PT battery packs on the SL02 charger and SS01 load.\nCharge, test, and know what each pack holds.")),
        Step(icon: "gauge.with.dots.needle.67percent", title: tr("The Bench"),
             text: tr("Type or scan the serial. CHARGE fills the pack, CHECK 2 MIN shows each cell under load.\nThe full test is in Workshop › Discharge; it stops at the cutoff and saves itself.")),
        Step(icon: "rectangle.stack.fill", title: tr("The Pack room"),
             text: tr("Every pack's passport: result, history, which cell ran out first,\nsticker and a PDF report to send on.")),
        Step(icon: "iphone.radiowaves.left.and.right", title: tr("Alerts on your iPhone"),
             text: tr("Turn on alerts on the Bench and your iPhone rings\nwhen a test ends, stops, or a charge is full.")),
        Step(icon: "exclamationmark.shield.fill", title: tr("Two rules"),
             text: tr("One program per cable: quit the original before you start.\nNever leave a deeply discharged pack unattended.")),
    ]

    var body: some View {
        ZStack {
            Color(red: 0.055, green: 0.06, blue: 0.065)
            // Slow breathing glow behind the logo, like an instrument that is on.
            Circle()
                .fill(P.orange)
                .frame(width: 320, height: 320)
                .blur(radius: 90)
                .opacity(pulse ? 0.22 : 0.06)
                .scaleEffect(pulse ? 1.12 : 0.9)
                .offset(y: -90)
                .animation(.easeInOut(duration: 2.2).repeatForever(autoreverses: true), value: pulse)
            VStack(spacing: 0) {
                HStack {
                    Text(page == 0 ? "WELCOME" : "PLATEAU").font(.system(size: 11, weight: .bold, design: .monospaced)).kerning(3).foregroundStyle(P.dim)
                    Spacer()
                    Text(String(format: "%02d / %02d", page + 1, steps.count)).font(.system(size: 11, design: .monospaced)).foregroundStyle(P.dim)
                }
                Spacer()
                Group {
                    if steps[page].icon == "logo" {
                        // The app icon is the logo: the amber "68" instrument.
                        Image(nsImage: NSApp.applicationIconImage)
                            .resizable().interpolation(.high)
                            .frame(width: 150, height: 150)
                            .shadow(color: P.orange.opacity(pulse ? 0.55 : 0.15), radius: pulse ? 34 : 14)
                            .animation(.easeInOut(duration: 2.2).repeatForever(autoreverses: true), value: pulse)
                    } else {
                        ZStack {
                            Circle().fill(P.orange.opacity(0.12)).frame(width: 104, height: 104)
                            Circle().stroke(P.orange.opacity(0.35), lineWidth: 1).frame(width: 104, height: 104)
                            Image(systemName: steps[page].icon).font(.system(size: 40, weight: .light)).foregroundStyle(P.orange)
                        }
                    }
                }
                .scaleEffect(appeared ? 1 : 0.7).opacity(appeared ? 1 : 0)
                .animation(.spring(response: 0.45, dampingFraction: 0.7), value: page)
                Spacer().frame(height: 30)
                if steps[page].icon == "logo" {
                    // Wordmark, as in the window header.
                    Text(tr("PLATEAU")).font(.system(size: 34, weight: .bold, design: .monospaced)).kerning(8)
                        .foregroundStyle(P.dot).id("t\(page)").transition(.opacity)
                } else {
                    Text(steps[page].title).font(.system(size: 24, weight: .semibold, design: .monospaced)).foregroundStyle(P.dot)
                        .id("t\(page)").transition(.opacity)
                }
                Spacer().frame(height: 14)
                Text(steps[page].text).font(.system(size: 13)).foregroundStyle(Color.white.opacity(0.55))
                    .multilineTextAlignment(.center).lineSpacing(4).id("s\(page)").transition(.opacity)
                Spacer()
                HStack(spacing: 7) {
                    ForEach(steps.indices, id: \.self) { i in
                        Capsule().fill(i == page ? P.orange : Color.white.opacity(0.2))
                            .frame(width: i == page ? 22 : 7, height: 7)
                    }
                }
                .animation(.easeInOut(duration: 0.25), value: page)
                Spacer().frame(height: 26)
                Button {
                    if page < steps.count - 1 { withAnimation { page += 1 } } else { onDone() }
                } label: {
                    HStack(spacing: 8) {
                        Text(tr(page < steps.count - 1 ? "Continue" : "Start"))
                        Image(systemName: "arrow.right")
                    }
                    .font(.system(size: 15, weight: .bold, design: .monospaced))
                    .foregroundStyle(Color.black)
                    .frame(width: 260, height: 48)
                    .background(P.orange)
                    .clipShape(RoundedRectangle(cornerRadius: 12))
                }
                .buttonStyle(.plain)
                .keyboardShortcut(.defaultAction)
                HStack(spacing: 18) {
                    Button(tr("Skip")) { onDone() }
                        .buttonStyle(.plain).font(.system(size: 12)).foregroundStyle(P.dim)
                    Toggle(isOn: $hideWelcome) {
                        Text(tr("Don't show at next launch")).font(.system(size: 12)).foregroundStyle(P.dim)
                    }
                    .toggleStyle(.checkbox)
                }
                .padding(.top, 12)
            }
            .padding(30)
        }
        .frame(width: 480, height: 560)
        .onAppear {
            withAnimation(.spring(response: 0.5, dampingFraction: 0.7).delay(0.1)) { appeared = true }
            pulse = true
        }
    }
}

/// Shows the welcome cards as their own borderless floating card, with the
/// main window hidden until the last card is done (like MarketPulse).
@MainActor
final class WelcomeWindow: NSObject, NSWindowDelegate {
    static let shared = WelcomeWindow()
    private var window: NSWindow?
    private var onFinish: (() -> Void)?

    func show(onFinish: @escaping () -> Void) {
        self.onFinish = onFinish
        if let w = window { w.makeKeyAndOrderFront(nil); return }
        let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 480, height: 560),
                         styleMask: [.borderless, .fullSizeContentView], backing: .buffered, defer: false)
        w.isOpaque = false
        w.backgroundColor = .clear
        w.hasShadow = true
        w.level = .floating
        w.isReleasedWhenClosed = false
        w.isMovableByWindowBackground = true
        w.delegate = self
        let host = NSHostingView(rootView: WelcomeView { [weak self] in self?.finish() }
            .clipShape(RoundedRectangle(cornerRadius: 22)))
        host.wantsLayer = true
        host.layer?.cornerRadius = 22
        host.layer?.masksToBounds = true
        w.contentView = host
        w.center()
        window = w
        NSApp.activate(ignoringOtherApps: true)
        w.makeKeyAndOrderFront(nil)
    }

    private func finish() {
        window?.orderOut(nil)
        window = nil
        onFinish?()
        onFinish = nil
    }
}
