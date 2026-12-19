import SwiftUI

/// The Now card's surface (redesign of 2026-12-16, `home-timeline.md` "The Now card"; boards Main, A2-Now-states and
/// A2-Mac): what is live or waiting, at the top of Recordings.
///
/// | Tone | Fill | Text | Second line | Controls | Shadow |
/// |---|---|---|---|---|---|
/// | `.recording` | `recordStrong` (#C8363C) | white | white | — | none |
/// | `.ink` (listening, Keep going) | `nowInk` (ink; a raised charcoal in dark mode) | white | 74 % white | 14 % white pills, 12 % white round button | 0, 10, blur 24, 22 % ink |
/// | `.grey` (always-on paused) | `nowGrey` (8 % ink) | ink | secondary | neutral | none |
/// | `.white` (setup, import, a notice alone) | `surface` | ink | secondary | neutral | the soft card shadow |
///
/// iPhone: radius 24, padding 14 (16 leading). Mac: radius 16, padding 12 (14 leading). The content is the caller's
/// (`NowCardHeading`, `NowCardPillButton`, `NowCardRoundButton`, `NowCardDivider` take their colours from the tone);
/// on `.recording` and `.ink` it is drawn in the dark appearance, so system controls inside read on the dark fill.
/// Plain surface, not glass.
public struct NowCardShell<Content: View>: View {
    public typealias Tone = NowCardTone

    let tone: Tone
    let content: Content

    public init(tone: Tone, @ViewBuilder content: () -> Content) {
        self.tone = tone; self.content = content()
    }

    #if os(macOS)
    private static var insets: EdgeInsets { EdgeInsets(top: 12, leading: 14, bottom: 12, trailing: 12) }
    #else
    private static var insets: EdgeInsets { EdgeInsets(top: 14, leading: 16, bottom: 14, trailing: 14) }
    #endif

    public var body: some View {
        let shape = RoundedRectangle(cornerRadius: DS.Radius.nowCard, style: .continuous)
        content
            .foregroundStyle(tone.foreground)
            .environment(\.nowCardTone, tone)
            .modifier(DarkContent(isDark: tone.isDark))
            .padding(Self.insets)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background {
                switch tone {
                case .ink:
                    shape.fill(tone.fill)
                        .shadow(color: Color(hex: 0x0E1116).opacity(0.22), radius: 12, x: 0, y: 10)
                case .white:
                    shape.fill(tone.fill)
                        .shadow(color: DS.Colour.shadow.opacity(0.06), radius: 5, x: 0, y: 2)
                case .recording, .grey:
                    shape.fill(tone.fill)
                }
            }
            .contentShape(shape)
    }
}

/// The Now card's look (`NowCardShell.Tone`): a red card while recording, ink while listening or keeping, grey while
/// paused, white for setup, import and notices.
public enum NowCardTone: Sendable, Equatable {
    case recording, ink, grey, white

    /// The card's fill.
    public var fill: Color {
        switch self {
        case .recording: DS.Colour.recordStrong
        case .ink: DS.Colour.nowInk
        case .grey: DS.Colour.nowGrey
        case .white: DS.Colour.surface
        }
    }

    /// Titles, the elapsed time and the pills' text.
    public var foreground: Color {
        isDark ? Color.white : DS.Colour.ink
    }

    /// The second line ("Last 48 min kept on this iPhone"): 74 % white on ink, white on red (the red is too light for
    /// a dimmed white), secondary on grey and white.
    public var secondary: Color {
        switch self {
        case .recording: Color.white
        case .ink: DS.Colour.onDarkSecondary
        case .grey, .white: DS.Colour.secondary
        }
    }

    /// The pills ("5 min", "15 min", "All 48"): 14 % white on the dark cards, `neutralFill` on the light ones.
    public var controlFill: Color {
        isDark ? Color.white.opacity(0.14) : DS.Colour.neutralFill
    }

    /// The round options button: 12 % white on the dark cards.
    public var roundFill: Color {
        isDark ? Color.white.opacity(0.12) : DS.Colour.neutralFill
    }

    /// The hairline above a notice line: 16 % white on the dark cards, `divider` on the light ones.
    public var divider: Color {
        isDark ? Color.white.opacity(0.16) : DS.Colour.divider
    }

    /// True for the red and ink cards, which carry white text.
    public var isDark: Bool { self == .recording || self == .ink }
}

extension EnvironmentValues {
    /// The tone of the Now card around a view (`NowCardShell` sets it), so its controls pick their colours.
    @Entry var nowCardTone: NowCardTone = .white
}

private struct DarkContent: ViewModifier {
    let isDark: Bool
    func body(content: Content) -> some View {
        if isDark { content.environment(\.colorScheme, .dark) } else { content }
    }
}

// MARK: - Controls on the card

/// The card's two lines: the state ("Listening", 16 pt semibold; Mac 14) and its detail ("Last 48 min kept on this
/// iPhone", 13 pt in the tone's second-line colour; Mac 12). `titleColour` overrides the title's (amber for "Speech
/// models couldn't load").
public struct NowCardHeading: View {
    let title: String
    let detail: String?
    let titleColour: Color?
    @Environment(\.nowCardTone) private var tone

    public init(_ title: String, detail: String? = nil, titleColour: Color? = nil) {
        self.title = title; self.detail = detail; self.titleColour = titleColour
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(title)
                .modifier(NowFont(iPhone: 16, mac: 14, weight: .semibold, style: .callout))
                .foregroundStyle(titleColour ?? tone.foreground)
                .fixedSize(horizontal: false, vertical: true)
            if let detail {
                Text(detail)
                    .modifier(NowFont(iPhone: 13, mac: 12, weight: .regular, style: .footnote))
                    .foregroundStyle(tone.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }
}

/// A pill on the card: "5 min", "15 min", "All 48" (the tone's control fill), or `prominent` for "Stop and save" (white
/// with ink text on the dark cards, ink with `onInk` text on the light ones). 44 high, 14 pt semibold (Mac 28 high,
/// 13 pt). `fillsWidth` shares the row equally with its neighbours, as the Save pills do.
public struct NowCardPillButton: View {
    let title: String
    let prominent: Bool
    let fillsWidth: Bool
    let id: String?
    let action: () -> Void
    @Environment(\.nowCardTone) private var tone
    @Environment(\.isEnabled) private var isEnabled

    public init(_ title: String, prominent: Bool = false, fillsWidth: Bool = false, id: String? = nil,
                action: @escaping () -> Void) {
        self.title = title; self.prominent = prominent; self.fillsWidth = fillsWidth; self.id = id; self.action = action
    }

    #if os(macOS)
    private static let height: CGFloat = 28
    #else
    private static let height: CGFloat = 44
    #endif

    private var fill: Color {
        guard prominent else { return tone.controlFill }
        return tone.isDark ? Color.white : DS.Colour.ink
    }

    private var text: Color {
        guard prominent else { return tone.foreground }
        return tone.isDark ? Color(hex: 0x0E1116) : DS.Colour.onInk
    }

    public var body: some View {
        Button(action: action) {
            Text(title)
                .modifier(NowFont(iPhone: 14, mac: 13, weight: .semibold, style: .subheadline))
                .foregroundStyle(text)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
                .padding(.horizontal, fillsWidth ? 8 : 16)
                .frame(maxWidth: fillsWidth ? .infinity : nil)
                .frame(minHeight: Self.height)
                .background { Capsule(style: .continuous).fill(fill) }
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .opacity(isEnabled ? 1 : 0.5)
        .modifier(OptionalAccessibilityID(id: id))
    }
}

/// The card's round button ("Always-on options", ⋯): 44 pt (Mac 28) in the tone's round fill.
public struct NowCardRoundButton: View {
    let systemImage: String
    let label: String
    let id: String?
    let action: () -> Void
    @Environment(\.nowCardTone) private var tone

    public init(systemImage: String = "ellipsis", accessibilityLabel: String, id: String? = nil,
                action: @escaping () -> Void) {
        self.systemImage = systemImage; self.label = accessibilityLabel; self.id = id; self.action = action
    }

    #if os(macOS)
    private static let diameter: CGFloat = 28
    private static let glyph: CGFloat = 13
    #else
    private static let diameter: CGFloat = 44
    private static let glyph: CGFloat = 18
    #endif

    public var body: some View {
        Button(action: action) {
            Image(systemName: systemImage)
                .font(.system(size: Self.glyph, weight: .semibold))
                .foregroundStyle(tone.foreground)
                .frame(width: Self.diameter, height: Self.diameter)
                .background { Circle().fill(tone.roundFill) }
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
        .modifier(OptionalAccessibilityID(id: id))
    }
}

/// The hairline above the card's notice line, in the tone's divider colour.
public struct NowCardDivider: View {
    @Environment(\.nowCardTone) private var tone
    public init() {}
    public var body: some View {
        Rectangle().fill(tone.divider).frame(height: 1).accessibilityHidden(true)
    }
}

/// A fixed size on the Mac; on the iPhone a size that follows Dynamic Type next to `style`.
struct NowFont: ViewModifier {
    let iPhone: CGFloat
    let mac: CGFloat
    let weight: Font.Weight
    let style: Font.TextStyle

    func body(content: Content) -> some View {
        #if os(macOS)
        content.font(.system(size: mac, weight: weight))
        #else
        content.scaledFont(size: iPhone, weight: weight, relativeTo: style)
        #endif
    }
}

#Preview("Now card tones") {
    ScrollView {
        VStack(spacing: 14) {
            NowCardShell(tone: .ink) {
                VStack(alignment: .leading, spacing: 12) {
                    HStack(spacing: 12) {
                        Image(systemName: "waveform").font(.title2)
                        NowCardHeading("Listening", detail: "Last 48 min kept on this iPhone")
                        NowCardRoundButton(accessibilityLabel: "Always-on options") {}
                    }
                    HStack(spacing: 8) {
                        Text("Save the last").font(.footnote).foregroundStyle(NowCardTone.ink.secondary)
                        NowCardPillButton("5 min", fillsWidth: true) {}
                        NowCardPillButton("15 min", fillsWidth: true) {}
                        NowCardPillButton("All 48", fillsWidth: true) {}
                    }
                    NowCardDivider()
                    Label("iCloud sync paused", systemImage: "exclamationmark.icloud").font(.subheadline.weight(.semibold))
                }
            }
            NowCardShell(tone: .ink) {
                HStack(spacing: 12) {
                    NowCardHeading("Keep going", detail: "1 h 12 min kept")
                    NowCardPillButton("Stop and save", prominent: true) {}
                }
            }
            NowCardShell(tone: .recording) {
                HStack(spacing: 12) {
                    NowCardHeading("Recording", detail: "Always-on is paused")
                    Text("12:04").font(.headline).monospacedDigit()
                    Image(systemName: "chevron.right")
                }
            }
            NowCardShell(tone: .white) {
                VStack(alignment: .leading, spacing: 8) {
                    NowCardHeading("Getting ready on this iPhone",
                                   detail: "You can record now. Recordings are processed when setup finishes.")
                    ProgressView(value: 0.6).tint(DS.Colour.accent)
                }
            }
            NowCardShell(tone: .grey) {
                NowCardHeading("Paused · Low Power Mode")
            }
        }
        .padding(16)
    }
    .screenBackground()
}
