import SwiftUI

public struct IconTile: View {
    public enum Tint: Sendable { case neutral, accent }   // neutralFill + ink / accentFill + accentText
    let systemImage: String
    let tint: Tint
    public init(systemImage: String, tint: Tint) { self.systemImage = systemImage; self.tint = tint }   // 30 pt, radius 8, 16 pt symbol

    public var body: some View {
        RoundedRectangle(cornerRadius: DS.Radius.iconTile, style: .continuous)
            .fill(tint == .accent ? DS.Colour.accentFill : DS.Colour.neutralFill)
            .frame(width: DS.Size.iconTile, height: DS.Size.iconTile)
            .overlay {
                // Fitted into the mockup's 18 pt glyph box, so wide symbols keep a 6 pt margin in the tile.
                Image(systemName: systemImage)
                    .resizable()
                    .scaledToFit()
                    .fontWeight(.medium)
                    .frame(width: 18, height: 18)
                    .foregroundStyle(tint == .accent ? DS.Colour.accentText : DS.Colour.ink)
            }
            .accessibilityHidden(true)
    }
}

/// Row metrics. The iPhone keeps its touch-sized rows; the Mac uses a desktop density (a Settings tab hosts these
/// cards in a 600 pt pane): rows 36 pt, no icon tiles, 12 pt insets, a radius-12 card without a shadow.
enum SettingsDensity {
    #if os(macOS)
    static let rowHeight: CGFloat = 36
    static let leading: CGFloat = 12, trailing: CGFloat = 12
    static let dividerLeading: CGFloat = 12, dividerTrailing: CGFloat = 12
    static let cardRadius: CGFloat = 12
    static let showsIconTiles = false
    #else
    static let rowHeight: CGFloat = DS.Size.settingsRow
    static let leading: CGFloat = 16, trailing: CGFloat = 14
    static let dividerLeading: CGFloat = 58, dividerTrailing: CGFloat = 0
    static let cardRadius: CGFloat = DS.Radius.card
    static let showsIconTiles = true
    #endif
}

public struct SettingsCard<Content: View>: View {
    /// iPhone: plain card radius 28, rows separated by dividers inset to the text column (58 pt).
    /// Mac: radius 12, no shadow, dividers inset 12 on both sides.
    let content: Content
    public init(@ViewBuilder content: () -> Content) { self.content = content() }

    public var body: some View {
        VStack(spacing: 0) {
            Group(subviews: content) { subviews in
                ForEach(subviews) { subview in
                    if subview.id != subviews.first?.id {
                        Rectangle().fill(DS.Colour.divider).frame(height: 1)
                            .padding(.leading, SettingsDensity.dividerLeading)
                            .padding(.trailing, SettingsDensity.dividerTrailing)
                    }
                    subview
                }
            }
        }
        #if os(macOS)
        .background {
            let shape = RoundedRectangle(cornerRadius: SettingsDensity.cardRadius, style: .continuous)
            shape.fill(DS.Colour.cardFill)
                .overlay { shape.strokeBorder(DS.Colour.divider, lineWidth: 1) }
        }
        #else
        .cardSurface(padding: EdgeInsets())
        #endif
    }
}

public struct ToggleRow: View {
    let systemImage: String
    let tint: IconTile.Tint
    let title: String
    @Binding var isOn: Bool
    let isEnabled: Bool

    public init(systemImage: String, tint: IconTile.Tint, title: String, isOn: Binding<Bool>, isEnabled: Bool = true) {
        self.systemImage = systemImage; self.tint = tint; self.title = title; self._isOn = isOn; self.isEnabled = isEnabled
    }

    public var body: some View {
        Toggle(isOn: $isOn) {
            HStack(spacing: 12) {
                if SettingsDensity.showsIconTiles { IconTile(systemImage: systemImage, tint: tint) }
                Text(title).font(DS.Typo.rowTitle).tracking(-0.2).foregroundStyle(DS.Colour.ink)
            }
            #if os(macOS)
            // The Mac's switch sits right beside its label; push it to the trailing edge as on iOS.
            .frame(maxWidth: .infinity, alignment: .leading)
            #endif
        }
        .toggleStyle(.switch)
        .tint(DS.Colour.accent)
        .padding(.leading, SettingsDensity.leading)
        .padding(.trailing, SettingsDensity.trailing)
        .frame(minHeight: SettingsDensity.rowHeight)
        .disabled(!isEnabled)
        .opacity(isEnabled ? 1 : 0.5)
    }
}

public struct ValueRow: View {
    public enum Accessory: Sendable { case chevron, none, dots([Int]), menu }   // menu: up/down chevron (pop-up menu rows)   // dots: overlapping 10 pt slot dots with 2 pt white ring
    let systemImage: String
    let tint: IconTile.Tint
    let title: String
    let value: String?
    let accessory: Accessory
    let titleColor: Color

    public init(systemImage: String, tint: IconTile.Tint, title: String, value: String?, accessory: Accessory = .chevron,
                titleColor: Color = DS.Colour.ink) {
        self.systemImage = systemImage; self.tint = tint; self.title = title; self.value = value
        self.accessory = accessory; self.titleColor = titleColor
    }

    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    public var body: some View {
        HStack(spacing: 12) {
            if SettingsDensity.showsIconTiles { IconTile(systemImage: systemImage, tint: tint) }
            // Title and value side by side while both fit on one line; otherwise (a long title, a long value, or any
            // accessibility text size) the value goes under the title and both wrap instead of truncating.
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
        .padding(.leading, SettingsDensity.leading)
        .padding(.trailing, SettingsDensity.trailing)
        .frame(minHeight: SettingsDensity.rowHeight)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }

    private var titleText: some View {
        Text(title).font(DS.Typo.rowTitle).tracking(-0.2).foregroundStyle(titleColor)
    }

    private var sideBySide: some View {
        HStack(spacing: 8) {
            titleText.lineLimit(1).fixedSize()
            Spacer(minLength: 8)
            dots
            if let value {
                Text(value).font(.callout).foregroundStyle(DS.Colour.secondary).lineLimit(1).fixedSize()
            }
        }
    }

    private var stacked: some View {
        HStack(spacing: 8) {
            VStack(alignment: .leading, spacing: 2) {
                titleText.fixedSize(horizontal: false, vertical: true)
                if let value {
                    Text(value).font(.callout).foregroundStyle(DS.Colour.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .padding(.vertical, 8)
            Spacer(minLength: 8)
            dots
        }
    }

    @ViewBuilder private var dots: some View {
        if case .dots(let slots) = accessory, !slots.isEmpty {
            HStack(spacing: -2) {
                ForEach(Array(slots.enumerated()), id: \.offset) { _, slot in
                    Circle().fill(SpeakerPalette.colour(slot: slot).dot)
                        .frame(width: 10, height: 10)
                        .overlay { Circle().stroke(Color.white, lineWidth: 2) }
                }
            }
        }
    }

    @ViewBuilder private var accessoryView: some View {
        switch accessory {
        case .chevron, .dots:
            Image(systemName: "chevron.right").font(.system(size: 14, weight: .semibold)).foregroundStyle(DS.Colour.chevron)
        case .menu:
            Image(systemName: "chevron.up.chevron.down").font(.system(size: 13, weight: .semibold)).foregroundStyle(DS.Colour.secondary)
        case .none:
            EmptyView()
        }
    }
}

#Preview("Settings rows") {
    @Previewable @State var identify = true
    @Previewable @State var recognise = true
    VStack(alignment: .leading, spacing: 6) {
        SectionHeader("Speakers", badge: "New")
        SettingsCard {
            ToggleRow(systemImage: "person.2.wave.2", tint: .accent, title: "Identify speakers", isOn: $identify)
            ToggleRow(systemImage: "person.crop.circle.badge.checkmark", tint: .accent, title: "Recognise saved voices",
                      isOn: $recognise, isEnabled: identify)
            ValueRow(systemImage: "person.2", tint: .accent, title: "Voices", value: "2 saved", accessory: .dots([0, 1]))
            ValueRow(systemImage: "clock", tint: .accent, title: "Run", value: "After recording", accessory: .none)
        }
    }
    .padding(16)
    .screenBackground()
}
