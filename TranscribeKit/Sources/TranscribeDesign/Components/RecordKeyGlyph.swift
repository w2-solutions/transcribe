#if os(macOS)
import AppKit
import SwiftUI

/// The Mac toolbar's record control label: the record key drawn small and still (a 20 pt key: 18 pt core in the
/// icon's light or dark ground, 1.5 pt record-red ring, prism bars for a 9 pt tallest bar), followed by the current
/// source's SF Symbol at 13 pt in
/// `secondary`, 4 pt after it. Rendered once with `ImageRenderer` and cached per (symbol, scale, colour scheme): a
/// toolbar menu label must never hold a live `Canvas` or `TimelineView`.
public enum RecordKeyGlyph {
    /// - Parameters:
    ///   - symbol: the source glyph ("waveform.and.mic", "mic", "speaker.wave.2"), or nil for the key alone.
    ///   - scale: the backing scale (the window's `displayScale`).
    /// The colour scheme is the app's current effective appearance; call again when it changes (the toolbar label
    /// reads `colorScheme`, so it does).
    @MainActor public static func image(source symbol: String?, scale: CGFloat) -> NSImage {
        let dark = NSApp?.effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
        return image(source: symbol, scale: scale, colorScheme: dark ? .dark : .light)
    }

    @MainActor static func image(source symbol: String?, scale: CGFloat, colorScheme: ColorScheme) -> NSImage {
        let key = CacheKey(symbol: symbol, scale: scale, dark: colorScheme == .dark)
        if let cached = cache[key] { return cached }
        let renderer = ImageRenderer(content: GlyphView(symbol: symbol)
            .environment(\.colorScheme, colorScheme))
        renderer.scale = Swift.max(1, scale)
        renderer.isOpaque = false
        let appearance = NSAppearance(named: colorScheme == .dark ? .darkAqua : .aqua) ?? NSAppearance.currentDrawing()
        var rendered: NSImage?
        // The design colours are dynamic NSColors; draw under the scheme's appearance so they resolve to it.
        appearance.performAsCurrentDrawingAppearance { rendered = renderer.nsImage }
        let image = rendered ?? NSImage(size: NSSize(width: 20, height: 20))
        image.isTemplate = false
        image.accessibilityDescription = "Record"
        cache[key] = image
        return image
    }

    private struct CacheKey: Hashable {
        let symbol: String?
        let scale: CGFloat
        let dark: Bool
    }

    @MainActor private static var cache: [CacheKey: NSImage] = [:]
}

/// The glyph's drawing: the key at rest, exactly the hero key's parts at 20 pt.
struct GlyphView: View {
    let symbol: String?

    var body: some View {
        HStack(spacing: 4) {
            RecordKeyGlyphKey()
            if let symbol {
                Image(systemName: symbol)
                    .font(.system(size: 13, weight: .regular))
                    .foregroundStyle(DS.Colour.secondary)
            }
        }
        .frame(height: 20)
        .fixedSize()
    }
}

/// The record key at rest as a live (static) SwiftUI view, for the Mac toolbar's record control: the icon's ground as its core,
/// its seven prism bars and the record-red ring, at `diameter` (vector shapes scaled from the 20 pt glyph). Drawn by
/// SwiftUI in a custom toolbar view, never as a toolbar image, so it keeps its colours while the window is inactive.
public struct RecordKeyMark: View {
    let diameter: CGFloat

    public init(diameter: CGFloat = 24) { self.diameter = diameter }

    public var body: some View {
        RecordKeyGlyphKey()
            .scaleEffect(diameter / RecordKeyGeometry.glyph.hit)
            .frame(width: diameter, height: diameter)
            .accessibilityHidden(true)
    }
}

/// The 20 pt key: core, ring and resting prism bars. The core is the key's lens ground for the colour scheme, opaque
/// here (a rendered image has no glass under it).
struct RecordKeyGlyphKey: View {
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        let m = RecordKeyGeometry.glyph
        let half = m.restingTallest / 2 / m.core
        ZStack {
            Circle()
                .fill(RecordKeyLens.ground(dark: colorScheme == .dark, diameter: m.core))
                .frame(width: m.core, height: m.core)
            BarsShape(heights: BarHeights(m.restingHeights), layout: m.layout, scale: 0)
                .fill(LinearGradient(gradient: RecordKeyGeometry.prismGradient,
                                     startPoint: UnitPoint(x: 0.5, y: 0.5 - half),
                                     endPoint: UnitPoint(x: 0.5, y: 0.5 + half)))
                .frame(width: m.core, height: m.core)
            Circle()
                .strokeBorder(DS.Colour.record, lineWidth: m.ringWidth)
                .frame(width: m.ring, height: m.ring)
        }
        .frame(width: m.hit, height: m.hit)
    }
}
#endif
