import SwiftUI

/// The record key's numbers. The key is the app icon (`design/AppIcon.svg`) made pressable, so its six bars, their
/// rhythm and their colours come straight from the SVG; everything here is pure and unit tested
/// (`RecordKeyGeometryTests`).
///
/// In the icon (a 1024 canvas) the bars are 62 wide on a 104 pitch (gap 42), x 221 to 803, all centred on y = 512,
/// with heights 150, 330, 640, 400, 560, 190. Each bar is one solid colour, left to right green, yellow, orange, red,
/// purple, cyan; there is no gradient (the logo Liam chose on the redesign canvas, board Logo-Vertical, 2026-12-15;
/// applied 2026-12-17. It replaced seven bars under one vertical prism gradient).
public enum RecordKeyGeometry {
    // MARK: The icon

    public static let barCount = 6
    public static let iconCanvas: CGFloat = 1024
    public static let iconBarWidth: CGFloat = 62
    public static let iconBarPitch: CGFloat = 104
    public static let iconHeights: [CGFloat] = [150, 330, 640, 400, 560, 190]
    public static let iconTallest: CGFloat = 640

    /// Each bar's height as a fraction of the tallest (150 / 640 … 190 / 640).
    public static var iconRatios: [CGFloat] { iconHeights.map { $0 / iconTallest } }

    /// The bars' colours, one per bar, left to right: green, yellow, orange, red, purple, cyan (the speaker palette's
    /// six defaults).
    public static let barHex: [UInt32] = [0x2E9E5B, 0xFFC72C, 0xE07020, 0xC42A2F, 0x7E5BB8, 0x0094B8]

    /// Hard-stop stops for a horizontal gradient across a frame `width` wide whose centre is the bars' centre, so that
    /// every bar is one solid colour: bar i's colour runs from half way across the gap on its left to half way across
    /// the gap on its right (the outer bars to the frame's edges). Two stops per bar, locations 0…1 from the leading
    /// edge: (0, green), (g₁, green), (g₁, yellow), … (1, cyan). Drawing the bars as one shape with this fill keeps
    /// them one animatable path.
    public static func barColourStops(layout: BarLayout, width: CGFloat) -> [(location: Double, hex: UInt32)] {
        let centres = layout.centres
        guard width > 0, !centres.isEmpty else { return [] }
        // Each change of colour, computed once so the stop that ends a bar and the one that starts the next are equal.
        let changes = zip(centres, centres.dropFirst()).map { Double(0.5 + ($0 + $1) / 2 / width) }
        let edges = [0.0] + changes + [1.0]
        return centres.indices.flatMap { i -> [(location: Double, hex: UInt32)] in
            let hex = barHex[i % barHex.count]
            return [(location: edges[i], hex: hex), (location: edges[i + 1], hex: hex)]
        }
    }

    /// `barColourStops` as a SwiftUI gradient, to draw from `.leading` to `.trailing` of the bars' frame.
    public static func barGradient(layout: BarLayout, width: CGFloat) -> Gradient {
        Gradient(stops: barColourStops(layout: layout, width: width)
            .map { Gradient.Stop(color: Color(hex: $0.hex), location: $0.location) })
    }

    // MARK: Heights

    /// The icon's heights scaled so the tallest bar is `tallest` (30 → 7.0, 15.5, 30.0, 18.8, 26.3, 8.9).
    public static func restingHeights(tallest: CGFloat) -> [CGFloat] { iconRatios.map { $0 * tallest } }

    /// The live meter: the last 6 levels (newest last), padded at the front with silence when there are fewer,
    /// clamped to 0…1 (NaN and infinities read as silence), mapped `h = min + (max − min) × sqrt(level)`. The square
    /// root lifts quiet speech so the bars move for normal talking; silence rests at `min`.
    public static func liveHeights(levels: [Float], min: CGFloat, max: CGFloat) -> [CGFloat] {
        let recent = levels.suffix(barCount).map { level -> Float in
            level.isFinite ? Swift.min(1, Swift.max(0, level)) : 0
        }
        let padded = Array(repeating: Float(0), count: barCount - recent.count) + recent
        return padded.map { min + (max - min) * CGFloat($0.squareRoot()) }
    }

    /// Levels above this read as "Sound" to VoiceOver, at or below as "Quiet".
    public static let soundThreshold: Float = 0.05

    /// The bar layout for a bar width and gap: each bar's centre relative to the group's centre, and the group's
    /// width (3.6 + 2.4 → 33.6).
    public static func barLayout(width: CGFloat, gap: CGFloat) -> BarLayout {
        let pitch = width + gap
        let mid = CGFloat(barCount - 1) / 2
        return BarLayout(barWidth: width, gap: gap,
                         centres: (0..<barCount).map { (CGFloat($0) - mid) * pitch },
                         totalWidth: CGFloat(barCount) * width + CGFloat(barCount - 1) * gap)
    }

    public struct BarLayout: Sendable, Equatable {
        public let barWidth: CGFloat
        public let gap: CGFloat
        /// x of each bar's centre, relative to the group's centre (symmetric, newest bar last).
        public let centres: [CGFloat]
        public let totalWidth: CGFloat
    }

    // MARK: Motion

    /// Pressed: the core scales to 0.94 and the bars to 0.6 of their resting heights.
    public static let pressedScale: CGFloat = 0.94
    public static let pressedHeightScale: CGFloat = 0.6
    /// Reduce Motion presses dim instead of scaling.
    public static let pressedReducedMotionOpacity: Double = 0.7

    /// The starting ripple, repeating every 0.6 s: each bar's height goes 1.0 → 1.35 → 1.0 over 0.28 s (ease in and out
    /// both ways), the bars staggered 40 ms left to right. Returns the height multiplier of `bar` at `time` seconds
    /// since the ripple began.
    public static func rippleScale(bar: Int, at time: TimeInterval) -> CGFloat {
        let period = 0.6, stagger = 0.04, duration = 0.28, peak = 0.35
        let phase = time.truncatingRemainder(dividingBy: period)
        let local = (phase < 0 ? phase + period : phase) - stagger * Double(bar)
        guard local > 0, local < duration else { return 1 }
        let half = local / duration < 0.5 ? local / duration * 2 : (1 - local / duration) * 2
        return 1 + CGFloat(peak * smoothstep(half))
    }

    /// The starting state under Reduce Motion: no ripple, an opacity pulse 1 → 0.6 → 1 (0.2 s each way) repeating
    /// every 0.6 s.
    public static func startingPulseOpacity(at time: TimeInterval) -> Double {
        let period = 0.6, fade = 0.2
        let phase = time.truncatingRemainder(dividingBy: period)
        let t = phase < 0 ? phase + period : phase
        guard t < 2 * fade else { return 1 }
        let half = t < fade ? t / fade : (2 * fade - t) / fade
        return 1 - 0.4 * smoothstep(half)
    }

    /// Ease in and out on 0…1 (the curve of `.easeInOut`, close enough for a 0.14 s half).
    static func smoothstep(_ x: Double) -> Double {
        let t = Swift.min(1, Swift.max(0, x))
        return t * t * (3 - 2 * t)
    }

    // MARK: Sizes

    /// One key size. Hero is the iPhone docks' key (84 pt hit); window is the Mac recording window's (64 pt hit).
    public struct Metrics: Sendable, Equatable {
        /// Hit area and glass ring diameter.
        public let hit: CGFloat
        /// The record-red ring's outer diameter and stroke (Increase Contrast thickens it).
        public let ring: CGFloat
        public let ringWidth: CGFloat
        public let ringWidthIncreasedContrast: CGFloat
        /// The lens: a circle of this diameter in every state.
        public let core: CGFloat
        public let barWidth: CGFloat
        public let barGap: CGFloat
        /// The tallest bar at rest (the icon's 640).
        public let restingTallest: CGFloat
        /// The live meter's range.
        public let liveMin: CGFloat
        public let liveMax: CGFloat

        public var layout: BarLayout { RecordKeyGeometry.barLayout(width: barWidth, gap: barGap) }
        public var restingHeights: [CGFloat] { RecordKeyGeometry.restingHeights(tallest: restingTallest) }

        /// Every length times `factor`: a smaller key drawn at its real size. A key must never be shrunk with
        /// `scaleEffect`: its glass is drawn by the glass container, which does not follow the transform, so the
        /// glass stays full size and off centre behind the key.
        public func scaled(by factor: CGFloat) -> Metrics {
            Metrics(hit: hit * factor, ring: ring * factor, ringWidth: ringWidth * factor,
                    ringWidthIncreasedContrast: ringWidthIncreasedContrast * factor, core: core * factor,
                    barWidth: barWidth * factor, barGap: barGap * factor, restingTallest: restingTallest * factor,
                    liveMin: liveMin * factor, liveMax: liveMax * factor)
        }
    }

    /// A bar width and gap in the icon's proportion for a tallest bar (62 and 42 for 640), so the six bars keep
    /// the icon's silhouette at any size: 34 → 3.29 and 2.23 (30.9 wide).
    public static func iconBarWidthAndGap(tallest: CGFloat) -> (width: CGFloat, gap: CGFloat) {
        (tallest * iconBarWidth / iconTallest, tallest * (iconBarPitch - iconBarWidth) / iconTallest)
    }

    /// The bars rest at the icon's shape with the tallest at the live meter's ceiling (34 hero, 26 window), so the
    /// loudest live bar is exactly as tall as the idle key's tallest bar.
    public static let hero = Metrics(hit: 84, ring: 76, ringWidth: 3, ringWidthIncreasedContrast: 4, core: 66,
                                     barWidth: iconBarWidthAndGap(tallest: 34).width,
                                     barGap: iconBarWidthAndGap(tallest: 34).gap, restingTallest: 34,
                                     liveMin: 3, liveMax: 34)
    public static let window = Metrics(hit: 64, ring: 58, ringWidth: 2.5, ringWidthIncreasedContrast: 3.5, core: 50,
                                       barWidth: iconBarWidthAndGap(tallest: 26).width,
                                       barGap: iconBarWidthAndGap(tallest: 26).gap, restingTallest: 26,
                                       liveMin: 2, liveMax: 26)
    /// The Mac main window's floating key: the window key at nine tenths (57.6 pt hit, a ring of about 52 pt).
    public static let compact = window.scaled(by: 0.9)
    /// The Mac top bar's key: the window key at eleven sixteenths (44 pt hit, a ring of about 40 pt), so it stands a
    /// little proud of the bar's 36 pt groups inside the 52 pt strip.
    public static let toolbar = window.scaled(by: 0.6875)
    /// The Mac toolbar's static glyph (`RecordKeyGlyph`): a 20 pt key, 18 pt core, 1.5 pt ring, 9 pt tallest bar.
    public static let glyph = Metrics(hit: 20, ring: 20, ringWidth: 1.5, ringWidthIncreasedContrast: 1.5, core: 18,
                                      barWidth: 1.2, barGap: 0.8, restingTallest: 9,
                                      liveMin: 1, liveMax: 9)

    /// The live strip's bars: white, in a 40 pt square on the iPhone dock strip, 30 pt tall on the Mac toolbar strip.
    static let dockStripBars = Metrics(hit: 40, ring: 0, ringWidth: 0, ringWidthIncreasedContrast: 0, core: 40,
                                       barWidth: 3, barGap: 2.2, restingTallest: 24,
                                       liveMin: 3, liveMax: 26)
    static let toolbarStripBars = Metrics(hit: 30, ring: 0, ringWidth: 0, ringWidthIncreasedContrast: 0, core: 30,
                                          barWidth: 2.2, barGap: 1.6, restingTallest: 16,
                                          liveMin: 2, liveMax: 18)
}
