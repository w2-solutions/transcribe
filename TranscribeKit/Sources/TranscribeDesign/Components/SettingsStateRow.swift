import SwiftUI

/// A Settings row with its state (redesign of 2026-12-16, `settings-redesign.md`; boards S-iPhone-Settings and
/// S-Mac-Overview): "iCloud" / "On · Up to date", the state in amber (`warningText`) when it is a problem ("On ·
/// Paused", "Not signed in"). The kit's row model is `SettingsOverviewRow`; this only draws it. Not a button: the caller
/// wraps it in a navigation link or button.
///
/// | Style | Leading | Title | State | Where |
/// |---|---|---|---|---|
/// | `.row` (default) | a 30 pt `IconTile` (neutral; none on the Mac) | 16 pt medium (Mac 13 regular) | under the title, 13 pt (Mac: at the right, 13 pt) | the area rows under the card; the Mac Overview's state rows |
/// | `.step(isLast:)` | a 32 pt (Mac 28) accent-tinted circle with the symbol in accent text, a 2 pt line down to the next step unless last | 16 pt semibold (Mac 14) | under the title, 13 pt (Mac 12) | the steps of "Where your recordings are" |
///
/// Rows sit in a `ListCard` (which pads them 16 / 14); steps sit in the "Where" card (padding 16). Both have a chevron
/// unless `showsChevron` is false. For VoiceOver the row is one element: the title, then the state as its value (so a
/// UI test reads `settings.row.<name>`'s state from its value).
public struct SettingsStateRow: View {
    public typealias Style = SettingsStateRowStyle

    let systemImage: String?
    let title: String
    let state: String
    let isProblem: Bool
    let showsChevron: Bool
    let style: Style
    let id: String?

    public init(systemImage: String? = nil, title: String, state: String, isProblem: Bool = false,
                showsChevron: Bool = true, style: Style = .row, id: String? = nil) {
        self.systemImage = systemImage; self.title = title; self.state = state; self.isProblem = isProblem
        self.showsChevron = showsChevron; self.style = style; self.id = id
    }

    private var stateColour: Color { isProblem ? DS.Colour.warningText : DS.Colour.secondary }

    public var body: some View {
        Group {
            switch style {
            case .row: row
            case .step(let isLast): step(isLast: isLast)
            }
        }
        .contentShape(Rectangle())
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(title)
        .accessibilityValue(state)
        .modifier(OptionalAccessibilityID(id: id))
    }

    // MARK: Row

    #if os(macOS)
    private var row: some View {
        HStack(spacing: 10) {
            Text(title)
                .font(.system(size: 13))
                .foregroundStyle(DS.Colour.ink)
                .frame(maxWidth: .infinity, alignment: .leading)
            Text(state)
                .font(.system(size: 13))
                .foregroundStyle(stateColour)
                .multilineTextAlignment(.trailing)
                .lineLimit(2)
            if showsChevron { chevron }
        }
        .padding(.vertical, 6)
        .frame(minHeight: 40)
    }
    #else
    private var row: some View {
        HStack(spacing: 12) {
            if let systemImage {
                IconTile(systemImage: systemImage, tint: .neutral)
            }
            VStack(alignment: .leading, spacing: 1) {
                Text(title)
                    .scaledFont(size: 16, weight: .medium, relativeTo: .callout)
                    .foregroundStyle(DS.Colour.ink)
                    .fixedSize(horizontal: false, vertical: true)
                Text(state)
                    .font(DS.Typo.meta)
                    .foregroundStyle(stateColour)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            if showsChevron { chevron }
        }
        .padding(.vertical, 8)
        .frame(minHeight: DS.Size.settingsRow)
    }
    #endif

    // MARK: Step

    #if os(macOS)
    private static let stepCircle: CGFloat = 28
    private static let stepGlyph: CGFloat = 16
    private static let stepSpacing: CGFloat = 10
    private static let stepBottom: CGFloat = 12
    private static let stepChevronTop: CGFloat = 7
    #else
    private static let stepCircle: CGFloat = 32
    private static let stepGlyph: CGFloat = 18
    private static let stepSpacing: CGFloat = 12
    private static let stepBottom: CGFloat = 14
    private static let stepChevronTop: CGFloat = 8
    #endif

    private func step(isLast: Bool) -> some View {
        HStack(alignment: .top, spacing: Self.stepSpacing) {
            VStack(spacing: 4) {
                Circle()
                    .fill(DS.Colour.accentFill)
                    .frame(width: Self.stepCircle, height: Self.stepCircle)
                    .overlay {
                        if let systemImage {
                            Image(systemName: systemImage)
                                .resizable()
                                .scaledToFit()
                                .fontWeight(.medium)
                                .frame(width: Self.stepGlyph, height: Self.stepGlyph)
                                .foregroundStyle(DS.Colour.accentText)
                        }
                    }
                if !isLast {
                    RoundedRectangle(cornerRadius: 1, style: .continuous)
                        .fill(DS.Colour.rail)
                        .frame(width: 2)
                        .frame(minHeight: 8, maxHeight: .infinity)
                }
            }
            VStack(alignment: .leading, spacing: 1) {
                Text(title)
                    .modifier(StepTitleFont())
                    .foregroundStyle(DS.Colour.ink)
                    .fixedSize(horizontal: false, vertical: true)
                Text(state)
                    .modifier(StepStateFont())
                    .foregroundStyle(stateColour)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(.bottom, isLast ? 0 : Self.stepBottom)
            .frame(maxWidth: .infinity, alignment: .leading)
            if showsChevron {
                chevron.padding(.top, Self.stepChevronTop)
            }
        }
        // The line runs the full height of the step's text: the stack takes its ideal height and gives it to the line.
        .fixedSize(horizontal: false, vertical: true)
    }

    private var chevron: some View {
        Image(systemName: "chevron.right")
            .font(.system(size: Self.chevronSize, weight: .semibold))
            .foregroundStyle(DS.Colour.chevron)
    }

    #if os(macOS)
    private static let chevronSize: CGFloat = 11
    #else
    private static let chevronSize: CGFloat = 14
    #endif
}

/// `SettingsStateRow.Style`.
public enum SettingsStateRowStyle: Sendable, Equatable {
    /// An area row: icon tile, title, state under it.
    case row
    /// A step of "Where your recordings are"; `isLast` leaves out the line to the next step.
    case step(isLast: Bool)
}

private struct StepTitleFont: ViewModifier {
    func body(content: Content) -> some View {
        #if os(macOS)
        content.font(.system(size: 14, weight: .semibold))
        #else
        content.scaledFont(size: 16, weight: .semibold, relativeTo: .callout)
        #endif
    }
}

private struct StepStateFont: ViewModifier {
    func body(content: Content) -> some View {
        #if os(macOS)
        content.font(.system(size: 12))
        #else
        content.font(DS.Typo.meta)
        #endif
    }
}

#Preview("Settings state rows") {
    ScrollView {
        VStack(alignment: .leading, spacing: 10) {
            VStack(alignment: .leading, spacing: 14) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Where your recordings are").font(.callout.bold())
                    Text("This iPhone, your iCloud and people you share with").font(.footnote)
                        .foregroundStyle(DS.Colour.secondary)
                }
                VStack(alignment: .leading, spacing: 4) {
                    SettingsStateRow(systemImage: "iphone", title: "This iPhone",
                                     state: "All audio is processed on this device.", style: .step(isLast: false))
                    SettingsStateRow(systemImage: "icloud", title: "iCloud", state: "On · Paused", isProblem: true,
                                     style: .step(isLast: false))
                    SettingsStateRow(systemImage: "person.2", title: "Sharing", state: "2 people · Receiving from Sam",
                                     style: .step(isLast: true))
                }
            }
            .padding(16)
            .surfaceCard(radius: DS.Radius.nowCard)
            ListCard {
                SettingsStateRow(systemImage: "ear", title: "Always-on listening", state: "Listening")
                SettingsStateRow(systemImage: "waveform", title: "Recording", state: "Language and speakers")
                SettingsStateRow(systemImage: "info.circle", title: "About", state: "Version 0.8.0")
            }
        }
        .padding(16)
    }
    .screenBackground()
}
