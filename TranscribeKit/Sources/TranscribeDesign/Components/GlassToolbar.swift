import SwiftUI

// The glass build's top-bar pieces (board Main, M-Search, M-RecordMenu; 2026-12-19): the toolbar group and its
// buttons, the record capsule, the search field's capsule and a filter's token. Sizes: Mac 36 pt groups with 28 pt
// buttons and 13 pt type; iPhone 44 pt groups with 36 pt buttons and 15 pt type.

enum GlassToolbarMetrics {
    #if os(macOS)
    static let buttonHeight: CGFloat = 28
    static let iconOnlyWidth: CGFloat = 30
    static let labelPadding: CGFloat = 10
    static let fontSize: CGFloat = 13
    static let iconSize: CGFloat = 14
    static let groupPadding: CGFloat = 4
    static let tokenHeight: CGFloat = 26
    static let tokenFont: CGFloat = 13
    static let tokenPadding: CGFloat = 10
    static let recordFont: CGFloat = 14
    static let recordLeading: CGFloat = 14
    static let recordTrailing: CGFloat = 14
    static let chevronWidth: CGFloat = 26
    static let searchPadding: CGFloat = 14
    static let searchIcon: CGFloat = 13
    #else
    static let buttonHeight: CGFloat = 36
    static let iconOnlyWidth: CGFloat = 40
    static let labelPadding: CGFloat = 12
    static let fontSize: CGFloat = 15
    static let iconSize: CGFloat = 17
    static let groupPadding: CGFloat = 4
    static let tokenHeight: CGFloat = 32
    static let tokenFont: CGFloat = 15
    static let tokenPadding: CGFloat = 12
    static let recordFont: CGFloat = 16
    static let recordLeading: CGFloat = 18
    static let recordTrailing: CGFloat = 18
    static let chevronWidth: CGFloat = 40
    static let searchPadding: CGFloat = 14
    static let searchIcon: CGFloat = 16
    #endif
}

/// One glass capsule holding a row of toolbar controls (board Main: "Share  Copy  ⋯", and the inspector toggle in a
/// group of its own): `GlassEffectContainer(spacing: 8)` (the form of `MacRecordControl`) round an `HStack(spacing: 2)`
/// drawn with `.glassEffect(.regular, in: .capsule)` (the form of `PlayerBar`), `GlassMetrics.groupHeight` high. Put
/// `GlassToolbarButton`s, or `Menu`s whose label is a `GlassToolbarLabel`, inside. Sets no accessibility id.
public struct GlassToolbarGroup<Content: View>: View {
    let content: Content

    public init(@ViewBuilder content: () -> Content) { self.content = content() }

    public var body: some View {
        GlassEffectContainer(spacing: 8) {
            HStack(spacing: 2) { content }
                .padding(.horizontal, GlassToolbarMetrics.groupPadding)
                .frame(height: GlassMetrics.groupHeight)
                .glassEffect(.regular, in: .capsule)
        }
    }
}

/// A plain button for use INSIDE a `GlassToolbarGroup` (no glass of its own): a symbol with an optional title, ink
/// on the group's glass; while `isOn` an accent tint fill with accent text (the inspector toggle while open). With no
/// title, `help` is its VoiceOver label; `help` is also the Mac's tooltip.
public struct GlassToolbarButton: View {
    let title: String?
    let systemImage: String
    let isOn: Bool
    let help: String?
    let id: String?
    let action: () -> Void

    public init(_ title: String? = nil, systemImage: String, isOn: Bool = false,
                help: String? = nil, id: String? = nil, action: @escaping () -> Void) {
        self.title = title; self.systemImage = systemImage; self.isOn = isOn
        self.help = help; self.id = id; self.action = action
    }

    public var body: some View {
        Button(action: action) {
            GlassToolbarLabel(title, systemImage: systemImage, isOn: isOn)
        }
        .buttonStyle(.plain)
        .modifier(OptionalHelp(text: help))
        .modifier(OptionalAccessibilityLabel(label: title ?? help))
        .accessibilityAddTraits(isOn ? .isSelected : [])
        .modifier(OptionalAccessibilityID(id: id))
    }
}

/// The face of a `GlassToolbarButton`, for a `Menu`'s label inside a `GlassToolbarGroup`:
/// `Menu { … } label: { GlassToolbarLabel("Share", systemImage: "square.and.arrow.up") }` with
/// `.menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden)`.
public struct GlassToolbarLabel: View {
    let title: String?
    let systemImage: String
    let isOn: Bool

    public init(_ title: String? = nil, systemImage: String, isOn: Bool = false) {
        self.title = title; self.systemImage = systemImage; self.isOn = isOn
    }

    public var body: some View {
        HStack(spacing: 6) {
            Image(systemName: systemImage)
                .font(.system(size: GlassToolbarMetrics.iconSize, weight: .medium))
            if let title {
                Text(title)
                    .font(.system(size: GlassToolbarMetrics.fontSize, weight: .medium))
                    .lineLimit(1)
                    .fixedSize()
            }
        }
        .foregroundStyle(isOn ? DS.Colour.accentText : DS.Colour.ink)
        .padding(.horizontal, title == nil ? 0 : GlassToolbarMetrics.labelPadding)
        .frame(minWidth: GlassToolbarMetrics.iconOnlyWidth)
        .frame(height: GlassToolbarMetrics.buttonHeight)
        .background {
            if isOn {
                Capsule(style: .continuous).fill(DS.Colour.accentFill)
            }
        }
        .contentShape(Capsule())
    }
}

/// The ONE record control of the Mac's top bar and the first-launch pane (boards Main, M-RecordMenu, M-Recording): a
/// red capsule (`DS.Colour.recordStrong`, which carries white text at 5:1; plain colour, not glass) with white text.
/// The left part runs `action`; the chevron at its right opens `menu`. While recording the caller passes
/// "Stop · 12:04" and `systemImage: "stop.fill"`, using the init without `menu` (no chevron), as does the first-launch
/// button. `keyCap` ("fn Z") is drawn after the title. `menuValue` is the menu's VoiceOver value (the chosen source);
/// `menuLabel` its label ("Record From"), by default the title followed by "options".
public struct RecordCapsule<MenuItems: View>: View {
    let title: String
    let systemImage: String
    let keyCap: String?
    let isEnabled: Bool
    let buttonID: String?
    let menuID: String?
    let menuValue: String?
    let menuLabel: String?
    let showsMenu: Bool
    let action: () -> Void
    let menuItems: MenuItems

    public init(title: String, systemImage: String = "circle.fill",
                keyCap: String? = nil, isEnabled: Bool = true, buttonID: String? = nil, menuID: String? = nil,
                menuValue: String? = nil, menuLabel: String? = nil,
                action: @escaping () -> Void, @ViewBuilder menu: () -> MenuItems) {
        self.init(title: title, systemImage: systemImage, keyCap: keyCap, isEnabled: isEnabled, buttonID: buttonID,
                  menuID: menuID, menuValue: menuValue, menuLabel: menuLabel, showsMenu: true, action: action,
                  menuItems: menu())
    }

    init(title: String, systemImage: String, keyCap: String?, isEnabled: Bool, buttonID: String?, menuID: String?,
         menuValue: String?, menuLabel: String?, showsMenu: Bool, action: @escaping () -> Void, menuItems: MenuItems) {
        self.title = title; self.systemImage = systemImage; self.keyCap = keyCap; self.isEnabled = isEnabled
        self.buttonID = buttonID; self.menuID = menuID; self.menuValue = menuValue; self.menuLabel = menuLabel
        self.showsMenu = showsMenu; self.action = action; self.menuItems = menuItems
    }

    public var body: some View {
        HStack(spacing: 0) {
            Button(action: action) {
                HStack(spacing: 7) {
                    Image(systemName: systemImage)
                        .font(.system(size: 10, weight: .bold))
                        .accessibilityHidden(true)
                    Text(title)
                        .font(.system(size: GlassToolbarMetrics.recordFont, weight: .semibold))
                        .monospacedDigit()
                        .lineLimit(1)
                        .fixedSize()
                    if let keyCap {
                        KeyCap(keyCap, style: .onRecord)
                            .accessibilityHidden(true)
                    }
                }
                .foregroundStyle(Color.white)
                .padding(.leading, GlassToolbarMetrics.recordLeading)
                .padding(.trailing, showsMenu ? 8 : GlassToolbarMetrics.recordTrailing)
                .frame(height: GlassMetrics.groupHeight)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(title)
            .modifier(OptionalAccessibilityID(id: buttonID))

            if showsMenu {
                Rectangle()
                    .fill(Color.white.opacity(0.28))
                    .frame(width: 1, height: GlassMetrics.groupHeight - 16)
                    .accessibilityHidden(true)
                Menu {
                    menuItems
                } label: {
                    Image(systemName: "chevron.down")
                        .font(.system(size: 10, weight: .bold))
                        .foregroundStyle(Color.white)
                        .frame(width: GlassToolbarMetrics.chevronWidth, height: GlassMetrics.groupHeight)
                        .contentShape(Rectangle())
                }
                .menuStyle(.button)
                .buttonStyle(.plain)
                .menuIndicator(.hidden)
                .fixedSize()
                .accessibilityLabel(menuLabel ?? "\(title) options")
                .modifier(OptionalAccessibilityValue(value: menuValue))
                .modifier(OptionalAccessibilityID(id: menuID))
            }
        }
        .background { Capsule(style: .continuous).fill(DS.Colour.recordStrong) }
        .clipShape(Capsule(style: .continuous))
        .opacity(isEnabled ? 1 : 0.45)
        .disabled(!isEnabled)
    }
}

public extension RecordCapsule where MenuItems == EmptyView {
    /// The capsule with no menu and no chevron: "Stop · 12:04" while recording, and the first-launch button.
    init(title: String, systemImage: String = "circle.fill", keyCap: String? = nil, isEnabled: Bool = true,
         buttonID: String? = nil, action: @escaping () -> Void) {
        self.init(title: title, systemImage: systemImage, keyCap: keyCap, isEnabled: isEnabled, buttonID: buttonID,
                  menuID: nil, menuValue: nil, menuLabel: nil, showsMenu: false, action: action, menuItems: EmptyView())
    }
}

/// The search field's capsule and magnifier only (boards Main, M-Search): `.glassEffect(.regular, in: .capsule)` (the
/// form of `PlayerBar`), `GlassMetrics.groupHeight` high, with a 2 pt accent ring while `isFocused`. The caller puts
/// its own `TextField` (and any tokens) in `leading`, which takes the free width, and the clear button or a `KeyCap`
/// in `trailing`. Sets no accessibility id.
public struct GlassSearchField<Leading: View, Trailing: View>: View {
    let isFocused: Bool
    let leading: Leading
    let trailing: Trailing

    public init(isFocused: Bool, @ViewBuilder leading: () -> Leading, @ViewBuilder trailing: () -> Trailing) {
        self.isFocused = isFocused; self.leading = leading(); self.trailing = trailing()
    }

    public var body: some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: GlassToolbarMetrics.searchIcon, weight: .semibold))
                .foregroundStyle(DS.Colour.secondary)
                .accessibilityHidden(true)
            leading
                .frame(maxWidth: .infinity, alignment: .leading)
            trailing
        }
        .padding(.horizontal, GlassToolbarMetrics.searchPadding)
        .frame(height: GlassMetrics.groupHeight)
        .glassEffect(.regular, in: .capsule)
        .overlay {
            if isFocused {
                Capsule(style: .continuous)
                    .strokeBorder(DS.Colour.accent, lineWidth: 2)
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
            }
        }
    }
}

public extension GlassSearchField where Trailing == EmptyView {
    /// The field with nothing at its trailing end.
    init(isFocused: Bool, @ViewBuilder leading: () -> Leading) {
        self.init(isFocused: isFocused, leading: leading, trailing: { EmptyView() })
    }
}

/// A search filter's face (board M-Search: "Person: Karan ⌄", "Tag ⌄", "When ⌄", "From ⌄"): a capsule with an
/// optional symbol, the title and a small chevron. Off: plain `surface` with a hairline, ink text. On: an accent fill
/// with `onAccent` text. Not a control and not glass: use it as a `Menu`'s label (with
/// `.menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden)`) or a `Button`'s.
public struct ScopeToken: View {
    let title: String
    let systemImage: String?
    let isOn: Bool
    let showsChevron: Bool

    public init(_ title: String, systemImage: String? = nil, isOn: Bool, showsChevron: Bool = true) {
        self.title = title; self.systemImage = systemImage; self.isOn = isOn; self.showsChevron = showsChevron
    }

    public var body: some View {
        HStack(spacing: 5) {
            if let systemImage {
                Image(systemName: systemImage)
                    .font(.system(size: GlassToolbarMetrics.tokenFont - 1, weight: .medium))
            }
            Text(title)
                .font(.system(size: GlassToolbarMetrics.tokenFont, weight: isOn ? .semibold : .medium))
                .lineLimit(1)
                .fixedSize()
            if showsChevron {
                Image(systemName: "chevron.down")
                    .font(.system(size: 8, weight: .bold))
                    .opacity(0.8)
            }
        }
        .foregroundStyle(isOn ? DS.Colour.onAccent : DS.Colour.ink)
        .padding(.horizontal, GlassToolbarMetrics.tokenPadding)
        .frame(height: GlassToolbarMetrics.tokenHeight)
        .background {
            if isOn {
                Capsule(style: .continuous).fill(DS.Colour.accent)
            } else {
                Capsule(style: .continuous).fill(DS.Colour.surface)
                    .overlay { Capsule(style: .continuous).strokeBorder(DS.Colour.divider, lineWidth: 1) }
            }
        }
        .contentShape(Capsule())
    }
}

// MARK: - Small optional modifiers

/// `.help(text)` on the Mac when there is a text; nothing on the iPhone.
struct OptionalHelp: ViewModifier {
    let text: String?
    func body(content: Content) -> some View {
        #if os(macOS)
        if let text { content.help(text) } else { content }
        #else
        content
        #endif
    }
}

struct OptionalAccessibilityLabel: ViewModifier {
    let label: String?
    func body(content: Content) -> some View {
        if let label { content.accessibilityLabel(label) } else { content }
    }
}

struct OptionalAccessibilityValue: ViewModifier {
    let value: String?
    func body(content: Content) -> some View {
        if let value { content.accessibilityValue(value) } else { content }
    }
}

#Preview("Glass toolbar") {
    VStack(alignment: .leading, spacing: 16) {
        HStack(spacing: 10) {
            RecordCapsule(title: "Record", keyCap: "fn Z", action: {}) {
                Button("Microphone and Mac audio") {}
                Button("Microphone") {}
                Divider()
                Button("Import Audio…") {}
            }
            GlassSearchField(isFocused: false) {
                Text("Search words, people, tags, dates").foregroundStyle(DS.Colour.secondary)
            } trailing: {
                KeyCap("⌥⌘F")
            }
            GlassToolbarGroup {
                GlassToolbarButton("Share", systemImage: "square.and.arrow.up") {}
                GlassToolbarButton("Copy", systemImage: "doc.on.doc") {}
                Menu {
                    Button("Rename…") {}
                } label: {
                    GlassToolbarLabel(systemImage: "ellipsis")
                }
                .menuStyle(.button)
                .buttonStyle(.plain)
                .menuIndicator(.hidden)
                .fixedSize()
            }
            GlassToolbarGroup {
                GlassToolbarButton(systemImage: "sidebar.right", isOn: true, help: "Hide Inspector") {}
            }
        }
        HStack(spacing: 10) {
            RecordCapsule(title: "Stop · 12:04", systemImage: "stop.fill") {}
            RecordCapsule(title: "Record", isEnabled: false) {}
            GlassSearchField(isFocused: true) { Text("card yesterday") }
        }
        HStack(spacing: 8) {
            ScopeToken("Person: Karan", systemImage: "person", isOn: true)
            ScopeToken("Tag", systemImage: "tag", isOn: false)
            ScopeToken("When", systemImage: "calendar", isOn: false)
            ScopeToken("From", systemImage: "tray.and.arrow.down", isOn: false)
            ScopeToken("Clear", isOn: false, showsChevron: false)
        }
    }
    .padding(16)
    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    .glassWash()
}
