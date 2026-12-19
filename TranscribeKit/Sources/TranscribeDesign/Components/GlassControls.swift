import SwiftUI

// The glass build's small pieces (boards Main, S-Mac-Overview, M-Transcript-Info; 2026-12-19): key caps, the status
// dot and its label, the pill button style, the glass toast, the inspector's section heading and a person's talk-time
// bar. Only `GlassToast` is glass.

// MARK: - Key cap

/// A keyboard shortcut as small rounded caps (the boards' `g-kbd`): "fn Z" draws two caps, "⌥⌘F" one: one cap per
/// space-separated part. 11 pt medium, 20 pt high, radius 5, secondary text on `neutralFill`; `onDark` (the dark
/// recording screen) draws white text on 14 % white. One VoiceOver element whose label is `keys`.
public struct KeyCap: View {
    /// Where the cap sits.
    enum Style: Sendable, Equatable {
        case plain
        /// On the dark recording screen.
        case onDark
        /// On the red record capsule (18 % black under white text, 7:1).
        case onRecord
    }

    let keys: String
    let style: Style

    public init(_ keys: String, onDark: Bool = false) {
        self.init(keys, style: onDark ? .onDark : .plain)
    }

    init(_ keys: String, style: Style) { self.keys = keys; self.style = style }

    /// "fn Z" → ["fn", "Z"]; extra spaces make no empty caps.
    static func parts(_ keys: String) -> [String] {
        keys.split(separator: " ", omittingEmptySubsequences: true).map(String.init)
    }

    private var textColour: Color {
        switch style {
        case .plain: DS.Colour.secondary
        case .onDark, .onRecord: Color.white
        }
    }

    private var fillColour: Color {
        switch style {
        case .plain: DS.Colour.neutralFill
        case .onDark: Color.white.opacity(RedesignHex.keyCapOnDark)
        case .onRecord: Color.black.opacity(RedesignHex.keyCapOnRecord)
        }
    }

    public var body: some View {
        let parts = Self.parts(keys)
        HStack(spacing: 2) {
            ForEach(Array(parts.enumerated()), id: \.offset) { _, part in
                Text(part)
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(textColour)
                    .lineLimit(1)
                    .fixedSize()
                    .padding(.horizontal, 5)
                    .frame(minWidth: 20)
                    .frame(height: 20)
                    .background {
                        RoundedRectangle(cornerRadius: 5, style: .continuous).fill(fillColour)
                    }
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(keys)
    }
}

// MARK: - Status

/// A capability's state: `on` (a green dot), `off` (a grey dot), `problem` (an amber dot, and amber words).
public enum StatusTone: Sendable { case on, off, problem }

public extension StatusTone {
    /// The 7 pt dot's colour: `statusOn`, `tertiary`, or `warning`.
    var dotColour: Color {
        switch self {
        case .on: DS.Colour.statusOn
        case .off: DS.Colour.tertiary
        case .problem: DS.Colour.warning
        }
    }

    /// The words beside the dot: secondary, or `warningText` for a problem.
    var textColour: Color {
        switch self {
        case .on, .off: DS.Colour.secondary
        case .problem: DS.Colour.warningText
        }
    }
}

/// A 7 pt dot and its words (board S-Mac-Overview: "● Ready · Microphone and Mac audio", "● Off · Always-on"): 12 pt
/// on the Mac, 13 pt following Dynamic Type on the iPhone. The colour is never the only signal: the words say the
/// state. One VoiceOver element whose label is the words.
public struct StatusDotLabel: View {
    let text: String
    let tone: StatusTone

    public init(_ text: String, tone: StatusTone) { self.text = text; self.tone = tone }

    public var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            Circle()
                .fill(tone.dotColour)
                .frame(width: 7, height: 7)
                .alignmentGuide(.firstTextBaseline) { d in d[.bottom] + 1 }
                .accessibilityHidden(true)
            Text(text)
                .modifier(GlassSmallFont())
                .foregroundStyle(tone.textColour)
                .fixedSize(horizontal: false, vertical: true)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(text)
    }
}

/// 12 pt on the Mac; 13 pt (`.footnote`) following Dynamic Type on the iPhone.
struct GlassSmallFont: ViewModifier {
    func body(content: Content) -> some View {
        #if os(macOS)
        content.font(.system(size: 12))
        #else
        content.font(DS.Typo.meta)
        #endif
    }
}

// MARK: - Pill button

/// The pill of a row's action (board S-Mac-Overview: "Change…", "Turn On…", "Turn On Pasting…"): a capsule, 28 pt
/// high with 13 pt medium type on the Mac, 44 pt with 15 pt semibold on the iPhone. `.neutral`: ink on `neutralFill`.
/// `.primary`: `onAccent` on the accent, for a screen's one primary action. `.destructive`: `destructive` text on
/// its own faint fill. Sits on a plain surface; not glass. Dims while pressed or disabled.
public struct PillButtonStyle: ButtonStyle {
    public enum Kind: Sendable { case neutral, primary, destructive }

    let kind: Kind

    public init(_ kind: Kind = .neutral) { self.kind = kind }

    public func makeBody(configuration: Configuration) -> some View {
        PillButtonBody(kind: kind, isPressed: configuration.isPressed) { configuration.label }
    }
}

private struct PillButtonBody<Content: View>: View {
    let kind: PillButtonStyle.Kind
    let isPressed: Bool
    let label: Content
    @Environment(\.isEnabled) private var isEnabled

    init(kind: PillButtonStyle.Kind, isPressed: Bool, @ViewBuilder label: () -> Content) {
        self.kind = kind; self.isPressed = isPressed; self.label = label()
    }

    private var textColour: Color {
        switch kind {
        case .neutral: DS.Colour.ink
        case .primary: DS.Colour.onAccent
        case .destructive: DS.Colour.destructive
        }
    }

    private var fillColour: Color {
        switch kind {
        case .neutral: DS.Colour.neutralFill
        case .primary: DS.Colour.accent
        case .destructive: DS.Colour.destructiveFill
        }
    }

    var body: some View {
        label
            .modifier(PillFont(isPrimary: kind == .primary))
            .foregroundStyle(textColour)
            .lineLimit(1)
            .padding(.horizontal, Self.padding)
            .frame(minHeight: Self.height)
            .background { Capsule(style: .continuous).fill(fillColour) }
            .contentShape(Capsule())
            .opacity(isEnabled ? (isPressed ? 0.6 : 1) : 0.4)
    }

    #if os(macOS)
    private static var padding: CGFloat { 12 }
    private static var height: CGFloat { 28 }
    #else
    private static var padding: CGFloat { 18 }
    private static var height: CGFloat { 44 }
    #endif
}

private struct PillFont: ViewModifier {
    let isPrimary: Bool
    func body(content: Content) -> some View {
        #if os(macOS)
        content.font(.system(size: 13, weight: isPrimary ? .semibold : .medium))
        #else
        content.scaledFont(size: 15, weight: .semibold, relativeTo: .subheadline)
        #endif
    }
}

// MARK: - Toast

/// The glass build's toast (the boards' `g-toast`): a glass capsule, `.glassEffect(.regular, in: .capsule)` (the form
/// of `Toast` and the Discard Undo toast), with a symbol, up to two lines of words and an optional action in accent
/// text ("Undo"). `Toast` stays for existing callers. The caller places it, gives it its accessibility id and takes it
/// away; with an action the id lands on a container holding the words and the button (`actionID`), without one on a
/// single element.
public struct GlassToast: View {
    let text: String
    let systemImage: String?
    let actionTitle: String?
    let actionID: String?
    let action: (() -> Void)?

    public init(_ text: String, systemImage: String? = "checkmark.circle.fill",
                actionTitle: String? = nil, actionID: String? = nil, action: (() -> Void)? = nil) {
        self.text = text; self.systemImage = systemImage
        self.actionTitle = actionTitle; self.actionID = actionID; self.action = action
    }

    public var body: some View {
        if let actionTitle, let action {
            HStack(spacing: 12) {
                words
                Button(action: action) {
                    Text(actionTitle)
                        .modifier(ToastFont())
                        .foregroundStyle(DS.Colour.accentText)
                        .frame(minWidth: DS.Space.hit, minHeight: DS.Space.hit)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(actionTitle)
                .modifier(OptionalAccessibilityID(id: actionID))
            }
            .padding(.leading, 16)
            .padding(.trailing, 8)
            .frame(minHeight: Self.height)
            .glassEffect(.regular, in: .capsule)
            .accessibilityElement(children: .contain)
        } else {
            words
                .padding(.horizontal, 16)
                .frame(minHeight: Self.height)
                .glassEffect(.regular, in: .capsule)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(text)
        }
    }

    private var words: some View {
        HStack(spacing: 8) {
            if let systemImage {
                Image(systemName: systemImage)
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(DS.Colour.ink)
                    .accessibilityHidden(true)
            }
            Text(text)
                .modifier(ToastFont())
                .foregroundStyle(DS.Colour.ink)
                .lineLimit(2)
                .multilineTextAlignment(.leading)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.vertical, 8)
    }

    #if os(macOS)
    private static var height: CGFloat { 36 }
    #else
    private static var height: CGFloat { 44 }
    #endif
}

private struct ToastFont: ViewModifier {
    func body(content: Content) -> some View {
        #if os(macOS)
        content.font(.system(size: 13, weight: .semibold))
        #else
        content.scaledFont(size: 15, weight: .semibold, relativeTo: .subheadline)
        #endif
    }
}

// MARK: - Inspector heading

/// A section's heading in the inspector and the sidebar (the boards' `g-label`: "DECISIONS", "LIBRARY"): 11 pt
/// semibold capitals, tracking 0.5, secondary, with an optional control at its right. The title is a header for
/// VoiceOver, read as written (not letter by letter).
public struct InspectorSectionHeading<Accessory: View>: View {
    let title: String
    let accessory: Accessory

    public init(_ title: String, @ViewBuilder accessory: () -> Accessory) {
        self.title = title; self.accessory = accessory()
    }

    public var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text(title.uppercased())
                .font(.system(size: 11, weight: .semibold))
                .tracking(0.5)
                .foregroundStyle(DS.Colour.secondary)
                .lineLimit(1)
                .accessibilityLabel(title)
                .accessibilityAddTraits(.isHeader)
            Spacer(minLength: 0)
            accessory
        }
    }
}

public extension InspectorSectionHeading where Accessory == EmptyView {
    /// A heading with nothing at its right.
    init(_ title: String) {
        self.init(title, accessory: { EmptyView() })
    }
}

// MARK: - Talk time

/// A person's share of the talking as a 4 pt bar in their colour (board M-Transcript-Info): `fraction` (0 to 1) of
/// the track, in `SpeakerPalette.colour(slot:).dot`, or `tertiary` when the person has no colour (`slot` nil). At
/// least 2 pt shows for any share above nothing. Hidden from VoiceOver: the caller's text says the time.
public struct TalkTimeBar: View {
    let fraction: Double
    let slot: Int?

    public init(fraction: Double, slot: Int?) { self.fraction = fraction; self.slot = slot }

    /// The share kept between 0 and 1 (a NaN is nothing).
    static func clamped(_ fraction: Double) -> Double {
        guard fraction.isFinite else { return 0 }
        return Swift.min(1, Swift.max(0, fraction))
    }

    /// The filled width in a track `width` wide.
    static func fillWidth(fraction: Double, in width: CGFloat) -> CGFloat {
        let share = clamped(fraction)
        guard share > 0, width > 0 else { return 0 }
        return Swift.min(width, Swift.max(2, width * CGFloat(share)))
    }

    private var colour: Color {
        if let slot { SpeakerPalette.colour(slot: slot).dot } else { DS.Colour.tertiary }
    }

    public var body: some View {
        GeometryReader { proxy in
            ZStack(alignment: .leading) {
                Capsule(style: .continuous).fill(DS.Colour.neutralFill)
                Capsule(style: .continuous).fill(colour)
                    .frame(width: Self.fillWidth(fraction: fraction, in: proxy.size.width))
            }
        }
        .frame(height: 4)
        .accessibilityHidden(true)
    }
}

#Preview("Glass controls") {
    VStack(alignment: .leading, spacing: 16) {
        HStack(spacing: 10) {
            KeyCap("fn Z")
            KeyCap("⌥⌘F")
            KeyCap("⌘J", onDark: true).padding(8).background(RecordingDarkPalette.background)
        }
        VStack(alignment: .leading, spacing: 6) {
            StatusDotLabel("Ready · Microphone and Mac audio", tone: .on)
            StatusDotLabel("Off · Always-on", tone: .off)
            StatusDotLabel("Pasting needs a one-time permission", tone: .problem)
        }
        HStack(spacing: 10) {
            Button("Change…") {}.buttonStyle(PillButtonStyle())
            Button("Turn On Pasting…") {}.buttonStyle(PillButtonStyle(.primary))
            Button("Forget…") {}.buttonStyle(PillButtonStyle(.destructive))
            Button("Change…") {}.buttonStyle(PillButtonStyle()).disabled(true)
        }
        GlassToast("Karan · 14 turns labelled. Recognised automatically in new recordings.")
        GlassToast("Voice discarded", systemImage: nil, actionTitle: "Undo", actionID: "preview.undo") {}
        InspectorSectionHeading("Decisions")
        InspectorSectionHeading("Sections") {
            Button("Find Sections") {}.buttonStyle(PillButtonStyle())
        }
        VStack(alignment: .leading, spacing: 8) {
            TalkTimeBar(fraction: 0.62, slot: 0)
            TalkTimeBar(fraction: 0.3, slot: 1)
            TalkTimeBar(fraction: 0.08, slot: nil)
        }
        .frame(width: 220)
    }
    .padding(16)
    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    .glassWash()
}
