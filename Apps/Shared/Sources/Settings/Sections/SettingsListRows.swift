import SwiftUI
import TranscribeCore
import TranscribeDesign
import TranscribeKit

// The redesigned Settings pages' rows (redesign of 2026-12-16, `settings-redesign.md` "As built (tranche 2.10)";
// boards S-iPhone-* and S-Mac-*): plain rows inside the kit's `ListCard` (which insets them 16 / 14, Mac 12), no icon
// tiles, the title 16 pt regular with its value 15 pt secondary at the right (Mac 13 pt), 52 pt high (Mac 40).
//
// The shared sections (`SyncSettingsSection`, `SharingSettingsSection`, `SpeakersSettingsSection`, …) draw only these
// since tranche 3c (2026-12-16): the iPhone's pages and the Mac's sidebar window both use the redesign, so the old
// cards and the `settingsRedesign` environment flag that chose between them are gone. Every control keeps its
// accessibility id.

/// Row metrics for the redesign's Settings rows.
enum SettingsListMetrics {
    #if os(macOS)
    static let minHeight: CGFloat = 40
    static let verticalPadding: CGFloat = 6
    static let spacing: CGFloat = 10
    /// Between the cards, headings and footnotes of a page.
    static let pageSpacing: CGFloat = 10
    #else
    static let minHeight: CGFloat = DS.Size.settingsRow
    static let verticalPadding: CGFloat = 8
    static let spacing: CGFloat = 12
    static let pageSpacing: CGFloat = 10
    #endif
}

/// 16 pt regular row title (Mac 13), scaling with Dynamic Type on the iPhone.
struct SettingsListTitleFont: ViewModifier {
    func body(content: Content) -> some View {
        #if os(macOS)
        content.font(.system(size: 13))
        #else
        content.scaledFont(size: 16, relativeTo: .callout)
        #endif
    }
}

/// 15 pt value at a row's right (Mac 13).
struct SettingsListValueFont: ViewModifier {
    func body(content: Content) -> some View {
        #if os(macOS)
        content.font(.system(size: 13))
        #else
        content.scaledFont(size: 15, relativeTo: .subheadline)
        #endif
    }
}

/// 13 pt subtitle under a row's title (Mac 12).
struct SettingsListSubtitleFont: ViewModifier {
    func body(content: Content) -> some View {
        #if os(macOS)
        content.font(.system(size: 12))
        #else
        content.font(DS.Typo.meta)
        #endif
    }
}

/// A row: an optional leading view (a person's disc), the title with an optional subtitle under it, the value at the
/// right and an accessory (a chevron for a pushed page, up-and-down chevrons for a menu). Not a button: wrap it in
/// one (`.buttonStyle(.plain)`) or a menu's label. At an accessibility text size, or when the value does not fit
/// beside the title, the value goes under the title instead of being cut.
struct SettingsListRow<Leading: View>: View {
    enum Accessory { case chevron, menu, none }

    let title: String
    let subtitle: String?
    let value: String?
    let accessory: Accessory
    let titleColour: Color
    let valueColour: Color
    let leading: Leading

    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    init(_ title: String, subtitle: String? = nil, value: String? = nil, accessory: Accessory = .none,
         titleColour: Color = DS.Colour.ink, valueColour: Color = DS.Colour.secondary,
         @ViewBuilder leading: () -> Leading) {
        self.title = title; self.subtitle = subtitle; self.value = value; self.accessory = accessory
        self.titleColour = titleColour; self.valueColour = valueColour; self.leading = leading()
    }

    var body: some View {
        HStack(spacing: SettingsListMetrics.spacing) {
            leading
            if dynamicTypeSize.isAccessibilitySize {
                stacked
            } else {
                ViewThatFits(in: .horizontal) {
                    sideBySide
                    stacked
                }
            }
            accessoryView
        }
        .padding(.vertical, SettingsListMetrics.verticalPadding)
        .frame(minHeight: SettingsListMetrics.minHeight)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }

    private var titles: some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(title)
                .modifier(SettingsListTitleFont())
                .foregroundStyle(titleColour)
                .fixedSize(horizontal: false, vertical: true)
            if let subtitle, !subtitle.isEmpty {
                Text(subtitle)
                    .modifier(SettingsListSubtitleFont())
                    .foregroundStyle(DS.Colour.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private var sideBySide: some View {
        HStack(spacing: 8) {
            titles
            Spacer(minLength: 8)
            if let value {
                Text(value)
                    .modifier(SettingsListValueFont())
                    .foregroundStyle(valueColour)
                    .lineLimit(1)
                    .fixedSize()
            }
        }
    }

    private var stacked: some View {
        VStack(alignment: .leading, spacing: 2) {
            titles
            if let value {
                Text(value)
                    .modifier(SettingsListValueFont())
                    .foregroundStyle(valueColour)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    @ViewBuilder private var accessoryView: some View {
        switch accessory {
        case .chevron:
            Image(systemName: "chevron.right")
                .font(.system(size: Self.chevronSize, weight: .semibold))
                .foregroundStyle(DS.Colour.chevron)
                .accessibilityHidden(true)
        case .menu:
            Image(systemName: "chevron.up.chevron.down")
                .font(.system(size: Self.chevronSize - 1, weight: .semibold))
                .foregroundStyle(DS.Colour.secondary)
                .accessibilityHidden(true)
        case .none:
            EmptyView()
        }
    }

    #if os(macOS)
    private static var chevronSize: CGFloat { 11 }
    #else
    private static var chevronSize: CGFloat { 14 }
    #endif
}

extension SettingsListRow where Leading == EmptyView {
    init(_ title: String, subtitle: String? = nil, value: String? = nil, accessory: Accessory = .none,
         titleColour: Color = DS.Colour.ink, valueColour: Color = DS.Colour.secondary) {
        self.init(title, subtitle: subtitle, value: value, accessory: accessory, titleColour: titleColour,
                  valueColour: valueColour) { EmptyView() }
    }
}

/// A switch row: the title (with an optional line under it, the glass build's boards), the switch at the right. Put
/// the control's id on this view. The line under the title is the switch's VoiceOver hint, not part of its label.
struct SettingsListToggle: View {
    let title: String
    @Binding var isOn: Bool
    var isEnabled = true
    var subtitle: String? = nil

    var body: some View {
        Toggle(isOn: $isOn) {
            VStack(alignment: .leading, spacing: 1) {
                Text(title)
                    .modifier(SettingsListTitleFont())
                    .foregroundStyle(DS.Colour.ink)
                    .fixedSize(horizontal: false, vertical: true)
                if let subtitle, !subtitle.isEmpty {
                    Text(subtitle)
                        .modifier(SettingsListSubtitleFont())
                        .foregroundStyle(DS.Colour.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityHidden(true)
                }
            }
            #if os(macOS)
            .frame(maxWidth: .infinity, alignment: .leading)
            #endif
        }
        .toggleStyle(.switch)
        #if os(macOS)
        .controlSize(.small)
        #endif
        .tint(DS.Colour.accent)
        .padding(.vertical, SettingsListMetrics.verticalPadding)
        .frame(minHeight: SettingsListMetrics.minHeight)
        .disabled(!isEnabled)
        .opacity(isEnabled ? 1 : 0.5)
        .accessibilityHint(subtitle ?? "")
    }
}

/// An action row's label: the title alone in accent text ("Copy sync log", "Add Person…"), red for a destructive one
/// ("Remove iCloud Copy…", "Stop Sharing with Sam…"), with an optional leading symbol. Wrap it in a `Button`.
struct SettingsListAction: View {
    enum Role { case accent, destructive, disabled }

    let title: String
    var systemImage: String? = nil
    var role: Role = .accent

    var body: some View {
        HStack(spacing: Self.spacing) {
            if let systemImage {
                Image(systemName: systemImage)
                    .font(.system(size: Self.symbolSize, weight: .semibold))
                    // The Mac's rows above have a 24 pt disc: the same column, so the words share its edge.
                    .frame(width: Self.symbolWidth)
                    .accessibilityHidden(true)
            }
            Text(title)
                .modifier(SettingsListTitleFont())
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
        }
        .foregroundStyle(colour)
        .padding(.vertical, SettingsListMetrics.verticalPadding)
        .frame(minHeight: SettingsListMetrics.minHeight)
        .contentShape(Rectangle())
    }

    #if os(macOS)
    private static let spacing = SettingsListMetrics.spacing
    private static let symbolSize: CGFloat = 13
    private static let symbolWidth: CGFloat? = 24
    #else
    private static let spacing: CGFloat = 8
    private static let symbolSize: CGFloat = 15
    private static let symbolWidth: CGFloat? = nil
    #endif

    private var colour: Color {
        switch role {
        case .accent: DS.Colour.accentText
        case .destructive: DS.Colour.destructive
        case .disabled: DS.Colour.secondary
        }
    }
}

/// A status line in a card: a small symbol and the text ("Up to date · 2 min ago", "Audio waits for Wi-Fi · 3
/// recordings", "Listening · last 48 min"). One element for VoiceOver, its label and value the text.
struct SettingsListStatus: View {
    let text: String
    let systemImage: String
    var tint: Color = DS.Colour.accentText
    var note: String? = nil
    var isSecondary = false

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: SettingsListMetrics.spacing) {
            Image(systemName: systemImage)
                .font(.system(size: Self.symbolSize, weight: .semibold))
                .foregroundStyle(tint)
                .frame(width: Self.symbolWidth)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(text)
                    .modifier(SettingsListTitleFont())
                    .foregroundStyle(isSecondary ? DS.Colour.secondary : DS.Colour.ink)
                    .fixedSize(horizontal: false, vertical: true)
                if let note {
                    Text(note)
                        .modifier(SettingsListSubtitleFont())
                        .foregroundStyle(DS.Colour.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.vertical, SettingsListMetrics.verticalPadding + 4)
        .frame(minHeight: SettingsListMetrics.minHeight)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel([text, note].compactMap { $0 }.joined(separator: ". "))
        .accessibilityValue(text)
    }

    #if os(macOS)
    private static let symbolSize: CGFloat = 12
    private static let symbolWidth: CGFloat = 16
    #else
    private static let symbolSize: CGFloat = 15
    private static let symbolWidth: CGFloat = 22
    #endif
}

/// A pill button inside a card (the iCloud page's "Sync Now" and "Sync Audio Now", side by side): 44 high, accent tint
/// on a 10 % accent fill (Mac: a capsule 28 high, as the kit's `PillButtonStyle` on the Overview and the glass boards'
/// Copy, Install and Sync Now; a grey fill, ink text). `isDestructive` draws its title in red (the Mac's "Remove
/// iCloud Copy…", on the faint destructive fill).
struct SettingsPillButtonStyle: ButtonStyle {
    var isDestructive = false

    func makeBody(configuration: Configuration) -> some View {
        #if os(macOS)
        configuration.label
            .font(.system(size: 13, weight: .medium))
            .foregroundStyle(isDestructive ? DS.Colour.destructive : DS.Colour.ink)
            .lineLimit(1)
            .padding(.horizontal, 12)
            .frame(height: 28)
            .background(Capsule(style: .continuous)
                .fill(isDestructive ? DS.Colour.destructiveFill : DS.Colour.neutralFill))
            .contentShape(Capsule())
            .opacity(configuration.isPressed ? 0.6 : 1)
        #else
        configuration.label
            .scaledFont(size: 15, weight: .semibold, relativeTo: .subheadline)
            .foregroundStyle(isDestructive ? DS.Colour.destructive : DS.Colour.accentText)
            .lineLimit(1)
            .minimumScaleFactor(0.8)
            .frame(maxWidth: .infinity, minHeight: 44)
            .background(Capsule().fill(DS.Colour.accentFill))
            .opacity(configuration.isPressed ? 0.6 : 1)
        #endif
    }
}

/// A footnote under a card in the redesign: plain (`ListFootnote`), or cut with "More" (`MoreText`) when the split has
/// a rest.
struct SettingsListFootnote: View {
    let split: SettingsFootnoteSplit
    var id: String? = nil

    init(_ split: SettingsFootnoteSplit, id: String? = nil) { self.split = split; self.id = id }
    init(_ text: String, id: String? = nil) { self.split = SettingsFootnoteSplit(text: text); self.id = id }

    var body: some View {
        if let more = split.more, !more.isEmpty {
            MoreText(split.text, more: more, id: id)
        } else {
            ListFootnote(split.text, id: id)
        }
    }
}

/// A page of the redesigned Settings: a scroll view of cards, headings and footnotes 10 pt apart, on the ground, with
/// the page's name as its inline title and `AX.Settings.screen` as its id (as every Settings page has).
struct SettingsListPage<Content: View>: View {
    let title: String
    let content: Content

    init(_ title: String, @ViewBuilder content: () -> Content) { self.title = title; self.content = content() }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: SettingsListMetrics.pageSpacing) {
                content
            }
            .padding(.horizontal, DS.Space.screenInset)
            .padding(.top, 10)
            .padding(.bottom, 24)
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier(AX.Settings.screen)
        .navigationTitle(title)
        .inlineNavigationTitle()
        .screenBackground()
    }
}
