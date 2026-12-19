import SwiftUI

/// Where the record key and the live strip read their bars from. The app makes `RecorderController` conform
/// (`Apps/Shared/Sources/Recording/RecordKeyLevels.swift`).
@MainActor public protocol RecordKeyLevelSource: AnyObject {
    /// Last levels, 0...1, newest last. Read only by the key's own bars child view.
    var recordKeyLevels: [Float] { get }
}

/// The record control: the app icon made pressable, in Liquid Glass. A glass disc carries a lens (the icon's ground:
/// light in light mode, dark in dark mode) with the icon's six bars, one colour each, inside a record-red ring (a ring
/// says "press to capture"). While recording the key stays a circle: the glass and the lens turn record red and the
/// six bars, now white, are the live level meter.
///
/// Touching it is the system's interactive glass (it swells and its highlight follows the finger), and the key adds
/// its own: the glass blushes red, the ring glows, the lens dips, its rim highlight swings round and the bars squash.
///
/// Callers pass the state label (4.1.5: "Start recording", "Stop recording", …) and set the id with
/// `.accessibilityIdentifier` on the key. Performance: only the private bars child view reads
/// `levels.recordKeyLevels`, at most 20 times a second (4 under Reduce Motion), so the screen around the key never
/// re-renders with the meter.
public struct RecordKey: View {
    public enum Mode: Equatable, Sendable { case idle, starting, recording, paused, stopping, disabled }
    /// Hit sizes: hero 84 pt (iPhone), window 64 pt (the recording screen and window), compact 57.6 pt (a floating key
    /// on the Mac), toolbar 44 pt (the Mac's top bar).
    public enum Size: Sendable { case hero, window, compact, toolbar }

    let mode: Mode
    let size: Size
    let levels: (any RecordKeyLevelSource)?
    let label: String
    let levelsAccessibilityID: String?
    /// The button's own id when the bars are an element of their own (`levelsAccessibilityID`): an id put on the
    /// whole key would land on both and replace the bars' (G4: `recording.levelMeter` was never found).
    let buttonAccessibilityID: String?
    let action: () -> Void
    /// Previews and render checks: draw the pressed look without a touch.
    var forcePressed = false
    /// The touch-and-hold menu (4.1.6), from `longPressMenu(_:)`.
    var menu: AnyView?

    @State private var isPressed = false
    @Environment(\.colorScheme) private var colorScheme
    private let a11y = DesignAccessibility()

    public init(mode: Mode, size: Size = .hero, levels: (any RecordKeyLevelSource)?,
                label: String, levelsAccessibilityID: String? = nil, buttonAccessibilityID: String? = nil,
                action: @escaping () -> Void) {
        self.mode = mode; self.size = size; self.levels = levels; self.label = label
        self.levelsAccessibilityID = levelsAccessibilityID; self.buttonAccessibilityID = buttonAccessibilityID
        self.action = action
    }

    private var metrics: RecordKeyGeometry.Metrics {
        switch size {
        case .hero: RecordKeyGeometry.hero
        case .window: RecordKeyGeometry.window
        case .compact: RecordKeyGeometry.compact
        case .toolbar: RecordKeyGeometry.toolbar
        }
    }
    private var pressed: Bool { (isPressed || forcePressed) && acceptsTaps }
    /// Starting and stopping are disabled: the double-tap guard is visible as the ripple or the flattening bars.
    private var acceptsTaps: Bool { mode == .idle || mode == .recording || mode == .paused }
    /// A recording is running (or ending): the ring is gone and the lens carries the red (paused: ink) fill.
    private var isLive: Bool { mode == .recording || mode == .paused || mode == .stopping }

    public var body: some View {
        Button(action: action) { face }
            .buttonStyle(PressReportingStyle(isPressed: $isPressed))
            .disabled(!acceptsTaps)
            .accessibilityLabel(label)
            .accessibilityAddTraits(mode == .idle ? .startsMediaSession : [])
            .modifier(KeyButtonID(id: levelsAccessibilityID == nil ? nil : buttonAccessibilityID))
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
            .glassEffect(glass, in: .circle)
            .animation(glassAnimation, value: glass)
            .modifier(SingleElement(isSingle: levelsAccessibilityID == nil, label: label,
                                    traits: mode == .idle ? [.isButton, .startsMediaSession] : .isButton,
                                    isEnabled: acceptsTaps, action: action))
            .modifier(KeyButtonID(id: levelsAccessibilityID == nil ? buttonAccessibilityID : nil))
    }

    /// The key's glass. Its tint is the state: clear at rest, a red blush under a finger and while starting, record
    /// red while recording (deeper under a finger), ink while paused. Always interactive, so the system's own press
    /// (the swell, the highlight that follows the touch) plays in every state that takes a tap.
    private var glass: Glass {
        let tint: Color = switch mode {
        case .idle: DS.Colour.record.opacity(pressed ? RecordKeyLens.blush : 0)
        case .starting: DS.Colour.record.opacity(RecordKeyLens.blush)
        case .recording: pressed ? DS.Colour.recordStrong : DS.Colour.record
        case .stopping: DS.Colour.record
        case .paused: DS.Colour.ink.opacity(pressed ? 0.8 : 1)
        case .disabled: DS.Colour.record.opacity(0)
        }
        return Glass.regular.tint(tint).interactive()
    }

    private var face: some View {
        let m = metrics
        return ZStack {
            ring
            lens
                .scaleEffect(pressed && !a11y.reduceMotion ? RecordKeyGeometry.pressedScale : 1)
                .opacity(pressed && a11y.reduceMotion ? RecordKeyGeometry.pressedReducedMotionOpacity : 1)
                .animation(pressAnimation, value: pressed)
        }
        .frame(width: m.hit, height: m.hit)
        .contentShape(Circle())
    }

    /// The record-red ring; under a finger it glows through the glass. Gone while a recording runs.
    private var ring: some View {
        let m = metrics
        return Circle()
            .strokeBorder(mode == .disabled ? DS.Colour.tertiary : DS.Colour.record,
                          lineWidth: a11y.increaseContrast ? m.ringWidthIncreasedContrast : m.ringWidth)
            .frame(width: m.ring, height: m.ring)
            .shadow(color: DS.Colour.record.opacity(pressed ? RecordKeyLens.ringGlow : 0),
                    radius: pressed ? m.ringWidth * 2.5 : 0)
            .animation(pressAnimation, value: pressed)
            .animation(a11y.reduceMotion ? nil : .easeOut(duration: 0.2)) { $0.opacity(isLive ? 0 : 1) }
    }

    /// The lens: always a circle. At rest the icon's ground for the colour scheme, see-through enough that the glass
    /// under it still shows; while recording the red (paused: ink) fill. Over either, a soft highlight at the top and
    /// a rim whose highlights sit top left and bottom right, as on the system's glass, and swing a quarter turn under
    /// a finger. Increase Contrast makes the ground opaque and the rim stronger.
    private var lens: some View {
        let m = metrics
        let dark = colorScheme == .dark
        let disc = Circle()
        let dimmed: Double = mode == .disabled ? 0.4 : 1
        let lift = ShadowStyle.drop(color: .black.opacity(dark ? 0.35 : 0.14), radius: m.core * 0.05, y: m.core * 0.025)
        return ZStack {
            disc.fill(RecordKeyLens.ground(dark: dark, diameter: m.core).shadow(lift))
                .opacity(isLive ? 0 : dimmed * RecordKeyLens.groundOpacity(increaseContrast: a11y.increaseContrast))
            disc.fill(mode == .paused ? DS.Colour.ink : DS.Colour.record)
                .opacity(isLive ? 1 : 0)
            disc.fill(RecordKeyLens.gloss(diameter: m.core))
                .opacity(RecordKeyLens.glossOpacity(dark: dark, live: isLive, paused: mode == .paused) * dimmed)
            disc.strokeBorder(RecordKeyLens.rim(dark: dark, live: isLive, increaseContrast: a11y.increaseContrast),
                              lineWidth: 1)
                .rotationEffect(.degrees(pressed && !a11y.reduceMotion ? RecordKeyLens.rimSwing : 0))
                .opacity(dimmed)
                .animation(pressAnimation, value: pressed)
        }
        .frame(width: m.core, height: m.core)
        .animation(shapeAnimation, value: mode)
    }

    private var pressAnimation: Animation? {
        a11y.reduceMotion ? .easeOut(duration: 0.12) : .spring(response: 0.22, dampingFraction: 0.82)
    }

    /// The lens' fills crossfading between ground and red; a 0.2 s crossfade under Reduce Motion.
    private var shapeAnimation: Animation {
        a11y.reduceMotion ? .easeInOut(duration: 0.2) : .spring(response: 0.38, dampingFraction: 0.85)
    }

    /// The glass taking or losing its tint: with the press under a finger, with the lens when the state changes.
    private var glassAnimation: Animation {
        a11y.reduceMotion ? .easeInOut(duration: 0.2) : .spring(response: 0.32, dampingFraction: 0.86)
    }
}

/// The lens' paint, shared with the static glyph (`RecordKeyGlyph`): the icon's two grounds, the highlight and the rim.
enum RecordKeyLens {
    /// How red the glass turns under a finger and while starting (the tint's opacity).
    static let blush: Double = 0.32
    /// The ring's glow under a finger (the shadow's opacity).
    static let ringGlow: Double = 0.6
    /// How far the rim's highlights swing under a finger, in degrees.
    static let rimSwing: Double = 90

    /// The icon's ground (`design/AppIcon.icon`): white to `#EEF1F5` in light, `#1B212B` to `#0B0E13` in dark, lit
    /// from a little above the centre.
    static func ground(dark: Bool, diameter: CGFloat) -> RadialGradient {
        RadialGradient(colors: dark ? [Color(hex: 0x1B212B), Color(hex: 0x0B0E13)] : [.white, Color(hex: 0xEEF1F5)],
                       center: UnitPoint(x: 0.5, y: 0.38), startRadius: 0, endRadius: diameter * 0.62)
    }

    /// The ground lets a quarter of the glass through, so the key reads as glass, not as paint on glass.
    static func groundOpacity(increaseContrast: Bool) -> Double { increaseContrast ? 1 : 0.76 }

    /// A soft highlight from the lens' top edge, fading out before its middle.
    static func gloss(diameter: CGFloat) -> RadialGradient {
        RadialGradient(colors: [.white, .white.opacity(0)], center: UnitPoint(x: 0.5, y: 0.04),
                       startRadius: 0, endRadius: diameter * 0.6)
    }

    /// Nothing on the light ground (white on white), a hint on the dark one, more on the red.
    static func glossOpacity(dark: Bool, live: Bool, paused: Bool) -> Double {
        if live { return paused ? 0.10 : 0.26 }
        return dark ? 0.10 : 0
    }

    /// The rim: bright top left, a second highlight bottom right, quiet between them. On the light ground the quiet
    /// stretches are a faint shade instead, which is what separates a white lens from light glass.
    static func rim(dark: Bool, live: Bool, increaseContrast: Bool) -> AngularGradient {
        let onDark = dark || live
        let high = Color.white.opacity(onDark ? (increaseContrast ? 0.7 : 0.42) : 1)
        let second = Color.white.opacity(onDark ? (increaseContrast ? 0.4 : 0.2) : 0.9)
        let quiet = onDark ? Color.white.opacity(increaseContrast ? 0.3 : 0.06)
                           : Color.black.opacity(increaseContrast ? 0.35 : 0.12)
        return AngularGradient(stops: [.init(color: high, location: 0), .init(color: quiet, location: 0.25),
                                       .init(color: second, location: 0.5), .init(color: quiet, location: 0.75),
                                       .init(color: high, location: 1)],
                               center: .center, angle: .degrees(225))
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
                // Rebuilt with `.ignore`, the element loses the inner button's disabled state; XCUITest's `isEnabled`
                // reads only this (G4: the Mac's key stayed enabled while dictating).
                .disabled(!isEnabled)
        } else {
            content
        }
    }
}

/// An optional accessibility id (`RecordKey.buttonAccessibilityID`).
private struct KeyButtonID: ViewModifier {
    let id: String?

    func body(content: Content) -> some View {
        if let id { content.accessibilityIdentifier(id) } else { content }
    }
}

/// The key's touch-and-hold menu, lifted as a circle (the hit area), not its rectangular frame.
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

/// The six bars, shared by the key and the live strip, and the only view that reads the levels.
///
/// The bars are one animatable `Shape` (all six capsules in one path, one fill: at rest a horizontal hard-stop
/// gradient that gives each bar its own solid colour), so SwiftUI animates their heights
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

    /// One solid colour per bar, as in the icon: a horizontal hard-stop gradient across the bars' frame (the core),
    /// changing colour only half way across each gap.
    private var prismFill: LinearGradient {
        LinearGradient(gradient: RecordKeyGeometry.barGradient(layout: metrics.layout, width: metrics.core),
                       startPoint: .leading, endPoint: .trailing)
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

/// The bar heights (up to eight) as one animatable vector (SwiftUI interpolates them all in one transaction).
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

/// All six capsules, centred vertically, their horizontal edges snapped to the display's pixels so the bars stay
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
    var recordKeyLevels: [Float] = [0.05, 0.22, 0.71, 0.36, 0.58, 0.12]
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
