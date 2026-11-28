import SwiftUI

/// The original's "Daten Abfrage" block: two lamps that flash as each
/// command goes out (Senden) and each reply comes back (Empfang) (IDEAS N2).
struct TrafficLamps: View {
    var body: some View {
        // Flashes run in Core Animation; the page redraws on every device
        // update and hands in the latest send / receive times.
        HStack(spacing: DS.S.lg) {
            lamp("Send") { TrafficClock.shared.times.sent }
            lamp("Receive") { TrafficClock.shared.times.received }
            Spacer(minLength: 0)
        }
    }

    /// Both lamps green, as in the original.
    private func lamp(_ en: String, _ source: @escaping () -> Date) -> some View {
        HStack(spacing: 7) {
            LayerPulse(kind: .flash, color: DS.C.ok, idle: DS.C.keyDead, source: source, size: 10)
                .frame(width: 12, height: 12)
                .overlay(Circle().strokeBorder(DS.C.border, lineWidth: 1).frame(width: 10, height: 10))
            Text(tr(en)).font(DS.F.body).foregroundStyle(DS.C.text)
        }
    }
}

/// The Segway key's eight bars, as the original's "voll … leer" column, from
/// the pack's own charge estimate (R2 field 14) (IDEAS N1). The pack's
/// estimate, not a measurement; it is read with every R2, about every 20 s.
struct KeyBarsColumn: View {
    let bars: Int?
    let percent: Int?

    var body: some View {
        HStack(alignment: .center, spacing: DS.S.md) {
            VStack(spacing: 2.5) {
                ForEach((0..<8).reversed(), id: \.self) { i in
                    let on = (bars ?? 0) > i
                    RoundedRectangle(cornerRadius: 2)
                        .fill(on ? barColor : DS.C.keyDead)
                        .frame(width: 34, height: 5)
                        .shadow(color: on ? barColor.opacity(0.45) : .clear, radius: 3)
                }
            }
            VStack(alignment: .leading, spacing: 4) {
                HStack(alignment: .firstTextBaseline, spacing: 3) {
                    Text(bars.map(String.init) ?? "–").font(.system(size: 20, weight: .semibold, design: .monospaced))
                        .foregroundStyle(DS.C.text)
                    Text("/ 8 bars").font(DS.F.label).foregroundStyle(DS.C.textSecondary)
                }
                Text(percent.map { "\($0) % pack estimate" } ?? "waiting for R2").font(DS.F.micro).foregroundStyle(DS.C.textTertiary)
            }
            .frame(height: 60)
        }
    }

    private var barColor: Color {
        guard let b = bars else { return DS.C.keyDead }
        return b <= 1 ? DS.C.alarm : (b <= 3 ? DS.C.accent : DS.C.ok)
    }
}
