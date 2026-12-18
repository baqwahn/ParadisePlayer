import SwiftUI

/// Pitch-Fader im Stil des Technics SL-1210: kräftige Schiene, Fader-Kappe mit Mittellinie,
/// Skala mit Strichen und Prozentzahlen, Nullmarke („LED“) und Mittelrastung.
///
/// Ziehen verschiebt relativ zur Startposition (kein Springen beim Anfassen),
/// Doppeltippen setzt auf 0 zurück.
struct PitchFader: View {
    @Binding var value: Double
    /// ±8 oder ±16 %
    let range: Double

    @State private var dragStart: Double?

    private let capWidth: CGFloat = 18
    private let capHeight: CGFloat = 30
    private let trackHeight: CGFloat = 8
    private let scaleHeight: CGFloat = 22

    private var isZero: Bool { abs(value) < 0.05 }

    var body: some View {
        // Farbschema lesen, damit die Canvas-Zeichnungen beim Wechsel neu gezeichnet werden
        let _ = ThemeState.shared.theme
        GeometryReader { geo in
            let usable = max(1, geo.size.width - capWidth)
            let capX = capWidth / 2 + CGFloat((value + range) / (2 * range)) * usable

            ZStack(alignment: .topLeading) {
                Canvas { context, size in
                    drawScale(in: &context, size: size, usable: usable)
                    drawTrack(in: &context, size: size, usable: usable, capX: capX)
                }

                cap
                    .position(x: capX, y: capHeight / 2)
            }
            .contentShape(Rectangle())
            .gesture(dragGesture(usable: usable))
            .onTapGesture(count: 2) { value = 0 }
        }
        .frame(height: capHeight + scaleHeight)
        .sensoryFeedback(.impact(weight: .light), trigger: isZero) { _, zero in zero }
        .accessibilityRepresentation {
            Slider(value: $value, in: -range...range, step: 0.1) { Text("Tempo") }
        }
    }

    // MARK: Fader-Kappe

    private var cap: some View {
        RoundedRectangle(cornerRadius: 4, style: .continuous)
            .fill(LinearGradient(colors: [Color(hex: 0xF7F5EE), Color(hex: 0xC9C6BC)],
                                 startPoint: .top, endPoint: .bottom))
            .overlay(
                // Mittellinie wie auf der Kappe des 1210
                Rectangle()
                    .fill(Theme.neonPink)
                    .frame(width: 2, height: capHeight - 10)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 4, style: .continuous)
                    .strokeBorder(Color.black.opacity(0.25), lineWidth: 0.5)
            )
            .frame(width: capWidth, height: capHeight)
            .shadow(color: .black.opacity(0.45), radius: 3, y: 2)
    }

    // MARK: Zeichnen

    private func x(for v: Double, usable: CGFloat) -> CGFloat {
        capWidth / 2 + CGFloat((v + range) / (2 * range)) * usable
    }

    /// Schiene mit Füllung von der Mitte bis zur Kappe und Nullmarke.
    private func drawTrack(in context: inout GraphicsContext, size: CGSize, usable: CGFloat, capX: CGFloat) {
        let y = capHeight / 2
        let track = CGRect(x: capWidth / 2, y: y - trackHeight / 2, width: usable, height: trackHeight)
        context.fill(Path(roundedRect: track, cornerRadius: trackHeight / 2), with: .color(Color.black.opacity(0.55)))
        context.stroke(Path(roundedRect: track, cornerRadius: trackHeight / 2), with: .color(Theme.border), lineWidth: 1)

        let center = x(for: 0, usable: usable)
        if !isZero {
            let fill = CGRect(x: min(center, capX), y: y - trackHeight / 2 + 1.5,
                              width: abs(capX - center), height: trackHeight - 3)
            context.fill(Path(roundedRect: fill, cornerRadius: (trackHeight - 3) / 2),
                         with: .color(Theme.neonPink.opacity(0.85)))
        }

        // Nullmarke über der Schiene, leuchtet bei genau 0 (wie die LED am 1210)
        let led = CGRect(x: center - 3, y: y - trackHeight / 2 - 9, width: 6, height: 6)
        if isZero {
            context.fill(Path(ellipseIn: led.insetBy(dx: -3, dy: -3)), with: .color(Theme.neonPink.opacity(0.25)))
        }
        context.fill(Path(ellipseIn: led), with: .color(isZero ? Theme.neonPink : Theme.textSecondary.opacity(0.35)))
    }

    /// Skala unter der Schiene: kleine Striche je Prozent, große Striche mit Zahl.
    private func drawScale(in context: inout GraphicsContext, size: CGSize, usable: CGFloat) {
        let top = capHeight / 2 + trackHeight / 2 + 4
        let minor: Double = range <= 8 ? 1 : 2
        var major: Double = range <= 8 ? 2 : 4
        // Auf schmalen Geräten nur jede zweite Zahl, damit nichts überlappt
        if usable < 220 { major *= 2 }

        var v = -range
        while v <= range + 0.001 {
            let px = x(for: v, usable: usable)
            let isMajor = abs(v.remainder(dividingBy: major)) < 0.001
            let zero = abs(v) < 0.001
            var tick = Path()
            tick.move(to: CGPoint(x: px, y: top))
            tick.addLine(to: CGPoint(x: px, y: top + (isMajor || zero ? 7 : 4)))
            let color: Color = zero ? Theme.neonPink : Theme.textSecondary.opacity(isMajor ? 0.9 : 0.5)
            context.stroke(tick, with: .color(color), lineWidth: zero ? 1.5 : 1)

            if isMajor || zero {
                let label = zero ? "0" : (v > 0 ? "+" : "−") + String(Int(abs(v)))
                let text = context.resolve(
                    Text(label)
                        .font(.system(size: 9, weight: .semibold).monospacedDigit())
                        .foregroundStyle(color)
                )
                context.draw(text, at: CGPoint(x: px, y: top + 14), anchor: .center)
            }
            v += minor
        }
    }

    // MARK: Ziehen

    private func dragGesture(usable: CGFloat) -> some Gesture {
        DragGesture(minimumDistance: 2)
            .onChanged { drag in
                if dragStart == nil { dragStart = value }
                let start = dragStart ?? value
                var new = start + Double(drag.translation.width / usable) * 2 * range
                new = min(range, max(-range, new))
                // Mittelrastung: in der Nähe von 0 einrasten
                if abs(new) < range * 0.025 { new = 0 }
                value = (new * 10).rounded() / 10
            }
            .onEnded { _ in dragStart = nil }
    }
}
