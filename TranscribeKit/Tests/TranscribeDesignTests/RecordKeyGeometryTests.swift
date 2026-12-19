import CoreGraphics
import Foundation
import Testing
@testable import TranscribeDesign

/// The record key is the app icon made pressable: its bars, rhythm and colours must stay the icon's
/// (`design/AppIcon.svg`), and the live meter must map levels the way 4.1.2 says.
@Suite struct RecordKeyGeometryTests {
    /// Reads the bars and their colours out of the committed icon, so a redrawn icon fails here until the key
    /// follows it.
    static func iconSVG() throws -> String {
        let root = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        return try String(contentsOf: root.appendingPathComponent("design/AppIcon.svg"), encoding: .utf8)
    }

    static func attributes(_ tag: String, in svg: String) -> [[String: String]] {
        let tagPattern = try! NSRegularExpression(pattern: "<\(tag)\\b([^>]*)/?>")
        let attrPattern = try! NSRegularExpression(pattern: "([a-zA-Z-]+)=\"([^\"]*)\"")
        let ns = svg as NSString
        return tagPattern.matches(in: svg, range: NSRange(location: 0, length: ns.length)).map { match in
            let body = ns.substring(with: match.range(at: 1))
            let bns = body as NSString
            var out: [String: String] = [:]
            for a in attrPattern.matches(in: body, range: NSRange(location: 0, length: bns.length)) {
                out[bns.substring(with: a.range(at: 1))] = bns.substring(with: a.range(at: 2))
            }
            return out
        }
    }

    @Test func barsMatchTheIcon() throws {
        let rects = Self.attributes("rect", in: try Self.iconSVG()).filter { $0["rx"] != nil }
        #expect(rects.count == RecordKeyGeometry.barCount)
        let heights = rects.compactMap { $0["height"].flatMap(Double.init) }.map { CGFloat($0) }
        #expect(heights == RecordKeyGeometry.iconHeights)
        let xs = rects.compactMap { $0["x"].flatMap(Double.init) }
        #expect(zip(xs.dropFirst(), xs).allSatisfy { CGFloat($0 - $1) == RecordKeyGeometry.iconBarPitch })
        #expect(rects.allSatisfy { $0["width"].flatMap(Double.init).map { CGFloat($0) } == RecordKeyGeometry.iconBarWidth })
        // The group is centred on the icon's middle both ways, so the key centres its bars too.
        #expect(xs.first! + xs.last! + Double(RecordKeyGeometry.iconBarWidth) == 1024)
        for r in rects {
            let y = Double(r["y"]!)!, h = Double(r["height"]!)!
            #expect(y + h / 2 == 512)
        }
        #expect(RecordKeyGeometry.iconTallest == RecordKeyGeometry.iconHeights.max())
    }

    @Test func ratiosAreTheIconHeightsOverTheTallest() {
        let expected: [CGFloat] = [150, 330, 640, 400, 560, 190].map { $0 / 640 }
        #expect(RecordKeyGeometry.iconRatios == expected)
        #expect(RecordKeyGeometry.iconRatios.max() == 1)
    }

    /// Each bar is one solid colour, left to right green, yellow, orange, red, purple, cyan, and the icon has no
    /// gradient on its bars (the logo of 2026-12-17).
    @Test func barColoursAreTheIcons() throws {
        let svg = try Self.iconSVG()
        let rects = Self.attributes("rect", in: svg).filter { $0["rx"] != nil }
        let iconColours = rects.compactMap { $0["fill"] }.map { UInt32($0.dropFirst(), radix: 16)! }
        #expect(iconColours == RecordKeyGeometry.barHex)
        #expect(RecordKeyGeometry.barHex == [0x2E9E5B, 0xFFC72C, 0xE07020, 0xC42A2F, 0x7E5BB8, 0x0094B8])
        #expect(!svg.contains("linearGradient"))
    }

    /// The key's fill gives every bar exactly one colour: two stops per bar, the change half way across each gap, so
    /// no bar (pixel-snapped by up to half a point) ever straddles a colour change.
    @Test func barColourStopsGiveEachBarOneColour() {
        for m in [RecordKeyGeometry.hero, RecordKeyGeometry.window, RecordKeyGeometry.compact, RecordKeyGeometry.glyph] {
            let layout = m.layout
            let stops = RecordKeyGeometry.barColourStops(layout: layout, width: m.core)
            #expect(stops.count == 2 * RecordKeyGeometry.barCount)
            #expect(stops.first?.location == 0 && stops.last?.location == 1)
            #expect(zip(stops.dropFirst(), stops).allSatisfy { $0.location >= $1.location })
            for (i, centre) in layout.centres.enumerated() {
                let from = stops[2 * i], to = stops[2 * i + 1]
                #expect(from.hex == RecordKeyGeometry.barHex[i] && to.hex == RecordKeyGeometry.barHex[i])
                let left = 0.5 + Double((centre - layout.barWidth / 2) / m.core)
                let right = 0.5 + Double((centre + layout.barWidth / 2) / m.core)
                #expect(from.location < left && right < to.location)
                if i > 0 {
                    // The change sits half way across the gap.
                    let gapMiddle = 0.5 + Double((centre - (layout.barWidth + layout.gap) / 2) / m.core)
                    #expect(abs(from.location - gapMiddle) < 0.0001)
                }
            }
        }
        #expect(RecordKeyGeometry.barColourStops(layout: RecordKeyGeometry.hero.layout, width: 0).isEmpty)
    }

    @Test func restingHeightsForA30PointTallestBar() {
        let heights = RecordKeyGeometry.restingHeights(tallest: 30)
        let spec: [CGFloat] = [7.0, 15.5, 30.0, 18.8, 26.3, 8.9]
        #expect(heights.count == 6)
        for (h, s) in zip(heights, spec) { #expect(abs(h - s) < 0.06) }
        #expect(RecordKeyGeometry.hero.restingHeights == RecordKeyGeometry.restingHeights(tallest: 34))
        #expect(RecordKeyGeometry.window.restingHeights.max() == 26)
    }

    @Test func barLayoutIsCentred() {
        let spec = RecordKeyGeometry.barLayout(width: 3.6, gap: 2.4)
        #expect(abs(spec.totalWidth - 33.6) < 0.0001)
        #expect(abs((spec.centres[1] - spec.centres[0]) - 6.0) < 0.0001)
        for layout in [spec, RecordKeyGeometry.hero.layout, RecordKeyGeometry.window.layout] {
            #expect(layout.centres.count == 6)
            // Six bars: the middle falls in the gap between the third and fourth.
            #expect(abs(layout.centres[2] + layout.centres[3]) < 0.0001)
            for i in 0..<6 { #expect(abs(layout.centres[i] + layout.centres[5 - i]) < 0.0001) }
            // The outer bars' edges are the group's edges.
            #expect(abs((layout.centres[5] + layout.barWidth / 2) - layout.totalWidth / 2) < 0.0001)
        }
    }

    /// The key's bars keep the icon's silhouette: width, gap and tallest bar in the icon's 62 : 42 : 640.
    @Test func keyBarsHaveTheIconsProportions() {
        for m in [RecordKeyGeometry.hero, RecordKeyGeometry.window] {
            #expect(abs(m.barWidth / m.restingTallest - 62.0 / 640) < 0.0001)
            #expect(abs(m.barGap / m.restingTallest - 42.0 / 640) < 0.0001)
            #expect(abs(m.layout.totalWidth / m.restingTallest - 582.0 / 640) < 0.0001)
            // The loudest live bar is as tall as the idle key's tallest bar.
            #expect(m.liveMax == m.restingTallest)
        }
    }

    @Test func liveHeightsTakeTheLastSixLevels() {
        let levels: [Float] = [1, 1, 1, 0, 0.25, 1, 0, 0.25, 0, 1]
        let heights = RecordKeyGeometry.liveHeights(levels: levels, min: 3, max: 34)
        #expect(heights.count == 6)
        // Last six: 0.25, 1, 0, 0.25, 0, 1 → sqrt → 0.5, 1, 0, 0.5, 0, 1.
        #expect(heights == [18.5, 34, 3, 18.5, 3, 34])
    }

    @Test func liveHeightsPadTheFrontWithSilence() {
        let heights = RecordKeyGeometry.liveHeights(levels: [1, 0.25], min: 3, max: 34)
        #expect(heights == [3, 3, 3, 3, 34, 18.5])
        #expect(RecordKeyGeometry.liveHeights(levels: [], min: 2, max: 26) == Array(repeating: 2, count: 6))
    }

    @Test func liveHeightsClamp() {
        let heights = RecordKeyGeometry.liveHeights(levels: [-1, 2, .nan, .infinity, 1, 0], min: 3, max: 34)
        #expect(heights.count == 6)
        #expect(heights.allSatisfy { $0 >= 3 && $0 <= 34 })
        #expect(heights[0] == 3)       // below 0
        #expect(heights[1] == 34)      // above 1
        #expect(heights[2] == 3)       // NaN reads as silence
        #expect(heights[3] == 3)       // infinity reads as silence
        #expect(heights[4] == 34)
    }

    @Test func rippleRisesToOnePointThreeFiveAndStaggersLeftToRight() {
        // At rest before a bar's turn, and after it.
        #expect(RecordKeyGeometry.rippleScale(bar: 0, at: 0) == 1)
        #expect(RecordKeyGeometry.rippleScale(bar: 0, at: 0.29) == 1)
        // The peak is half way through the bar's 0.28 s, 40 ms later for each bar to the right.
        #expect(abs(RecordKeyGeometry.rippleScale(bar: 0, at: 0.14) - 1.35) < 0.0001)
        #expect(abs(RecordKeyGeometry.rippleScale(bar: 5, at: 0.14 + 0.20) - 1.35) < 0.0001)
        #expect(RecordKeyGeometry.rippleScale(bar: 5, at: 0.14) == 1)
        // It repeats every 0.6 s, and never goes past the peak.
        #expect(abs(RecordKeyGeometry.rippleScale(bar: 2, at: 0.22) - RecordKeyGeometry.rippleScale(bar: 2, at: 0.82)) < 0.0001)
        for step in 0..<120 {
            let t = Double(step) / 100
            for bar in 0..<RecordKeyGeometry.barCount { #expect((1...1.35).contains(RecordKeyGeometry.rippleScale(bar: bar, at: t))) }
        }
    }

    @Test func reduceMotionPulseDipsToSixtyPercent() {
        #expect(RecordKeyGeometry.startingPulseOpacity(at: 0) == 1)
        #expect(abs(RecordKeyGeometry.startingPulseOpacity(at: 0.2) - 0.6) < 0.0001)
        #expect(RecordKeyGeometry.startingPulseOpacity(at: 0.45) == 1)
        #expect(abs(RecordKeyGeometry.startingPulseOpacity(at: 0.8) - 0.6) < 0.0001)
    }

    @Test func sizesMatchTheSpecTable() {
        let hero = RecordKeyGeometry.hero
        #expect([hero.hit, hero.ring, hero.ringWidth, hero.ringWidthIncreasedContrast, hero.core] == [84, 76, 3, 4, 66])
        #expect([hero.liveMin, hero.liveMax, hero.restingTallest] == [3, 34, 34])
        let window = RecordKeyGeometry.window
        #expect([window.hit, window.ring, window.ringWidth, window.core] == [64, 58, 2.5, 50])
        #expect([window.liveMin, window.liveMax, window.restingTallest] == [2, 26, 26])
        // The Mac main window's key is the window key at nine tenths, drawn at that size (never scaled).
        let compact = RecordKeyGeometry.compact
        #expect(compact == window.scaled(by: 0.9))
        #expect(abs(compact.hit - 57.6) < 0.001 && abs(compact.ring - 52.2) < 0.001 && abs(compact.core - 45) < 0.001)
        #expect(compact.layout.totalWidth / compact.core == window.layout.totalWidth / window.core)
        // The Mac top bar's key fits the 52 pt strip and is drawn at its real size too.
        let toolbar = RecordKeyGeometry.toolbar
        #expect(toolbar == window.scaled(by: 0.6875) && toolbar.hit == 44 && toolbar.hit < GlassMetrics.topBarHeight)
        // The bars always fit inside the core, at rest and at their loudest.
        for m in [hero, window, compact, RecordKeyGeometry.glyph] {
            #expect(m.layout.totalWidth < m.core)
            #expect(m.liveMax < m.core)
            #expect(m.restingTallest * 1.35 < m.core)
        }
    }

    @Test func tagChipNamesAreCutAtTwentyCharactersInRows() {
        #expect(TagChip.displayName("Work", size: .row) == "Work")
        #expect(TagChip.displayName("Twenty characters ok", size: .row) == "Twenty characters ok")
        #expect(TagChip.displayName("A very long client project name", size: .row) == "A very long client p…")
        #expect(TagChip.displayName("A very long client project name", size: .header) == "A very long client project name")
    }
}
