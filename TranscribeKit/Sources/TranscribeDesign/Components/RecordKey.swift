import SwiftUI

/// Where the record key and the live strip read their bars from. The app makes `RecorderController` conform
/// (`Apps/Shared/Sources/Recording/RecordKeyLevels.swift`).
@MainActor public protocol RecordKeyLevelSource: AnyObject {
    /// Last levels, 0...1, newest last. Read only by the key's own bars child view.
    var recordKeyLevels: [Float] { get }
}

/// The record control: the app icon made pressable. A dark disc carrying the icon's seven prism bars inside a
/// record-red ring (a ring says "press to capture"); while recording, the disc becomes a red rounded square ("stop")
/// whose seven bars, now white, are the live level meter. Replaces `RecordButton`.
///
/// Callers pass the state label (4.1.5: "Start recording", "Stop recording", …) and set the id with
/// `.accessibilityIdentifier` on the key. Performance: only the private bars child view reads
/// `levels.recordKeyLevels`, at most 20 times a second (4 under Reduce Motion), so the screen around the key never
/// re-renders with the meter.
public struct RecordKey: View {
    public enum Mode: Equatable, Sendable { case idle, starting, recording, paused, stopping, disabled }
    public enum Size: Sendable { case hero, window }        // hero 84 pt hit, window 64 pt hit

    let mode: Mode
    let size: Size
    let levels: (any RecordKeyLevelSource)?
    let label: String
    let levelsAccessibilityID: String?
    let action: () -> Void
    /// Previews and render checks: draw the pressed look without a touch.
    var forcePressed = false
    /// The touch-and-hold menu (4.1.6), from `longPressMenu(_:)`.
    var menu: AnyView?

    @State private var isPressed = false
    private let a11y = DesignAccessibility()

    public init(mode: Mode, size: Size = .hero, levels: (any RecordKeyLevelSource)?,
                label: String, levelsAccessibilityID: String? = nil, action: @escaping () -> Void) {
        self.mode = mode; self.size = size; self.levels = levels; self.label = label
        self.levelsAccessibilityID = levelsAccessibilityID; self.action = action
    }

    private var metrics: RecordKeyGeometry.Metrics { size == .hero ? RecordKeyGeometry.hero : RecordKeyGeometry.window }
    private var pressed: Bool { (isPressed || forcePressed) && acceptsTaps }
    /// Starting and stopping are disabled: the double-tap guard is visible as the ripple or the flattening bars.
    private var acceptsTaps: Bool { mode == .idle || mode == .recording || mode == .paused }
    private var isSquare: Bool { mode == .recording || mode == .paused || mode == .stopping }

    public var body: some View {
        Button(action: action) { face }
            .buttonStyle(PressReportingStyle(isPressed: $isPressed))
            .disabled(!acceptsTaps)
            .accessibilityLabel(label)
            .accessibilityAddTraits(mode == .idle ? .startsMediaSession : [])
            #if os(iOS)
            .sensoryFeedback(.impact(weight: .medium), trigger: isPressed) { _, down in down }
            #endif
            // The bars are a sibling of the button, so they can be their own accessibility element (the Mac
            // recording window's `recording.levelMeter`); they never take a touch. Without an id they are not an
            // element at all: the caller's id then names the button alone.
            .overlay {
                RecordKeyBars(mode: mode, isPressed: pressed, metrics: metrics, levels: levels,
                              accessibilityID: levelsAccessibilityID)
                    .scaleEffect(pressed && !a11y.reduceMotion ? RecordKeyGeometry.pressedScale : 1)
                    .opacity(pressed && a11y.reduceMotion ? RecordKeyGeometry.pressedReducedMotionOpacity : 1)
                    .animation(pressAnimation, value: pressed)
                    .allowsHitTesting(false)
                    .accessibilityHidden(levelsAccessibilityID == nil)
            }
            // Over the button and its bars, inside the glass: a tap still runs `action` with the pressed look and the
            // touch-down haptic, touch and hold opens the menu instead, and the lifted preview shows the whole face.
            .modifier(KeyMenu(menu: menu, enabled: acceptsTaps))
            .glassEffect(.regular.interactive(), in: .circle)
            .modifier(SingleElement(isSingle: levelsAccessibilityID == nil, label: label,
                                    traits: mode == .idle ? [.isButton, .startsMediaSession] : .isButton,
                                    isEnabled: acceptsTaps, action: action))
    }

    private var face: some View {
        let m = metrics
        return ZStack {
            Circle()
                .strokeBorder(mode == .disabled ? DS.Colour.tertiary : DS.Colour.record,
                              lineWidth: a11y.increaseContrast ? m.ringWidthIncreasedContrast : m.ringWidth)
                .frame(width: m.ring, height: m.ring)
                .animation(a11y.reduceMotion ? nil : .easeOut(duration: 0.2)) { $0.opacity(isSquare ? 0 : 1) }
            core
                .scaleEffect(pressed && !a11y.reduceMotion ? RecordKeyGeometry.pressedScale : 1)
                .opacity(pressed && a11y.reduceMotion ? RecordKeyGeometry.pressedReducedMotionOpacity : 1)
                .animation(pressAnimation, value: pressed)
        }
        .frame(width: m.hit, height: m.hit)
        .contentShape(Circle())
    }

    /// The disc (idle) or the rounded square (recording): the icon's dark radial ground, the red or ink square, and
    /// the inner hairline that keeps the disc from melting into a dark ground.
    private var core: some View {
        let m = metrics
        // The disc's corner (33) eases to the square's (20) while the fills crossfade. Under Reduce Motion nothing
        // changes shape: the disc and the square each keep theirs and only crossfade.
        let radius = isSquare ? m.squareRadius : m.core / 2
        let disc = RoundedRectangle(cornerRadius: a11y.reduceMotion ? m.core / 2 : radius, style: .circular)
        let square = RoundedRectangle(cornerRadius: a11y.reduceMotion ? m.squareRadius : radius, style: .circular)
        let ground = RadialGradient(colors: [Color(hex: 0x1B212B), Color(hex: 0x0B0E13)],
                                    center: UnitPoint(x: 0.5, y: 0.38), startRadius: 0, endRadius: m.core * 0.62)
        return ZStack {
            disc.fill(ground)
                .opacity(isSquare ? 0 : (mode == .disabled ? 0.4 : 1))
            square.fill(mode == .paused ? DS.Colour.ink : DS.Colour.record)
                .opacity(isSquare ? 1 : 0)
            disc.strokeBorder(Color.white.opacity(a11y.increaseContrast ? 0.30 : 0.14), lineWidth: 1)
                .opacity(isSquare ? 0 : (mode == .disabled ? 0.4 : 1))
        }
        .frame(width: m.core, height: m.core)
        .animation(shapeAnimation, value: mode)
    }

    private var pressAnimation: Animation? {
        a11y.reduceMotion ? .easeOut(duration: 0.12) : .spring(response: 0.22, dampingFraction: 0.82)
    }

    /// Circle ↔ rounded square and the fill crossfade; a 0.2 s crossfade under Reduce Motion.
    private var shapeAnimation: Animation {
        a11y.reduceMotion ? .easeInOut(duration: 0.2) : .spring(response: 0.38, dampingFraction: 0.85)
    }
}

extension RecordKey {
    /// The menu touch and hold opens (4.1.6: the iPhone Library's idle key). A single tap still records, with the
    /// key's own pressed look and touch-down haptic; the menu is offered only while the key takes taps.
    public func longPressMenu<Content: View>(@ViewBuilder _ content: () -> Content) -> RecordKey {
        var copy = self
        copy.menu = AnyView(content())
        return copy
    }

    /// Previews and render checks: the key as it looks while a finger is down.
    func pressedLook(_ on: Bool = true) -> RecordKey {
        var copy = self
        copy.forcePressed = on
        return copy
    }
}

/// Without a level meter id the key is one accessibility element (the button: its label, trait, action and menu).
/// Hiding the bars alone is not enough: the interactive glass still exposed them as a second element carrying the
/// caller's id. The element is built from scratch (`.ignore`), not combined: combining turned the inner button into a
/// second, custom "Start recording" action beside the element's own activation.
private struct SingleElement: ViewModifier {
    let isSingle: Bool
    let label: String
    let traits: AccessibilityTraits
    let isEnabled: Bool
    let action: () -> Void

    func body(content: Content) -> some View {
        if isSingle {
            content
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(label)
                .accessibilityAddTraits(traits)
                .accessibilityRespondsToUserInteraction(isEnabled)
                .accessibilityAction { if isEnabled { action() } }
        } else {
            content
        }
    }
}

/// The key's touch-and-hold menu, lifted as a circle (the hit area), not the square frame.
private struct KeyMenu: ViewModifier {
    let menu: AnyView?
    let enabled: Bool

    func body(content: Content) -> some View {
        // A key either always has a menu or never does, so its identity (and its animations) survive mode changes;
        // while it takes no taps (starting, stopping) the menu is empty, which offers nothing.
        if let menu {
            content
                #if os(iOS)
                .contentShape(.contextMenuPreview, Circle())
                #endif
                .contextMenu { if enabled { menu } }
        } else {
            content
        }
    }
}

/// Reports `isPressed` out of the button so the core and the sibling bars overlay can both react to a touch-down.
private struct PressReportingStyle: ButtonStyle {
    @Binding var isPressed: Bool

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .onChange(of: configuration.isPressed) { _, down in isPressed = down }
    }
}

// MARK: - Bars

/// The seven bars, shared by the key and the live strip, and the only view that reads the levels.
///
/// The bars are one animatable `Shape` (all seven capsules in one path, one fill), so SwiftUI animates their heights
/// with the transaction (the press spring, the ease to flat on stop, the 0.05 s linear step between level ticks)
/// without redrawing on every frame. Live levels are sampled by a `TimelineView` at most 20 times a second (4 under
/// Reduce Motion, where the step is not interpolated); a level change between two ticks re-renders this view only and
/// keeps the tick's heights.
struct RecordKeyBars: View {
    let mode: RecordKey.Mode
    let isPressed: Bool
    let metrics: RecordKeyGeometry.Metrics
    let levels: (any RecordKeyLevelSource)?
    let accessibilityID: String?
    /// The live sampling interval: 1/20 s on the key and the dock strip, 1/15 s on the Mac toolbar strip.
    var liveInterval: TimeInterval = 1.0 / 20

    @State private var sample = LiveSample()
    @State private var frozen: [CGFloat]?
    @State private var startedAt = Date()
    @Environment(\.displayScale) private var displayScale
    private let a11y = DesignAccessibility()

    enum Look: Equatable { case prism, white, paused, tertiary }

    private var look: Look {
        switch mode {
        case .idle, .starting: .prism
        case .recording, .stopping: .white
        case .paused: .paused
        case .disabled: .tertiary
        }
    }

    private var ticking: Bool { mode == .recording || mode == .starting }
    private var interval: TimeInterval? {
        switch mode {
        case .recording: a11y.reduceMotion ? 0.25 : liveInterval
        default: nil   // the starting ripple runs on every frame; it lasts only until `start()` returns
        }
    }

    var body: some View {
        TimelineView(.animation(minimumInterval: interval, paused: !ticking)) { context in
            let heights = heights(at: context.date)
            let vector = BarHeights(heights)
            let shape = BarsShape(heights: vector, layout: metrics.layout, scale: displayScale)
            ZStack {
                shape.fill(prismFill)
                    .animation(a11y.reduceMotion ? .easeInOut(duration: 0.2) : .easeOut(duration: 0.25)) {
                        $0.opacity(look == .prism ? 1 : 0)
                    }
                shape.fill(flatColour)
                    .animation(a11y.reduceMotion ? .easeInOut(duration: 0.2) : .easeOut(duration: 0.25)) {
                        $0.opacity(look == .prism ? 0 : 1)
                    }
            }
            .opacity(mode == .starting && a11y.reduceMotion
                     ? RecordKeyGeometry.startingPulseOpacity(at: context.date.timeIntervalSince(startedAt)) : 1)
            // Innermost wins: a press or a mode change sets its own curve over the per-tick step.
            .animation(pressAnimation, value: isPressed)
            .animation(modeAnimation, value: mode)
            .animation(tickAnimation, value: vector)
            .frame(width: metrics.core, height: metrics.core)
            .modifier(LevelMeterElement(id: accessibilityID, isSound: sample.last > RecordKeyGeometry.soundThreshold))
        }
        .frame(width: metrics.core, height: metrics.core)
        .onChange(of: mode, initial: true) { _, new in
            if new == .starting { startedAt = Date() }
            frozen = new == .paused ? (sample.heights ?? live()) : nil
        }
    }

    private func heights(at date: Date) -> [CGFloat] {
        let resting = metrics.restingHeights
        switch mode {
        case .idle, .disabled:
            return isPressed ? resting.map { $0 * RecordKeyGeometry.pressedHeightScale } : resting
        case .starting:
            guard !a11y.reduceMotion else { return resting }
            let t = date.timeIntervalSince(startedAt)
            return resting.enumerated().map { $1 * RecordKeyGeometry.rippleScale(bar: $0, at: t) }
        case .recording:
            if sample.tick == date, let cached = sample.heights { return cached }
            sample.tick = date
            let heights = live()
            sample.heights = heights
            return heights
        case .paused:
            return frozen ?? sample.heights ?? live()
        case .stopping:
            return Array(repeating: metrics.liveMin, count: RecordKeyGeometry.barCount)
        }
    }

    /// Reads the levels (the one place anything does) and maps them to heights.
    private func live() -> [CGFloat] {
        let values = levels?.recordKeyLevels ?? []
        sample.last = values.last ?? 0
        return RecordKeyGeometry.liveHeights(levels: values, min: metrics.liveMin, max: metrics.liveMax)
    }

    /// One gradient from the tallest resting bar's top to its bottom, in the bars' own space: a shorter bar shows only
    /// the middle bands, exactly as in the icon.
    private var prismFill: LinearGradient {
        let half = metrics.restingTallest / 2 / metrics.core
        return LinearGradient(gradient: RecordKeyGeometry.prismGradient,
                              startPoint: UnitPoint(x: 0.5, y: 0.5 - half), endPoint: UnitPoint(x: 0.5, y: 0.5 + half))
    }

    private var flatColour: Color {
        switch look {
        case .prism, .white: .white
        case .paused: DS.Colour.onInk.opacity(a11y.increaseContrast ? 1 : 0.45)
        case .tertiary: DS.Colour.tertiary
        }
    }

    private var pressAnimation: Animation? {
        a11y.reduceMotion ? nil : .spring(response: 0.22, dampingFraction: 0.82)
    }

    private var modeAnimation: Animation {
        if a11y.reduceMotion { return .easeInOut(duration: 0.2) }
        switch mode {
        case .stopping: return .easeIn(duration: 0.3)
        case .recording: return .easeOut(duration: 0.25)
        case .paused: return .easeOut(duration: 0.2)
        case .idle, .starting, .disabled: return .spring(response: 0.38, dampingFraction: 0.85)
        }
    }

    private var tickAnimation: Animation? {
        mode == .recording && !a11y.reduceMotion ? .linear(duration: 0.05) : nil
    }
}

/// The last sampled tick. A class so writing it while the body runs never invalidates the view.
private final class LiveSample {
    var tick: Date?
    var heights: [CGFloat]?
    var last: Float = 0
}

/// The bars as their own accessibility element when the caller names it ("Input level", "Sound" / "Quiet");
/// otherwise hidden (the key's button already says what it does).
private struct LevelMeterElement: ViewModifier {
    let id: String?
    let isSound: Bool

    func body(content: Content) -> some View {
        if let id {
            content
                .accessibilityElement()
                .accessibilityLabel("Input level")
                .accessibilityValue(isSound ? "Sound" : "Quiet")
                .accessibilityIdentifier(id)
        } else {
            content.accessibilityHidden(true)
        }
    }
}

/// Seven bar heights as one animatable vector (SwiftUI interpolates all seven in one transaction).
struct BarHeights: VectorArithmetic, Sendable {
    var values: SIMD8<Double>

    init(_ heights: [CGFloat]) {
        var v = SIMD8<Double>(repeating: 0)
        for (i, h) in heights.prefix(8).enumerated() { v[i] = Double(h) }
        values = v
    }

    private init(values: SIMD8<Double>) { self.values = values }

    subscript(i: Int) -> CGFloat { CGFloat(values[i]) }

    static var zero: BarHeights { BarHeights(values: .zero) }
    static func + (a: BarHeights, b: BarHeights) -> BarHeights { BarHeights(values: a.values + b.values) }
    static func - (a: BarHeights, b: BarHeights) -> BarHeights { BarHeights(values: a.values - b.values) }
    mutating func scale(by rhs: Double) { values *= rhs }
    var magnitudeSquared: Double { (values * values).sum() }
}

/// All seven capsules, centred vertically, their horizontal edges snapped to the display's pixels so the bars stay
/// crisp at 84 pt.
struct BarsShape: Shape {
    var heights: BarHeights
    let layout: RecordKeyGeometry.BarLayout
    let scale: CGFloat

    var animatableData: BarHeights {
        get { heights }
        set { heights = newValue }
    }

    func path(in rect: CGRect) -> Path {
        var path = Path()
        let w = snap(layout.barWidth)
        for (i, centre) in layout.centres.enumerated() {
            let h = Swift.max(0, heights[i])
            guard h > 0 else { continue }
            let x = snap(rect.midX + centre - w / 2)
            let bar = CGRect(x: x, y: rect.midY - h / 2, width: w, height: h)
            let r = Swift.min(w, h) / 2
            path.addRoundedRect(in: bar, cornerSize: CGSize(width: r, height: r), style: .circular)
        }
        return path
    }

    private func snap(_ v: CGFloat) -> CGFloat { scale > 0 ? (v * scale).rounded() / scale : v }
}

// MARK: - Previews

@MainActor private final class PreviewLevels: RecordKeyLevelSource {
    var recordKeyLevels: [Float] = [0.05, 0.22, 0.48, 0.71, 0.36, 0.58, 0.12]
}

private struct RecordKeyStates: View {
    let size: RecordKey.Size
    private let levels = PreviewLevels()

    var body: some View {
        let modes: [(String, RecordKey.Mode, Bool)] = [
            ("Idle", .idle, false), ("Pressed", .idle, true), ("Starting", .starting, false),
            ("Recording", .recording, false), ("Paused", .paused, false), ("Stopping", .stopping, false),
            ("Disabled", .disabled, false),
        ]
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 100), spacing: 16)], spacing: 16) {
            ForEach(modes, id: \.0) { title, mode, pressed in
                VStack(spacing: 8) {
                    RecordKey(mode: mode, size: size, levels: levels, label: title) {}
                        .pressedLook(pressed)
                    Text(title).font(DS.Typo.caption).foregroundStyle(DS.Colour.secondary)
                }
            }
        }
        .padding(20)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .screenBackground()
    }
}

#Preview("Record key, light") { RecordKeyStates(size: .hero).preferredColorScheme(.light) }
#Preview("Record key, dark") { RecordKeyStates(size: .hero).preferredColorScheme(.dark) }
#Preview("Record key, Increase Contrast") { RecordKeyStates(size: .hero).designAccessibility(increaseContrast: true) }
#Preview("Record key, Reduce Motion") { RecordKeyStates(size: .hero).designAccessibility(reduceMotion: true) }
#Preview("Record key, window size") { RecordKeyStates(size: .window) }
