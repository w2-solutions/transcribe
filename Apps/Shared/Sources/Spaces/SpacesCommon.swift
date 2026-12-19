import SwiftUI
import TranscribeCore
import TranscribeDesign
import TranscribeKit

// Pieces the Spaces screens share (redesign of 2026-12-16; boards Spaces-Manage and Spaces-How; `spaces.md`): the
// page's scrolling column, a list row with its value under the title, and the Mac's sheet (its own stack, Done, 480
// wide). Views only: every value comes from `SpaceDetailModel`, `ManageSpacesModel` and `SpacesCopy`.

extension EnvironmentValues {
    /// The Spaces screens are inside the Mac sheet's own `NavigationStack` (`SpacesMacSheet`): a space's page pushed
    /// there must not open a second stack.
    @Entry var spacesInSheetStack = false
    /// Closes the Mac sheet the Spaces screens are in (before opening a recording in the main window). nil outside it.
    @Entry var closeSpacesSheet: (@MainActor () -> Void)? = nil
}

/// The scrolling column every Spaces page uses: cards 10 apart, inset 16 (Mac 20) on the ground.
struct SpacesPage<Content: View>: View {
    let content: Content

    init(@ViewBuilder content: () -> Content) { self.content = content() }

    #if os(macOS)
    private static var inset: CGFloat { 20 }
    #else
    private static var inset: CGFloat { DS.Space.screenInset }
    #endif

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 10) {
                content
            }
            .padding(.horizontal, Self.inset)
            .padding(.top, 10)
            .padding(.bottom, 32)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        // The glass build (2026-12-19): on the iPhone the page sits under floating glass (the bar's buttons, the tab
        // bar), so it takes the wash; the Mac shows it in a sheet, on the plain ground.
        #if os(iOS)
        .glassWash()
        #else
        .screenBackground()
        #endif
    }
}

/// A row that opens something: its title, its value under it ("Karan, Priya and Mei"), a chevron. One button and one
/// VoiceOver element (label the title, value the value), so a UI test reads the value from the row's id.
struct SpacesValueRow: View {
    let title: String
    let value: String
    let id: String
    var showsChevron = true
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            SettingsStateRow(title: title, state: value, showsChevron: showsChevron)
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(title)
        .accessibilityValue(value)
        .accessibilityAddTraits(.isButton)
        .accessibilityIdentifier(id)
    }
}

/// A plain text button row in a card ("New Space…", "Rename Space…", "Delete Space…"), 52 high (Mac 36).
struct SpacesActionRow: View {
    let title: String
    var systemImage: String? = nil
    var role: ButtonRole? = nil
    let id: String
    let action: () -> Void

    private static var height: CGFloat { SpacesMetrics.rowHeight }

    var body: some View {
        Button(role: role, action: action) {
            HStack(spacing: 8) {
                if let systemImage {
                    Image(systemName: systemImage)
                        .font(.body.weight(.semibold))
                        .accessibilityHidden(true)
                }
                Text(title)
                Spacer(minLength: 0)
            }
            .font(DS.Typo.cardBody)
            .foregroundStyle(role == .destructive ? DS.Colour.destructive : DS.Colour.accentText)
            .frame(maxWidth: .infinity, minHeight: Self.height, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier(id)
    }
}

/// A plain line of secondary text inside a card (an empty state).
struct SpacesNoteRow: View {
    let text: String
    let id: String

    var body: some View {
        Text(text)
            .font(DS.Typo.meta)
            .foregroundStyle(DS.Colour.secondary)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
            .accessibilityIdentifier(id)
            .staticTextOnMac()
    }
}

#if os(macOS)
/// The Mac's sheet for Manage Spaces or a space's page (`spaces.md`: "Mac: a sheet, 480 wide, with Done"): its own
/// `NavigationStack`, Done at the top right (Esc too), and the environment that tells the pages they are inside it.
struct SpacesMacSheet<Content: View>: View {
    let id: String
    let content: Content
    @Environment(\.dismiss) private var dismiss

    init(id: String, @ViewBuilder content: () -> Content) {
        self.id = id
        self.content = content()
    }

    var body: some View {
        NavigationStack {
            content
                .toolbar {
                    ToolbarItem(placement: .confirmationAction) {
                        Button(SpacesCopy.done) { dismiss() }
                            .keyboardShortcut(.cancelAction)
                            .accessibilityIdentifier(AX.Spaces.sheetDone)
                    }
                }
                .macSheetIdentifier(id)
        }
        .environment(\.spacesInSheetStack, true)
        .environment(\.closeSpacesSheet, { dismiss() })
        .frame(width: 480)
        .frame(minHeight: 520, idealHeight: 620)
    }
}

/// Manage Spaces as the Mac shows it: a sheet (`.sheet(isPresented:) { ManageSpacesSheet() }`), whose own stack opens a
/// space's page, its pickers and the "No space" page inside the sheet.
struct ManageSpacesSheet: View {
    var body: some View {
        SpacesMacSheet(id: AX.Spaces.manage) { ManageSpacesView() }
    }
}

/// A space's page as the Mac shows it on its own (from a switcher name's menu): a sheet with Done.
struct SpaceDetailSheet: View {
    let spaceID: UUID

    var body: some View {
        SpacesMacSheet(id: AX.Space.detail) { SpaceDetailView(spaceID: spaceID) }
    }
}
#endif

/// One recording in a space's list or on the "No space" page: its title, "Yesterday · 4:10 pm · 42 min", a chevron.
/// One button and one VoiceOver element (label the title, value the line).
struct SpaceRecordingRow: View {
    let title: String
    let line: String
    let id: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 10) {
                VStack(alignment: .leading, spacing: 1) {
                    Text(title)
                        .modifier(SpacesRowTitleFont())
                        .foregroundStyle(DS.Colour.ink)
                        .lineLimit(2)
                    Text(line)
                        .modifier(SpacesRowLineFont())
                        .foregroundStyle(DS.Colour.secondary)
                        .lineLimit(1)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                SpacesChevron()
            }
            .padding(.vertical, 8)
            .frame(minHeight: SpacesMetrics.rowHeight)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(title)
        .accessibilityValue(line)
        .accessibilityAddTraits(.isButton)
        .accessibilityIdentifier(id)
    }
}

/// The row chevron, as `SettingsStateRow` draws it.
struct SpacesChevron: View {
    var body: some View {
        Image(systemName: "chevron.right")
            .font(.system(size: SpacesMetrics.chevronSize, weight: .semibold))
            .foregroundStyle(DS.Colour.chevron)
            .accessibilityHidden(true)
    }
}

/// The Spaces rows' sizes: 52 high on the iPhone (the boards), 40 on the Mac (`SettingsStateRow`'s Mac row).
enum SpacesMetrics {
    #if os(macOS)
    static let rowHeight: CGFloat = 40
    static let chevronSize: CGFloat = 11
    static let discDiameter: CGFloat = 26
    #else
    static let rowHeight: CGFloat = DS.Size.settingsRow
    static let chevronSize: CGFloat = 14
    static let discDiameter: CGFloat = 32
    #endif
}

/// A row's title: 16 pt medium on the iPhone (the boards), 13 pt on the Mac.
struct SpacesRowTitleFont: ViewModifier {
    func body(content: Content) -> some View {
        #if os(macOS)
        content.font(.system(size: 13))
        #else
        content.scaledFont(size: 16, weight: .medium, relativeTo: .callout)
        #endif
    }
}

/// A row's second line: 13 pt (`DS.Typo.meta`) on the iPhone, 11 pt on the Mac.
struct SpacesRowLineFont: ViewModifier {
    func body(content: Content) -> some View {
        #if os(macOS)
        content.font(.system(size: 11))
        #else
        content.font(DS.Typo.meta)
        #endif
    }
}
