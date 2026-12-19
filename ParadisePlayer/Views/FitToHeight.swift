import SwiftUI

/// Zeigt den Inhalt in voller Größe, solange er in die verfügbare Höhe passt.
/// Ist zu wenig Platz (z. B. Front-Bildschirm eines Klapp-Handys, iPad im Split View),
/// wird er stufenlos verkleinert, statt unten abgeschnitten zu werden.
/// Reicht auch die kleinste Stufe nicht, lässt sich der Rest scrollen.
struct FitToHeight<Content: View>: View {
    /// Kleiner als dieser Faktor wird nicht verkleinert (sonst wird es unbedienbar).
    var minScale: CGFloat = 0.6
    @ViewBuilder let content: () -> Content

    /// Natürliche Höhe des Inhalts (ohne Verkleinerung).
    @State private var naturalHeight: CGFloat = 0

    var body: some View {
        GeometryReader { geo in
            let available = geo.size.height
            let scale = naturalHeight > available && naturalHeight > 0
                ? max(minScale, available / naturalHeight)
                : 1
            // Passt der Inhalt auch verkleinert nicht (z. B. iPhone quer), wird der Rest scrollbar
            let scaledHeight = naturalHeight > 0 ? naturalHeight * scale : available
            let needsScroll = scaledHeight > available + 1

            let inner = content()
                .fixedSize(horizontal: false, vertical: true)
                // Vor dem Verkleinern entsprechend breiter, damit es danach genau die Breite füllt
                .frame(width: geo.size.width / scale)
                .onGeometryChange(for: CGFloat.self) { proxy in
                    proxy.size.height
                } action: { height in
                    if abs(height - naturalHeight) > 0.5 { naturalHeight = height }
                }
                .scaleEffect(scale, anchor: .top)

            if needsScroll {
                ScrollView(.vertical) {
                    inner.frame(width: geo.size.width, height: scaledHeight, alignment: .top)
                }
                .scrollIndicators(.hidden)
            } else {
                inner.frame(width: geo.size.width, height: available, alignment: .top)
            }
        }
    }
}
