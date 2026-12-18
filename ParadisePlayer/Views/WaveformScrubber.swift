import SwiftUI

/// Große Wellenform zum Wisch-Skippen.
///
/// Gesamtansicht (1×): Antippen springt an die Stelle, Wischen spult hörbar mit.
/// Zoom (2 Finger aufziehen, bis 16×): Der Abspielstrich steht in der Mitte, die Wellenform
/// läuft beim Abspielen darunter durch. Wischen schiebt den Track wie ein Jog-Wheel.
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
    /// Peak-Markierungen am Rand (True Peak oben, Übersteuerung oben/unten) ein- oder ausblenden.
    var showPeaks = true
    /// Automatisch erkannte Abschnitte, als Marker eingezeichnet.
    var cuePoints: [CuePoint] = []
    /// Cue-Pads A–H als farbige Fähnchen oben in der Wellenform.
    var hotCues: [HotCueMarker] = []
    /// Hochaufgelöste Wellenform für den Zoom (optional, sonst wird die Übersicht vergrößert).
    var detail: DetailWaveform? = nil
    /// Takt- und Schlagstriche, nur im Zoom sichtbar.
    var beatGrid: BeatGrid? = nil

    var height: CGFloat = 180

    static let maxZoom: CGFloat = 32

    // Gesamtansicht: Fingerposition beim Wischen (0...1)
    @State private var dragFraction: Double?
    // Zoom: Zeitpunkt beim Wischen bzw. Startzeit des Wischens
    @State private var scrubTime: Double?
    @State private var scrubStartTime: Double?
    @State private var lastLiveSeek = Date.distantPast

    /// Zoomstufe liegt im AppModel, damit auch Tasten (+/−) und Knöpfe sie ändern können.
    @Binding var zoom: CGFloat
    @GestureState private var pinch: CGFloat = 1
    @State private var lastPinchEnd = Date.distantPast

    private var effectiveZoom: CGFloat { min(Self.maxZoom, max(1, zoom * pinch)) }
    private var isZoomed: Bool { effectiveZoom > 1.05 }

    var body: some View {
        // Farbschema lesen, damit die Canvas-Zeichnungen beim Wechsel neu gezeichnet werden
        let _ = ThemeState.shared.theme
        GeometryReader { geo in
            ZStack(alignment: .leading) {
                RoundedRectangle(cornerRadius: Theme.radiusCard, style: .continuous)
                    .fill(Theme.surface)

                if isZoomed {
                    zoomedContent(width: geo.size.width)
                } else {
                    overviewContent(width: geo.size.width)
                }

                // Zeit-Blase beim Wischen
                if let bubble = bubbleTime {
                    Text(TimeFormat.string(bubble))
                        .font(.callout.monospacedDigit().weight(.semibold))
                        .foregroundStyle(Theme.background)
                        .padding(.horizontal, 10).padding(.vertical, 4)
                        .background(Capsule().fill(Theme.text))
                        .position(x: bubbleX(width: geo.size.width), y: 24)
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
            .overlay(alignment: .topLeading) {
                if isZoomed {
                    Button {
                        withAnimation(.easeOut(duration: 0.2)) { zoom = 1 }
                    } label: {
                        Text("\(Int(effectiveZoom.rounded()))× · 1×")
                            .font(.caption2.monospacedDigit().weight(.bold))
                            .foregroundStyle(Theme.text)
                            .padding(.horizontal, 8).padding(.vertical, 4)
                            .background(Capsule().fill(Theme.background.opacity(0.85)))
                            .overlay(Capsule().strokeBorder(Theme.border, lineWidth: 1))
                    }
                    .buttonStyle(.plain)
                    .padding(.leading, 10).padding(.top, 14)
                    .accessibilityLabel(tr("Zoom zurücksetzen", "Reset zoom"))
                }
            }
            .contentShape(Rectangle())
            .gesture(dragGesture(width: geo.size.width))
            .simultaneousGesture(pinchGesture)
            .sensoryFeedback(.selection, trigger: dragFraction == nil && scrubTime == nil)
        }
        .frame(height: height)
        .accessibilityElement(children: .contain)
        .accessibilityLabel(tr("Wellenform und Abspielposition", "Waveform and playback position"))
        .accessibilityAdjustableAction { direction in
            onSeek(currentTime() + (direction == .increment ? 10 : -10))
        }
    }

    // MARK: Gesamtansicht

    /// Wellenform wird nur gezeichnet, wenn sich Track, Größe oder Farben ändern.
    /// Pro Bild bewegt sich nur die Maske für den gespielten Teil und der Abspielstrich.
    @ViewBuilder
    private func overviewContent(width: CGFloat) -> some View {
        Group {
            Canvas { context, size in draw(in: &context, size: size, progress: 0, start: 0, end: 1) }

            Canvas { context, size in draw(in: &context, size: size, progress: 2, start: 0, end: 1) }
                .mask(alignment: .leading) {
                    TimelineView(.animation(minimumInterval: 1.0 / 30)) { _ in
                        Rectangle().frame(width: max(0, overviewProgress * width))
                    }
                }

            if showLoudness, let loudness {
                Canvas { context, size in drawLoudness(loudness, in: &context, size: size, start: 0, end: 1) }
            }
            if !cuePoints.isEmpty, duration > 0 {
                Canvas { context, size in drawCues(in: &context, size: size, start: 0, end: 1) }
            }
            if !hotCues.isEmpty, duration > 0 {
                Canvas { context, size in drawHotCues(in: &context, size: size, start: 0, end: 1) }
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: Theme.radiusCard, style: .continuous))

        TimelineView(.animation(minimumInterval: 1.0 / 30)) { _ in
            playhead
                .offset(x: max(0, min(width - 3, overviewProgress * width - 1.5)))
                .opacity(duration > 0 ? 1 : 0)
        }
    }

    // MARK: Zoom

    /// Ausschnitt um die aktuelle Position, wird bei jedem Bild neu gezeichnet (nur der sichtbare Teil).
    @ViewBuilder
    private func zoomedContent(width: CGFloat) -> some View {
        TimelineView(.animation(minimumInterval: 1.0 / 60)) { _ in
            let window = zoomWindow
            Canvas { context, size in
                if let detail, detail.count > 1 {
                    drawDetail(detail, in: &context, size: size, progress: window.center, start: window.start, end: window.end)
                } else {
                    draw(in: &context, size: size, progress: window.center, start: window.start, end: window.end)
                }
                if let beatGrid {
                    drawGrid(beatGrid, in: &context, size: size, start: window.start, end: window.end)
                }
                if showLoudness, let loudness {
                    drawLoudness(loudness, in: &context, size: size, start: window.start, end: window.end)
                }
                if !cuePoints.isEmpty, duration > 0 {
                    drawCues(in: &context, size: size, start: window.start, end: window.end)
                }
                if !hotCues.isEmpty, duration > 0 {
                    drawHotCues(in: &context, size: size, start: window.start, end: window.end)
                }
                drawOverviewStrip(in: &context, size: size, window: window)
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: Theme.radiusCard, style: .continuous))

        // Abspielstrich fest in der Mitte
        playhead
            .offset(x: width / 2 - 1.5)
            .opacity(duration > 0 ? 1 : 0)
    }

    /// Sichtbarer Ausschnitt als Anteile des Tracks (0...1), Mitte = aktuelle Position.
    private var zoomWindow: (start: Double, end: Double, center: Double) {
        guard duration > 0 else { return (0, 1, 0) }
        let center = min(1, max(0, (scrubTime ?? currentTime()) / duration))
        let span = 1 / Double(effectiveZoom)
        return (center - span / 2, center + span / 2, center)
    }

    /// Kleine Übersicht oben: Lage des Ausschnitts im ganzen Track.
    private func drawOverviewStrip(in context: inout GraphicsContext, size: CGSize, window: (start: Double, end: Double, center: Double)) {
        let inset: CGFloat = 70, y: CGFloat = 8, h: CGFloat = 4
        let w = size.width - inset - 14
        let track = CGRect(x: inset, y: y, width: w, height: h)
        context.fill(Path(roundedRect: track, cornerRadius: 2), with: .color(Theme.text.opacity(0.15)))
        let x0 = inset + CGFloat(max(0, window.start)) * w
        let x1 = inset + CGFloat(min(1, window.end)) * w
        context.fill(Path(roundedRect: CGRect(x: x0, y: y, width: max(3, x1 - x0), height: h), cornerRadius: 2),
                     with: .color(Theme.text.opacity(0.6)))
        let px = inset + CGFloat(window.center) * w
        context.fill(Path(CGRect(x: px - 1, y: y - 2, width: 2, height: h + 4)), with: .color(Theme.neonPink))
    }

    // MARK: Gemeinsame Elemente

    private var playhead: some View {
        Capsule()
            .fill(Theme.text)
            .frame(width: 3)
            .padding(.vertical, 8)
            .shadow(color: Theme.neonPink.opacity(0.8), radius: 6)
    }

    private func clamp(_ x: Double) -> Double { max(0, min(1, x)) }

    /// Aktuelle Position 0...1 in der Gesamtansicht (beim Wischen die Fingerposition).
    private var overviewProgress: Double {
        dragFraction ?? (duration > 0 ? min(1, currentTime() / duration) : 0)
    }

    private var bubbleTime: Double? {
        if let dragFraction { return dragFraction * duration }
        return scrubTime
    }

    private func bubbleX(width: CGFloat) -> CGFloat {
        if let dragFraction { return max(36, min(width - 36, dragFraction * width)) }
        return width / 2
    }

    // MARK: Gesten

    private var pinchGesture: some Gesture {
        MagnifyGesture()
            .updating($pinch) { value, state, _ in
                state = value.magnification
            }
            .onEnded { value in
                let newZoom = min(Self.maxZoom, max(1, zoom * value.magnification))
                zoom = newZoom < 1.15 ? 1 : newZoom
                lastPinchEnd = Date()
                // Eventuelles Wischen während des Zoomens verwerfen
                dragFraction = nil
                scrubTime = nil
                scrubStartTime = nil
            }
    }

    private func dragGesture(width: CGFloat) -> some Gesture {
        DragGesture(minimumDistance: 0)
            .onChanged { value in
                guard duration > 0, pinch == 1 else { return }
                if isZoomed {
                    // Jog: Wellenform unter dem Finger verschieben
                    let start = scrubStartTime ?? currentTime()
                    scrubStartTime = start
                    let windowSeconds = duration / Double(effectiveZoom)
                    let t = start - Double(value.translation.width / width) * windowSeconds
                    scrubTime = min(duration, max(0, t))
                } else {
                    dragFraction = clamp(value.location.x / width)
                }
                if Date().timeIntervalSince(lastLiveSeek) > 0.12 {
                    lastLiveSeek = Date()
                    if let target = scrubTime ?? dragFraction.map({ $0 * duration }) { onSeek(target) }
                }
            }
            .onEnded { value in
                defer {
                    dragFraction = nil
                    scrubTime = nil
                    scrubStartTime = nil
                }
                // Nach einem Zoom-Griff nicht springen
                guard duration > 0, Date().timeIntervalSince(lastPinchEnd) > 0.3, pinch == 1 else { return }
                let isTap = abs(value.translation.width) < 8

                // Getippte Zeit je nach Ansicht
                let tappedTime: Double
                let windowStart: Double, span: Double
                if isZoomed {
                    let window = zoomWindow
                    windowStart = window.start
                    span = window.end - window.start
                    if !isTap {
                        onSeek(scrubTime ?? currentTime())
                        return
                    }
                    tappedTime = (windowStart + Double(value.location.x / width) * span) * duration
                } else {
                    windowStart = 0
                    span = 1
                    tappedTime = clamp(value.location.x / width) * duration
                    if !isTap {
                        onSeek(tappedTime)
                        return
                    }
                }

                // Beim Antippen nahe an einem Marker (ca. 14 Punkte) genau auf den Marker springen
                func x(_ time: Double) -> Double { (time / duration - windowStart) / span * Double(width) }
                let tapX = Double(value.location.x)
                if let cue = cuePoints.min(by: { abs(x($0.time) - tapX) < abs(x($1.time) - tapX) }),
                   abs(x(cue.time) - tapX) < 14 {
                    onSeek(cue.time)
                } else {
                    onSeek(min(duration, max(0, tappedTime)))
                }
            }
    }

    // MARK: Zeichnen

    /// Zeichnet den Ausschnitt `start...end` (Anteile 0...1) des Tracks.
    /// `progress`: alles links davon in vollen Farben (gespielt), rechts gedämpft.
    private func draw(in context: inout GraphicsContext, size: CGSize, progress: Double, start: Double, end: Double) {
        guard let wf = waveform, !wf.peaks.isEmpty else { return }
        let count = wf.peaks.count
        let span = max(0.0001, end - start)
        let barStep: CGFloat = 2
        let columns = max(1, Int(size.width / barStep))
        let mid = size.height / 2
        let maxHeight = mid - 12
        let hasBands = wf.low != nil && wf.mid != nil && wf.high != nil

        var outline = (played: Path(), rest: Path())
        var lowPath = (played: Path(), rest: Path())
        var midPath = (played: Path(), rest: Path())
        var highPath = (played: Path(), rest: Path())
        var clipMarks = Path()

        func maxIn(_ a: [Float], _ r: Range<Int>) -> CGFloat { CGFloat(a[r].max() ?? 0) }
        // Balken gehören fest zu Abschnitten des Tracks (Gruppen von Messpunkten) und werden
        // anhand ihrer Zeit positioniert. So gleitet die Wellenform beim Abspielen stufenlos,
        // statt in einem festen Bildschirmraster zu flimmern.
        let visibleBuckets = span * Double(count)
        let groupSize = max(1, Int((visibleBuckets / Double(columns)).rounded(.up)))
        let groupWidth = CGFloat(Double(groupSize) / visibleBuckets) * size.width
        let barWidth = max(1, groupWidth * 0.8)
        let firstGroup = max(0, Int(floor(start * Double(count) / Double(groupSize))))
        let lastGroup = min((count - 1) / groupSize, Int(ceil(end * Double(count) / Double(groupSize))))

        func bar(_ x: CGFloat, _ h: CGFloat) -> CGRect {
            let hh = max(0.5, min(h, maxHeight))
            return CGRect(x: x, y: mid - hh, width: barWidth, height: hh * 2)
        }

        if firstGroup <= lastGroup {
            for g in firstGroup...lastGroup {
                let b0 = g * groupSize
                let b1 = min(count, b0 + groupSize)
                guard b0 < b1 else { continue }
                let range = b0..<b1
                let f0 = Double(b0) / Double(count)
                let x = CGFloat((f0 - start) / span) * size.width
                guard x > -groupWidth, x < size.width else { continue }
                let played = f0 < progress
                let peak = maxIn(wf.peaks, range)

                if played { outline.played.addRect(bar(x, peak * maxHeight)) }
                else { outline.rest.addRect(bar(x, peak * maxHeight)) }

                if hasBands, let low = wf.low, let midBand = wf.mid, let high = wf.high {
                    // Bass etwas zurückgenommen, damit er bei laut gemasterten Tracks nicht die ganze Höhe füllt
                    let l = min(peak, maxIn(low, range) * Self.bassGain) * maxHeight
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
        }

        context.fill(outline.rest, with: .color(Theme.text.opacity(0.10)))
        context.fill(lowPath.rest, with: .color(palette.bass.opacity(0.5)))
        context.fill(midPath.rest, with: .color(palette.mid.opacity(0.42)))
        context.fill(highPath.rest, with: .color(palette.high.opacity(0.42)))

        context.fill(outline.played, with: .color(Theme.text.opacity(0.18)))
        context.fill(lowPath.played, with: .color(palette.bass))
        context.fill(midPath.played, with: .color(palette.mid))
        context.fill(highPath.played, with: .color(palette.high))

        if showPeaks { context.fill(clipMarks, with: .color(Theme.danger)) }

        var line = Path()
        line.move(to: CGPoint(x: 0, y: mid))
        line.addLine(to: CGPoint(x: size.width, y: mid))
        context.stroke(line, with: .color(Theme.text.opacity(0.08)), lineWidth: 1)
    }

    /// Detailansicht im Zoom: glatte Flächen je Frequenzband aus der hochaufgelösten Wellenform.
    /// Punkte werden fest an ihre Zeit im Track gebunden, damit die Fläche beim Abspielen gleitet.
    private func drawDetail(_ detail: DetailWaveform, in context: inout GraphicsContext, size: CGSize,
                            progress: Double, start: Double, end: Double) {
        guard duration > 0 else { return }
        let rate = DetailWaveform.pointsPerSecond
        let startSec = start * duration, endSec = end * duration
        let spanSec = max(0.001, endSec - startSec)
        let mid = size.height / 2
        let maxHeight = mid - 12

        // Höchstens etwa ein Punkt pro Bildschirmpunkt; Gruppen fest an Track-Positionen ausgerichtet
        let visible = spanSec * rate
        let stride = max(1, Int((visible / Double(size.width)).rounded(.up)))
        let firstGroup = max(0, Int(floor(startSec * rate / Double(stride))) - 1)
        let lastGroup = min((detail.count - 1) / stride, Int(ceil(endSec * rate / Double(stride))) + 1)
        guard firstGroup < lastGroup else { return }

        var xs: [CGFloat] = []
        var peak: [CGFloat] = [], low: [CGFloat] = [], midBand: [CGFloat] = [], high: [CGFloat] = []
        var clipMarks = Path()
        func maxIn(_ a: [UInt8], _ r: Range<Int>) -> CGFloat { CGFloat(a[r].max() ?? 0) / 255 }

        for g in firstGroup...lastGroup {
            let i0 = g * stride
            let i1 = min(detail.count, i0 + stride)
            guard i0 < i1 else { continue }
            let r = i0..<i1
            let t = (Double(i0) + Double(i1 - i0) / 2) / rate
            let x = CGFloat((t - startSec) / spanSec) * size.width
            let p = maxIn(detail.peaks, r)
            xs.append(x)
            peak.append(p * maxHeight)
            // Gleiche Gewichtung wie in der Übersicht, begrenzt auf die Spitze
            low.append(min(p, maxIn(detail.low, r) * Self.bassGain) * maxHeight)
            midBand.append(min(p, maxIn(detail.mid, r) * 2.2) * maxHeight)
            high.append(min(p, maxIn(detail.high, r) * 2.8) * maxHeight)
            if p >= 0.996 {
                clipMarks.addRect(CGRect(x: x - 1, y: 2, width: 2, height: 5))
                clipMarks.addRect(CGRect(x: x - 1, y: size.height - 7, width: 2, height: 5))
            }
        }
        guard xs.count > 1 else { return }

        /// Spiegelsymmetrische Fläche um die Mittellinie
        func area(_ h: [CGFloat]) -> Path {
            var path = Path()
            path.move(to: CGPoint(x: xs[0], y: mid - h[0]))
            for k in 1..<xs.count { path.addLine(to: CGPoint(x: xs[k], y: mid - h[k])) }
            for k in Swift.stride(from: xs.count - 1, through: 0, by: -1) {
                path.addLine(to: CGPoint(x: xs[k], y: mid + h[k]))
            }
            path.closeSubpath()
            return path
        }
        let outline = area(peak), lowArea = area(low), midArea = area(midBand), highArea = area(high)

        // Links vom Abspielpunkt volle Farben, rechts gedämpft
        let splitX = CGFloat((progress * duration - startSec) / spanSec) * size.width
        let playedRect = CGRect(x: 0, y: 0, width: max(0, splitX), height: size.height)
        let restRect = CGRect(x: max(0, splitX), y: 0, width: max(0, size.width - splitX), height: size.height)

        context.drawLayer { ctx in
            ctx.clip(to: Path(restRect))
            ctx.fill(outline, with: .color(Theme.text.opacity(0.10)))
            ctx.fill(lowArea, with: .color(palette.bass.opacity(0.5)))
            ctx.fill(midArea, with: .color(palette.mid.opacity(0.42)))
            ctx.fill(highArea, with: .color(palette.high.opacity(0.42)))
        }
        context.drawLayer { ctx in
            ctx.clip(to: Path(playedRect))
            ctx.fill(outline, with: .color(Theme.text.opacity(0.18)))
            ctx.fill(lowArea, with: .color(palette.bass))
            ctx.fill(midArea, with: .color(palette.mid))
            ctx.fill(highArea, with: .color(palette.high))
        }
        if showPeaks { context.fill(clipMarks, with: .color(Theme.danger)) }

        var line = Path()
        line.move(to: CGPoint(x: 0, y: mid))
        line.addLine(to: CGPoint(x: size.width, y: mid))
        context.stroke(line, with: .color(Theme.text.opacity(0.08)), lineWidth: 1)
    }

    /// LUFS-Verlauf, Gesamt- und Zielwert sowie True-Peak-Markierungen im Ausschnitt.
    private func drawLoudness(_ loudness: LoudnessResult, in context: inout GraphicsContext, size: CGSize, start: Double, end: Double) {
        let points = loudness.shortTerm
        guard points.count > 1 else { return }
        let span = max(0.0001, end - start)
        func xFor(_ fraction: Double) -> CGFloat { CGFloat((fraction - start) / span) * size.width }

        // Skala: -30 LUFS unten, 0 LUFS oben (mit etwas Rand)
        let top: CGFloat = 14, bottom = size.height - 14
        func y(_ lufs: Double) -> CGFloat {
            let clamped = max(-30, min(0, lufs))
            return bottom - CGFloat((clamped + 30) / 30) * (bottom - top)
        }

        var targetLine = Path()
        targetLine.move(to: CGPoint(x: 0, y: y(target)))
        targetLine.addLine(to: CGPoint(x: size.width, y: y(target)))
        context.stroke(targetLine, with: .color(Theme.text.opacity(0.35)), style: StrokeStyle(lineWidth: 1, dash: [2, 4]))

        var intLine = Path()
        intLine.move(to: CGPoint(x: 0, y: y(loudness.integratedLUFS)))
        intLine.addLine(to: CGPoint(x: size.width, y: y(loudness.integratedLUFS)))
        context.stroke(intLine, with: .color(palette.curve.opacity(0.7)), style: StrokeStyle(lineWidth: 1, dash: [6, 4]))

        // Short-Term-Verlauf, nur der sichtbare Teil (plus je ein Punkt Rand)
        let last = points.count - 1
        let i0 = max(0, Int(start * Double(last)) - 1)
        let i1 = min(last, Int((end * Double(last)).rounded(.up)) + 1)
        if i0 < i1 {
            var curve = Path()
            for i in i0...i1 {
                let p = CGPoint(x: xFor(Double(i) / Double(last)), y: y(Double(points[i])))
                if i == i0 { curve.move(to: p) } else { curve.addLine(to: p) }
            }
            context.stroke(curve, with: .color(palette.curve.opacity(0.35)), lineWidth: 4)
            context.stroke(curve, with: .color(palette.curve), lineWidth: 1.5)
        }

        // True Peak je Abschnitt: orange über -1 dBTP, rot über 0 dBTP
        let peaks = loudness.peaks
        if showPeaks, !peaks.isEmpty {
            var warn = Path(), over = Path()
            let w = max(2, size.width / CGFloat(Double(peaks.count) * span))
            for (i, p) in peaks.enumerated() where p > -1 {
                let x = xFor(Double(i) / Double(peaks.count))
                guard x > -w, x < size.width else { continue }
                let rect = CGRect(x: x, y: 0, width: w, height: 3)
                if p > 0 { over.addRect(rect) } else { warn.addRect(rect) }
            }
            context.fill(warn, with: .color(Theme.neonOrange))
            context.fill(over, with: .color(Theme.danger))
        }

        // Beschriftung rechts, mit dunklem Hintergrund, damit sie auf der Kurve lesbar bleibt
        let label = String(format: "%.1f LUFS", loudness.integratedLUFS).localizedDecimal
        let resolved = context.resolve(
            Text(label)
                .font(.system(size: 10, weight: .semibold).monospacedDigit())
                .foregroundStyle(palette.curve)
        )
        let textSize = resolved.measure(in: size)
        let labelY = y(loudness.integratedLUFS)
        let centerY = labelY - 10 > top ? labelY - 10 : labelY + 10
        let box = CGRect(x: size.width - textSize.width - 18, y: centerY - textSize.height / 2 - 3,
                         width: textSize.width + 10, height: textSize.height + 6)
        context.fill(Path(roundedRect: box, cornerRadius: 5), with: .color(Theme.background.opacity(0.85)))
        context.draw(resolved, at: CGPoint(x: box.midX, y: box.midY), anchor: .center)
    }

    /// Beatraster: Linien erscheinen erst, wenn sie weit genug auseinanderliegen, und blenden weich ein.
    /// Phrasen (16 Schläge) am deutlichsten, Takte mittel, einzelne Schläge ganz fein.
    private func drawGrid(_ grid: BeatGrid, in context: inout GraphicsContext, size: CGSize, start: Double, end: Double) {
        guard duration > 0, grid.period > 0 else { return }
        let t0 = start * duration
        let t1 = end * duration
        let pointsPerSecond = Double(size.width) / max(0.001, t1 - t0)
        let beatSpacing = grid.period * pointsPerSecond

        // Unter 5 Punkten Abstand unsichtbar, ab 14 Punkten voll da
        func fade(_ spacing: Double) -> Double { min(1, max(0, (spacing - 5) / 9)) }
        let beatAlpha = fade(beatSpacing) * 0.12
        let barAlpha = fade(beatSpacing * 4) * 0.24
        let phraseAlpha = fade(beatSpacing * 16) * 0.45
        guard phraseAlpha > 0.005 else { return }

        let step = beatAlpha > 0.005 ? 1 : (barAlpha > 0.005 ? 4 : 16)
        var k = Int(((max(0, t0) - grid.origin) / grid.period).rounded(.down))
        k -= ((k % step) + step) % step

        var beats = Path(), bars = Path(), phrases = Path()
        while true {
            let t = grid.time(ofBeat: k)
            if t > min(t1, duration) { break }
            if t >= 0 {
                let x = CGFloat((t - t0) * pointsPerSecond)
                let position = ((k % 16) + 16) % 16
                if position == 0 {
                    phrases.move(to: CGPoint(x: x, y: 0)); phrases.addLine(to: CGPoint(x: x, y: size.height))
                } else if position % 4 == 0 {
                    bars.move(to: CGPoint(x: x, y: 0)); bars.addLine(to: CGPoint(x: x, y: size.height))
                } else {
                    beats.move(to: CGPoint(x: x, y: 0)); beats.addLine(to: CGPoint(x: x, y: size.height))
                }
            }
            k += step
        }
        let color = Theme.text
        if beatAlpha > 0.005 { context.stroke(beats, with: .color(color.opacity(beatAlpha)), lineWidth: 1) }
        if barAlpha > 0.005 { context.stroke(bars, with: .color(color.opacity(barAlpha)), lineWidth: 1) }
        context.stroke(phrases, with: .color(color.opacity(phraseAlpha)), lineWidth: 1.5)
    }

    /// Senkrechte Linien mit Etikett für BEAT, BREAK, DROP und OUTRO im Ausschnitt.
    /// Verstärkung des Bassbands in der Darstellung (Mitten 2,2, Höhen 2,8).
    static let bassGain: CGFloat = 1.5

    /// Abschnitts-Marker mit Beschriftung unten. Liegen Beschriftungen zu dicht, weichen sie
    /// in eine zweite Reihe aus, dann auf Kürzel (BE, BR, DR, OU); passt gar nichts, bleibt nur die Linie.
    private func drawCues(in context: inout GraphicsContext, size: CGSize, start: Double, end: Double) {
        let span = max(0.0001, end - start)
        var rows: [[CGRect]] = [[], []]
        let sorted = cuePoints.sorted { $0.time < $1.time }
        for cue in sorted {
            let x = CGFloat((cue.time / duration - start) / span) * size.width
            guard x > -30, x < size.width + 30 else { continue }
            let color = Self.cueColor(cue.kind)

            var line = Path()
            line.move(to: CGPoint(x: x, y: 10))
            line.addLine(to: CGPoint(x: x, y: size.height - 24))
            context.stroke(line, with: .color(color.opacity(0.85)), style: StrokeStyle(lineWidth: 1.5, dash: [3, 3]))

            func resolved(_ label: String) -> GraphicsContext.ResolvedText {
                context.resolve(
                    Text(label)
                        .font(.system(size: 8, weight: .heavy))
                        .tracking(0.5)
                        .foregroundStyle(Theme.background)
                )
            }
            let full = resolved(cue.kind.label)
            let short = resolved(Self.shortLabel(cue.kind))

            func box(for text: GraphicsContext.ResolvedText, row: Int) -> CGRect {
                let ts = text.measure(in: size)
                let w = ts.width + 8, h = ts.height + 4
                let boxX = min(max(2, x - w / 2), size.width - w - 2)
                return CGRect(x: boxX, y: size.height - h - 8 - CGFloat(row) * (h + 3), width: w, height: h)
            }

            var placed: (CGRect, GraphicsContext.ResolvedText, Int)?
            search: for text in [full, short] {
                for row in 0..<rows.count {
                    let b = box(for: text, row: row)
                    let padded = b.insetBy(dx: -2, dy: 0)
                    if !rows[row].contains(where: { $0.intersects(padded) }) {
                        placed = (b, text, row)
                        break search
                    }
                }
            }
            guard let spot = placed else { continue }
            rows[spot.2].append(spot.0)
            context.fill(Path(roundedRect: spot.0, cornerRadius: spot.0.height / 2), with: .color(color))
            context.draw(spot.1, at: CGPoint(x: spot.0.midX, y: spot.0.midY), anchor: .center)
        }
    }

    static func shortLabel(_ kind: CuePoint.Kind) -> String {
        let label = kind.label
        switch label.count {
        case ...3: return label
        default: return String(label.prefix(2))
        }
    }

    /// Cue-Pads: dünne Linie in Pad-Farbe und Fähnchen mit Buchstabe am oberen Rand.
    /// Automatische Vorschläge etwas blasser und gestrichelt.
    private func drawHotCues(in context: inout GraphicsContext, size: CGSize, start: Double, end: Double) {
        let span = max(0.0001, end - start)
        for cue in hotCues {
            let x = CGFloat((cue.time / duration - start) / span) * size.width
            guard x > -20, x < size.width + 20 else { continue }
            let opacity = cue.isAuto ? 0.55 : 1

            var line = Path()
            line.move(to: CGPoint(x: x, y: 14))
            line.addLine(to: CGPoint(x: x, y: size.height))
            context.stroke(line, with: .color(cue.color.opacity(opacity * 0.9)),
                           style: StrokeStyle(lineWidth: 1.5, dash: cue.isAuto ? [2, 3] : []))

            let flag = CGRect(x: x, y: 2, width: 14, height: 13)
            context.fill(Path(roundedRect: flag, cornerRadius: 3), with: .color(cue.color.opacity(opacity)))
            let text = context.resolve(
                Text(cue.label)
                    .font(.system(size: 9, weight: .heavy))
                    .foregroundStyle(Color.black.opacity(0.8))
            )
            context.draw(text, at: CGPoint(x: flag.midX, y: flag.midY), anchor: .center)
        }
    }

    static func cueColor(_ kind: CuePoint.Kind) -> Color {
        switch kind {
        case .beatIn: Theme.text
        case .breakdown: Color(hex: 0x4FD1F5)
        case .drop: Theme.neonPink
        case .outro: Color(hex: 0xA9A396)
        }
    }
}
