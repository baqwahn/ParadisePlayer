import SwiftUI

/// Großer Balken zum Wisch-Skippen: Die ganze Fläche ist greifbar.
/// Antippen springt an die Stelle, Wischen spult hörbar mit (wie Scratch-Vorschau),
/// beim Loslassen wird exakt positioniert.
struct WaveformScrubber: View {
    let waveform: Waveform?
    let duration: TimeInterval
    let statusText: String?
    /// Drehendes Rad nur beim Laden, nicht bei Hinweisen wie "Track aus der Liste wählen".
    var isBusy = false
    let currentTime: () -> TimeInterval
    let onSeek: (TimeInterval) -> Void
    /// Lautheitsverlauf und True-Peak-Markierungen (optional).
    var loudness: LoudnessResult? = nil
    var showLoudness = true
    var target: Double = -14
    var palette: WaveformPalette = .sunset

    var height: CGFloat = 180

    @State private var dragFraction: Double?
    @State private var lastLiveSeek = Date.distantPast

    var body: some View {
        GeometryReader { geo in
            ZStack(alignment: .leading) {
                RoundedRectangle(cornerRadius: Theme.radiusCard, style: .continuous)
                    .fill(Theme.surface)

                // Die Wellenform wird nur neu gezeichnet, wenn sich Track, Größe oder Farben ändern.
                // Pro Bild bewegt sich nur die Maske für den gespielten Teil und der Abspielstrich.
                Group {
                    // Noch nicht gespielt (gedämpft)
                    Canvas { context, size in draw(in: &context, size: size, progress: 0) }

                    // Gespielt (volle Farben), per Maske bis zur aktuellen Position sichtbar
                    Canvas { context, size in draw(in: &context, size: size, progress: 2) }
                        .mask(alignment: .leading) {
                            TimelineView(.animation(minimumInterval: 1.0 / 30)) { _ in
                                Rectangle().frame(width: max(0, currentProgress * geo.size.width))
                            }
                        }

                    // LUFS-Verlauf und True-Peak-Markierungen
                    if showLoudness, let loudness {
                        Canvas { context, size in drawLoudness(loudness, in: &context, size: size) }
                    }
                }
                .clipShape(RoundedRectangle(cornerRadius: Theme.radiusCard, style: .continuous))

                // Abspielposition
                TimelineView(.animation(minimumInterval: 1.0 / 30)) { _ in
                    Capsule()
                        .fill(Theme.text)
                        .frame(width: 3)
                        .padding(.vertical, 8)
                        .shadow(color: Theme.neonPink.opacity(0.8), radius: 6)
                        .offset(x: max(0, min(geo.size.width - 3, currentProgress * geo.size.width - 1.5)))
                        .opacity(duration > 0 ? 1 : 0)
                }

                if let dragFraction {
                    Text(TimeFormat.string(dragFraction * duration))
                        .font(.callout.monospacedDigit().weight(.semibold))
                        .foregroundStyle(Theme.background)
                        .padding(.horizontal, 10).padding(.vertical, 4)
                        .background(Capsule().fill(Theme.text))
                        .position(x: max(36, min(geo.size.width - 36, dragFraction * geo.size.width)), y: 20)
                }

                if let statusText {
                    HStack(spacing: 8) {
                        if isBusy { ProgressView().tint(Theme.text) }
                        Text(statusText).font(.subheadline).foregroundStyle(Theme.textBody)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }
            .overlay(
                RoundedRectangle(cornerRadius: Theme.radiusCard, style: .continuous)
                    .strokeBorder(Theme.border, lineWidth: 1)
            )
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { value in
                        guard duration > 0 else { return }
                        let fraction = clamp(value.location.x / geo.size.width)
                        dragFraction = fraction
                        if Date().timeIntervalSince(lastLiveSeek) > 0.12 {
                            lastLiveSeek = Date()
                            onSeek(fraction * duration)
                        }
                    }
                    .onEnded { value in
                        guard duration > 0 else { return }
                        let fraction = clamp(value.location.x / geo.size.width)
                        dragFraction = nil
                        onSeek(fraction * duration)
                    }
            )
            .sensoryFeedback(.selection, trigger: dragFraction == nil)
        }
        .frame(height: height)
        .accessibilityElement()
        .accessibilityLabel("Wellenform und Abspielposition")
        .accessibilityAdjustableAction { direction in
            let step = 10.0
            onSeek(currentTime() + (direction == .increment ? step : -step))
        }
    }

    private func clamp(_ x: Double) -> Double { max(0, min(1, x)) }

    /// Aktuelle Position 0...1 (beim Wischen die Fingerposition).
    private var currentProgress: Double {
        dragFraction ?? (duration > 0 ? min(1, currentTime() / duration) : 0)
    }

    // MARK: Zeichnen

    private func draw(in context: inout GraphicsContext, size: CGSize, progress: Double) {
        guard let wf = waveform, !wf.peaks.isEmpty else { return }
        let count = wf.peaks.count
        let barStep: CGFloat = 2
        let barWidth: CGFloat = 1.6
        let columns = max(1, Int(size.width / barStep))
        let mid = size.height / 2
        let maxHeight = mid - 12
        let hasBands = wf.low != nil && wf.mid != nil && wf.high != nil

        // Pfade je Ebene, getrennt nach gespielt / noch nicht gespielt
        var outline = (played: Path(), rest: Path())
        var lowPath = (played: Path(), rest: Path())
        var midPath = (played: Path(), rest: Path())
        var highPath = (played: Path(), rest: Path())
        var clipMarks = Path()

        func maxIn(_ a: [Float], _ r: Range<Int>) -> CGFloat { CGFloat(a[r].max() ?? 0) }
        func bar(_ x: CGFloat, _ h: CGFloat) -> CGRect {
            let hh = max(0.5, min(h, maxHeight))
            return CGRect(x: x, y: mid - hh, width: barWidth, height: hh * 2)
        }

        for col in 0..<columns {
            let f0 = Double(col) / Double(columns)
            let f1 = Double(col + 1) / Double(columns)
            let b0 = min(count - 1, Int(f0 * Double(count)))
            let b1 = min(count, max(b0 + 1, Int(f1 * Double(count))))
            let range = b0..<b1
            let x = CGFloat(col) * barStep
            let played = f0 < progress
            let peak = maxIn(wf.peaks, range)

            // Hüllkurve: Spitzenpegel, dezent
            if played { outline.played.addRect(bar(x, peak * maxHeight)) }
            else { outline.rest.addRect(bar(x, peak * maxHeight)) }

            if hasBands, let low = wf.low, let midBand = wf.mid, let high = wf.high {
                // RMS je Band, angehoben, damit die Bänder gut sichtbar sind (begrenzt auf die Spitze)
                // Gleichmäßige Verstärkung, Höhen nur leicht angehoben: zeigt die echten Verhältnisse
                let l = min(peak, maxIn(low, range) * 2.2) * maxHeight
                let m = min(peak, maxIn(midBand, range) * 2.2) * maxHeight
                let h = min(peak, maxIn(high, range) * 2.8) * maxHeight
                if played {
                    lowPath.played.addRect(bar(x, l)); midPath.played.addRect(bar(x, m)); highPath.played.addRect(bar(x, h))
                } else {
                    lowPath.rest.addRect(bar(x, l)); midPath.rest.addRect(bar(x, m)); highPath.rest.addRect(bar(x, h))
                }
            } else {
                let r = min(peak, maxIn(wf.rms, range) * 1.4) * maxHeight
                if played { lowPath.played.addRect(bar(x, r)) } else { lowPath.rest.addRect(bar(x, r)) }
            }

            if peak >= 0.999 {
                clipMarks.addRect(CGRect(x: x, y: 2, width: barWidth, height: 5))
                clipMarks.addRect(CGRect(x: x, y: size.height - 7, width: barWidth, height: 5))
            }
        }

        // Noch nicht gespielt: gedämpft. Gespielt: volle Farben.
        context.fill(outline.rest, with: .color(Theme.text.opacity(0.10)))
        context.fill(lowPath.rest, with: .color(palette.bass.opacity(0.5)))
        context.fill(midPath.rest, with: .color(palette.mid.opacity(0.42)))
        context.fill(highPath.rest, with: .color(palette.high.opacity(0.42)))

        context.fill(outline.played, with: .color(Theme.text.opacity(0.18)))
        context.fill(lowPath.played, with: .color(palette.bass))
        context.fill(midPath.played, with: .color(palette.mid))
        context.fill(highPath.played, with: .color(palette.high))

        context.fill(clipMarks, with: .color(Theme.danger))

        // Mittellinie
        var line = Path()
        line.move(to: CGPoint(x: 0, y: mid))
        line.addLine(to: CGPoint(x: size.width, y: mid))
        context.stroke(line, with: .color(Theme.text.opacity(0.08)), lineWidth: 1)

    }

    /// LUFS-Verlauf, Gesamt- und Zielwert sowie True-Peak-Markierungen.
    private func drawLoudness(_ loudness: LoudnessResult, in context: inout GraphicsContext, size: CGSize) {
        let points = loudness.shortTerm
        guard points.count > 1 else { return }

        // Skala: -30 LUFS unten, 0 LUFS oben (mit etwas Rand)
        let top: CGFloat = 14, bottom = size.height - 14
        func y(_ lufs: Double) -> CGFloat {
            let clamped = max(-30, min(0, lufs))
            return bottom - CGFloat((clamped + 30) / 30) * (bottom - top)
        }

        // Zielwert: gepunktete Linie
        var targetLine = Path()
        targetLine.move(to: CGPoint(x: 0, y: y(target)))
        targetLine.addLine(to: CGPoint(x: size.width, y: y(target)))
        context.stroke(targetLine, with: .color(Theme.text.opacity(0.35)),
                       style: StrokeStyle(lineWidth: 1, dash: [2, 4]))

        // Gesamtlautheit: gestrichelte Linie
        var intLine = Path()
        intLine.move(to: CGPoint(x: 0, y: y(loudness.integratedLUFS)))
        intLine.addLine(to: CGPoint(x: size.width, y: y(loudness.integratedLUFS)))
        context.stroke(intLine, with: .color(palette.curve.opacity(0.7)),
                       style: StrokeStyle(lineWidth: 1, dash: [6, 4]))

        // Short-Term-Verlauf
        var curve = Path()
        for (i, value) in points.enumerated() {
            let x = CGFloat(i) / CGFloat(points.count - 1) * size.width
            let p = CGPoint(x: x, y: y(Double(value)))
            if i == 0 { curve.move(to: p) } else { curve.addLine(to: p) }
        }
        context.stroke(curve, with: .color(palette.curve.opacity(0.35)), lineWidth: 4)
        context.stroke(curve, with: .color(palette.curve), lineWidth: 1.5)

        // True Peak je Abschnitt: orange über -1 dBTP, rot über 0 dBTP
        let peaks = loudness.peaks
        if !peaks.isEmpty {
            var warn = Path(), over = Path()
            let w = max(2, size.width / CGFloat(peaks.count))
            for (i, p) in peaks.enumerated() where p > -1 {
                let x = CGFloat(i) / CGFloat(peaks.count) * size.width
                let rect = CGRect(x: x, y: 0, width: w, height: 3)
                if p > 0 { over.addRect(rect) } else { warn.addRect(rect) }
            }
            context.fill(warn, with: .color(Theme.neonOrange))
            context.fill(over, with: .color(Theme.danger))
        }

        // Beschriftung rechts oben, mit dunklem Hintergrund, damit sie auf der Kurve lesbar bleibt
        let label = String(format: "%.1f LUFS", loudness.integratedLUFS).replacingOccurrences(of: ".", with: ",")
        let resolved = context.resolve(
            Text(label)
                .font(.system(size: 10, weight: .semibold).monospacedDigit())
                .foregroundStyle(palette.curve)
        )
        let textSize = resolved.measure(in: size)
        let labelY = y(loudness.integratedLUFS)
        // Über der gestrichelten Linie, falls oben Platz ist, sonst darunter
        let centerY = labelY - 10 > top ? labelY - 10 : labelY + 10
        let box = CGRect(x: size.width - textSize.width - 18, y: centerY - textSize.height / 2 - 3,
                         width: textSize.width + 10, height: textSize.height + 6)
        context.fill(Path(roundedRect: box, cornerRadius: 5), with: .color(Theme.background.opacity(0.85)))
        context.draw(resolved, at: CGPoint(x: box.midX, y: box.midY), anchor: .center)
    }
}
