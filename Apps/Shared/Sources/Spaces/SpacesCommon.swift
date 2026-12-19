import SwiftUI
import TranscribeCore
import TranscribeDesign
import TranscribeKit

// Pieces the Spaces screens share (redesign of 2026-12-16; boards Spaces-Manage and Spaces-How; `spaces.md`): the
// page's scrolling column, a list row with its value under the title, the Mac's sheet (its own stack, Done, 480
// wide) and the chrome every sheet shares (`sheetChrome`). Views only: every value comes from `SpaceDetailModel`,
// `ManageSpacesModel` and `SpacesCopy`.

extension EnvironmentValues {
    /// The Spaces screens are inside the Mac sheet's own `NavigationStack` (`SpacesMacSheet`): a space's page pushed
    /// there must not open a second stack.
    @Entry var spacesInSheetStack = false
    /// Closes the Mac sheet the Spaces screens are in (before opening a recording in the main window). nil outside it.
    @Entry var closeSpacesSheet: (@MainActor () -> Void)? = nil
    /// The Spaces page was pushed inside the Mac sheet's stack (a space's page opened from Manage Spaces), so its
    /// header (`spacesPageTitle`) shows a back button. False for the sheet's first page.
    @Entry var spacesPageIsPushed = false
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
/// `NavigationStack`, the sheets' shared button row under it with Done (Esc too; it stays while a page is pushed), and
/// the environment that tells the pages they are inside it. The stack draws no bar of its own: each page draws its
/// title with `spacesPageTitle`, at the cards' left edge (the system's title sat 48 pt in, the cards 20).
struct SpacesMacSheet<Content: View>: View {
    let id: String
    let content: Content
    @Environment(\.dismiss) private var dismiss

    init(id: String, @ViewBuilder content: () -> Content) {
        self.id = id
        self.content = content()
    }

    var body: some View {
        VStack(spacing: 0) {
            NavigationStack {
                content
                    .macSheetIdentifier(id)
            }
            MacSheetButtonRow(cancel: nil,
                              confirm: SheetChromeAction(title: SpacesCopy.done, id: AX.Spaces.sheetDone) { dismiss() })
        }
        .background(DS.Colour.ground)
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

// MARK: - The sheets' shared chrome

// One title style, one inset and one button row for every sheet (the polish pass of 2026-12-19; boards M-NewSpace,
// M-SortIntoSpaces, M-ManageTags). It lives here because the Spaces sheets were its first users; Sharing's and
// Contacts' form sheets use it too.

/// One button of a sheet's chrome (`sheetChrome`): its words, its id, whether it can be pressed, what it does.
struct SheetChromeAction {
    let title: String
    let id: String
    var isEnabled = true
    let action: @MainActor () -> Void
}

/// A form sheet's root. iPhone: a `NavigationStack`, whose bar `sheetChrome` fills. Mac: the content alone, since
/// `sheetChrome` draws the title and the buttons itself and a stack's bar would put the title 48 pt in.
struct SheetStack<Content: View>: View {
    private let content: Content

    init(@ViewBuilder content: () -> Content) { self.content = content() }

    var body: some View {
        #if os(macOS)
        content
        #else
        NavigationStack { content }
        #endif
    }
}

extension View {
    /// A sheet's title and buttons, the same on every sheet. iPhone: the bar's inline title, `cancel` at its left
    /// and `confirm` at its right (inside a `SheetStack`). Mac: the title at the top left (`MacSheetTitle`) and the
    /// buttons as pills at the bottom right (`MacSheetButtonRow`), both `SheetChromeMetrics.inset` from the edge,
    /// which is where a grouped form's and `SpacesPage`'s cards start.
    func sheetChrome(title: String, cancel: SheetChromeAction? = nil, confirm: SheetChromeAction? = nil) -> some View {
        modifier(SheetChrome(title: title, cancel: cancel, confirm: confirm))
    }

    /// A Spaces page's title. iPhone, and the Mac outside the sheet: the navigation title. In the Mac's sheet
    /// (`SpacesMacSheet`): the sheets' title pinned over the page at the cards' left edge, with a back button when
    /// the page was pushed (`pushed`; nil reads `spacesPageIsPushed`), in place of the stack's own bar.
    func spacesPageTitle(_ title: String, pushed: Bool? = nil) -> some View {
        modifier(SpacesPageTitle(title: title, pushed: pushed))
    }
}

private struct SheetChrome: ViewModifier {
    let title: String
    let cancel: SheetChromeAction?
    let confirm: SheetChromeAction?

    func body(content: Content) -> some View {
        #if os(macOS)
        VStack(spacing: 0) {
            MacSheetTitle(title: title)
            content
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            MacSheetButtonRow(cancel: cancel, confirm: confirm)
        }
        #else
        content
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                if let cancel {
                    ToolbarItem(placement: .cancellationAction) {
                        Button(cancel.title, action: cancel.action)
                            .disabled(!cancel.isEnabled)
                            .accessibilityIdentifier(cancel.id)
                    }
                }
                if let confirm {
                    ToolbarItem(placement: .confirmationAction) {
                        Button(confirm.title, action: confirm.action)
                            .disabled(!confirm.isEnabled)
                            .accessibilityIdentifier(confirm.id)
                    }
                }
            }
        #endif
    }
}

private struct SpacesPageTitle: ViewModifier {
    let title: String
    let pushed: Bool?
    #if os(macOS)
    @Environment(\.spacesInSheetStack) private var inSheet
    @Environment(\.spacesPageIsPushed) private var isPushed
    @Environment(\.dismiss) private var dismiss

    private var back: (@MainActor () -> Void)? {
        guard pushed ?? isPushed else { return nil }
        return { dismiss() }
    }
    #endif

    func body(content: Content) -> some View {
        #if os(macOS)
        if inSheet {
            content
                .safeAreaInset(edge: .top, spacing: 0) {
                    MacSheetTitle(title: title, onBack: back)
                        .background(DS.Colour.ground)
                }
                .navigationBarBackButtonHidden(true)
        } else {
            content.navigationTitle(title)
        }
        #else
        content.navigationTitle(title)
        #endif
    }
}

#if os(macOS)
/// The Mac sheets' sizes (boards M-NewSpace, M-SortIntoSpaces): everything 20 pt from the sheet's edge, which is the
/// inset of `SpacesPage`'s cards and of a grouped form's; the title 17 pt semibold; the pills 8 apart.
enum SheetChromeMetrics {
    static let inset: CGFloat = 20
    static let titleBottom: CGFloat = 6
    static let buttonGap: CGFloat = 8
    static let buttonsTop: CGFloat = 12
    static let backButton: CGFloat = 28
    static let titleFont = Font.system(size: 17, weight: .semibold)
}

/// A Mac sheet's title: 17 pt semibold ink at the top left, its left edge the cards' (`SheetChromeMetrics.inset`),
/// its text 20 pt under the sheet's top (a 28 pt row, 16 down). `onBack` adds a back chevron before it (28 pt to
/// click, pulled left so the glyph, not its box, sits on that edge).
struct MacSheetTitle: View {
    let title: String
    var onBack: (@MainActor () -> Void)? = nil

    var body: some View {
        HStack(spacing: 2) {
            if let onBack {
                Button(action: onBack) {
                    Image(systemName: "chevron.left")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(DS.Colour.secondary)
                        .frame(width: SheetChromeMetrics.backButton, height: SheetChromeMetrics.backButton)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .padding(.leading, -10)
                .help("Back")
                .accessibilityLabel("Back")
            }
            Text(title)
                .font(SheetChromeMetrics.titleFont)
                .foregroundStyle(DS.Colour.ink)
                .lineLimit(1)
                .truncationMode(.tail)
                .accessibilityAddTraits(.isHeader)
            Spacer(minLength: 0)
        }
        .frame(minHeight: SheetChromeMetrics.backButton)
        .padding(.horizontal, SheetChromeMetrics.inset)
        .padding(.top, SheetChromeMetrics.inset - 4)
        .padding(.bottom, SheetChromeMetrics.titleBottom)
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// A Mac sheet's buttons: pills at the bottom right, `cancel` (neutral; Esc) then `confirm` (the sheet's one accent
/// action; Return). A sheet with `confirm` alone (Done, Close) gives it Esc, as the Spaces sheet's Done always had.
struct MacSheetButtonRow: View {
    let cancel: SheetChromeAction?
    let confirm: SheetChromeAction?

    private var confirmKey: KeyboardShortcut { cancel == nil ? .cancelAction : .defaultAction }

    var body: some View {
        HStack(spacing: SheetChromeMetrics.buttonGap) {
            Spacer(minLength: 0)
            if let cancel {
                Button(cancel.title, action: cancel.action)
                    .buttonStyle(PillButtonStyle(.neutral))
                    .keyboardShortcut(.cancelAction)
                    .disabled(!cancel.isEnabled)
                    .accessibilityIdentifier(cancel.id)
            }
            if let confirm {
                Button(confirm.title, action: confirm.action)
                    .buttonStyle(PillButtonStyle(.primary))
                    .keyboardShortcut(confirmKey)
                    .disabled(!confirm.isEnabled)
                    .accessibilityIdentifier(confirm.id)
            }
        }
        .padding(.horizontal, SheetChromeMetrics.inset)
        .padding(.top, SheetChromeMetrics.buttonsTop)
        .padding(.bottom, SheetChromeMetrics.inset)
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
