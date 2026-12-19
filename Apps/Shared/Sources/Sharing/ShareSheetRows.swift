import SwiftUI
import TranscribeCore
import TranscribeDesign
import TranscribeKit

// The pieces of the new share sheet (`ShareSheetView`; boards SH-iPhone-ShareSheet and SH-iPhone-Paired;
// `contact-sharing.md` "The share sheet"). They draw what `ShareSheetModel` decided and hold no rules. iPhone sizes are
// the boards' and scale with Dynamic Type; the Mac's are fixed and smaller (the A2-Mac / S-Mac density).

/// Sizes of the share sheet, per platform.
enum ShareSheetMetrics {
    #if os(macOS)
    static let rowHeight: CGFloat = 40
    static let disc: CGFloat = 24
    static let check: CGFloat = 18
    static let checkGlyph: CGFloat = 10
    static let buttonHeight: CGFloat = 32
    static let gap: CGFloat = 10
    /// The Mac sheets' one inset (`SheetChromeMetrics.inset`), so the title, the cards and the buttons share an edge.
    static let inset: CGFloat = 20
    #else
    static let rowHeight: CGFloat = 52
    static let disc: CGFloat = 32
    static let check: CGFloat = 26
    static let checkGlyph: CGFloat = 14
    static let buttonHeight: CGFloat = 52
    static let gap: CGFloat = 12
    static let inset: CGFloat = 16
    #endif
}

/// The fonts of the share sheet: the boards' sizes on the iPhone (scaled with Dynamic Type), fixed on the Mac.
private struct ShareSheetFont: ViewModifier {
    enum Role { case title, subtitle, name, line, button, link, pill }
    let role: Role

    func body(content: Content) -> some View {
        #if os(macOS)
        switch role {
        case .title: content.font(.system(size: 13, weight: .semibold))
        case .subtitle: content.font(.system(size: 11))
        case .name: content.font(.system(size: 13))
        case .line: content.font(.system(size: 11))
        case .button: content.font(.system(size: 13, weight: .semibold))
        case .link: content.font(.system(size: 13))
        case .pill: content.font(.system(size: 12, weight: .semibold))
        }
        #else
        switch role {
        case .title: content.scaledFont(size: 17, weight: .semibold, relativeTo: .headline)
        case .subtitle: content.scaledFont(size: 12, relativeTo: .caption)
        case .name: content.scaledFont(size: 16, relativeTo: .callout)
        case .line: content.scaledFont(size: 13, relativeTo: .footnote)
        case .button: content.scaledFont(size: 17, weight: .semibold, relativeTo: .headline)
        case .link: content.scaledFont(size: 16, relativeTo: .callout)
        case .pill: content.scaledFont(size: 14, weight: .semibold, relativeTo: .subheadline)
        }
        #endif
    }
}

extension View {
    fileprivate func shareSheetFont(_ role: ShareSheetFont.Role) -> some View { modifier(ShareSheetFont(role: role)) }
}

// MARK: - Header

/// iPhone: "Cancel" at the left, "Share" with the target under it in the middle, and the ⋯ options menu at the right
/// ("Manage People…"), as the board draws them. Mac (board M-Share): the Mac sheets' shared chrome, so the title and
/// the target sit at the top left on the cards' edge with ⋯ at the right, and Cancel is a pill beside the action at
/// the bottom right (`ShareSheetView`'s footer).
struct ShareSheetHeader: View {
    let target: String
    /// The ⋯ menu shows: not when the presenter is itself a sheet (Settings → Sharing would open under it).
    let showsOptions: Bool
    let isWorking: Bool
    let onCancel: () -> Void
    let onManagePeople: () -> Void

    var body: some View {
        #if os(macOS)
        HStack(spacing: 8) {
            VStack(alignment: .leading, spacing: 1) {
                Text(SharingCopy.sheetTitle)
                    .font(SheetChromeMetrics.titleFont)
                    .foregroundStyle(DS.Colour.ink)
                Text(target)
                    .shareSheetFont(.subtitle)
                    .foregroundStyle(DS.Colour.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }
            .accessibilityElement(children: .combine)
            .accessibilityAddTraits(.isHeader)
            .accessibilityIdentifier(AX.Share.title)
            Spacer(minLength: 0)
            if showsOptions { optionsMenu }
        }
        .padding(.horizontal, ShareSheetMetrics.inset)
        .padding(.top, SheetChromeMetrics.inset)
        .padding(.bottom, SheetChromeMetrics.titleBottom)
        #else
        ZStack {
            VStack(spacing: 1) {
                Text(SharingCopy.sheetTitle)
                    .shareSheetFont(.title)
                    .foregroundStyle(DS.Colour.ink)
                Text(target)
                    .shareSheetFont(.subtitle)
                    .foregroundStyle(DS.Colour.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }
            .padding(.horizontal, 96)
            .accessibilityElement(children: .combine)
            .accessibilityAddTraits(.isHeader)
            .accessibilityIdentifier(AX.Share.title)
            HStack {
                Button(SharingCopy.cancel, action: onCancel)
                    .buttonStyle(.plain)
                    .shareSheetFont(.link)
                    .foregroundStyle(DS.Colour.accentText)
                    .frame(minHeight: DS.Space.hit)
                    .contentShape(Rectangle())
                    .keyboardShortcut(.cancelAction)
                    .disabled(isWorking)
                    .accessibilityIdentifier(AX.Share.cancel)
                Spacer(minLength: 0)
                if showsOptions { optionsMenu }
            }
        }
        .padding(.horizontal, 18)
        .padding(.top, 8)
        .padding(.bottom, 4)
        #endif
    }

    /// The ⋯ menu ("Manage People…").
    private var optionsMenu: some View {
        Menu {
            Button(SharingCopy.sheetManagePeople, action: onManagePeople)
                .accessibilityIdentifier(AX.Share.managePeople)
        } label: {
            Image(systemName: "ellipsis")
                .font(.system(size: 17, weight: .semibold))
                .foregroundStyle(DS.Colour.accentText)
                .frame(minWidth: DS.Space.hit, minHeight: DS.Space.hit)
                .contentShape(Rectangle())
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        .menuIndicator(.hidden)
        .fixedSize()
        .disabled(isWorking)
        .accessibilityLabel("More")
        .accessibilityIdentifier(AX.Share.options)
    }
}

// MARK: - A person

/// A person under "People": their disc (the linked voice's colour, else grey), the name, the state line and a round
/// checkbox at the right; the whole row toggles. A row that has it only through a tag's or space's rule is drawn
/// ticked, cannot be unticked, and links to that rule ("Change in Work’s sharing").
struct ShareSheetPersonRow: View {
    let person: ShareSheetModel.Person
    let index: Int
    let line: String
    let isTicked: Bool
    let canToggle: Bool
    /// "Change in Work’s sharing", for a row that has it only through a rule.
    let changeIn: String?
    /// VoiceOver's label ("Sam, Paired · gets it straight away") and the UI tests' value ("paired, ticked").
    let accessibilityLabel: String
    let accessibilityValue: String
    let onToggle: () -> Void
    let onChangeIn: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: ShareSheetMetrics.gap) {
                Button(action: onToggle) {
                    HStack(spacing: ShareSheetMetrics.gap) {
                        PersonDisc(initial: person.name, slot: person.slot, diameter: ShareSheetMetrics.disc)
                        VStack(alignment: .leading, spacing: 1) {
                            Text(person.name)
                                .shareSheetFont(.name)
                                .foregroundStyle(DS.Colour.ink)
                                .lineLimit(1)
                            Text(line)
                                .shareSheetFont(.line)
                                .foregroundStyle(DS.Colour.secondary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        Spacer(minLength: 0)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .disabled(!canToggle)
                // The Button is already one element; an `accessibilityElement(children: .ignore)` over it made a new
                // element that lost the disabled state (sync off read as enabled; G3, 2026-12-16).
                .accessibilityLabel(accessibilityLabel)
                .accessibilityValue(accessibilityValue)
                .accessibilityAddTraits(isTicked ? [.isButton, .isSelected] : .isButton)
                .accessibilityIdentifier(AX.Share.person(index))
                Button(action: onToggle) {
                    ShareSheetCheckbox(isTicked: isTicked, isLocked: person.isLockedByRule)
                        .frame(minWidth: DS.Space.hit, minHeight: DS.Space.hit, alignment: .trailing)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .disabled(!canToggle)
                .accessibilityLabel(person.name)
                .accessibilityValue(isTicked ? "ticked" : "not ticked")
                .accessibilityAddTraits(isTicked ? [.isButton, .isSelected] : .isButton)
                .accessibilityIdentifier(AX.Share.personCheck(index))
            }
            .frame(minHeight: ShareSheetMetrics.rowHeight)
            if let changeIn {
                Button(changeIn, action: onChangeIn)
                    .buttonStyle(.plain)
                    .shareSheetFont(.line)
                    .foregroundStyle(DS.Colour.accentText)
                    .padding(.leading, ShareSheetMetrics.disc + ShareSheetMetrics.gap)
                    .padding(.bottom, 8)
                    .frame(minHeight: 28, alignment: .top)
                    .accessibilityIdentifier(AX.Share.personVia(index))
            }
        }
        .padding(.vertical, 4)
    }
}

/// The row's round checkbox: accent with a white tick when ticked (grey when a rule ticks it and it cannot change),
/// a hairline ring when not.
struct ShareSheetCheckbox: View {
    let isTicked: Bool
    let isLocked: Bool

    var body: some View {
        ZStack {
            if isTicked {
                Circle().fill(isLocked ? DS.Colour.tertiary : DS.Colour.accent)
                Image(systemName: "checkmark")
                    .font(.system(size: ShareSheetMetrics.checkGlyph, weight: .bold))
                    .foregroundStyle(DS.Colour.onAccent)
            } else {
                Circle().strokeBorder(DS.Colour.ink.opacity(0.28), lineWidth: 1.5)
            }
        }
        .frame(width: ShareSheetMetrics.check, height: ShareSheetMetrics.check)
        .accessibilityHidden(true)
    }
}

// MARK: - Rows at the foot of a card

/// "Add Person…" at the foot of People (the existing Add Person sheet), or, release 2 on the iPhone, "Add from
/// Contacts…" in a card of its own.
struct ShareSheetActionRow: View {
    let title: String
    let systemImage: String
    let id: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 8) {
                Image(systemName: systemImage)
                    .font(.system(size: 15, weight: .medium))
                    .frame(width: ShareSheetMetrics.disc)
                Text(title).shareSheetFont(.link)
                Spacer(minLength: 0)
            }
            .foregroundStyle(DS.Colour.accentText)
            .frame(minHeight: ShareSheetMetrics.rowHeight)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier(id)
    }
}

// MARK: - In this recording (release 2, iPhone)

/// A named speaker of the recording who is not the user and not linked to anyone you share with: their disc, the name,
/// "Speaker · not linked to a contact", and "Invite…". Shown only when `ShareSheetModel.showsInThisRecording` (release
/// 2 on the iPhone: Invite… pushes `InviteContactView`, tranche 4.3).
struct ShareSheetSpeakerRow: View {
    let speaker: ShareSheetModel.Speaker
    let index: Int
    let onInvite: () -> Void

    var body: some View {
        HStack(spacing: ShareSheetMetrics.gap) {
            PersonDisc(initial: speaker.name, slot: speaker.slot, diameter: ShareSheetMetrics.disc)
            VStack(alignment: .leading, spacing: 1) {
                Text(speaker.name).shareSheetFont(.name).foregroundStyle(DS.Colour.ink).lineLimit(1)
                Text(speaker.line).shareSheetFont(.line).foregroundStyle(DS.Colour.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .accessibilityElement(children: .combine)
            .accessibilityIdentifier(AX.Share.speaker(index))
            Spacer(minLength: 0)
            Button(action: onInvite) {
                Text(SharingCopy.sheetInvite)
                    .shareSheetFont(.pill)
                    .foregroundStyle(DS.Colour.accentText)
                    .padding(.horizontal, 12)
                    .frame(height: 32)
                    .background(Capsule().fill(DS.Colour.accentFill))
                    .frame(minHeight: DS.Space.hit)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Invite \(speaker.name)")
            .accessibilityIdentifier(AX.Share.speakerInvite(index))
        }
        .frame(minHeight: ShareSheetMetrics.rowHeight)
    }
}

// MARK: - The button

/// The button at the foot: accent for Share and Update Sharing, red for Stop Sharing, grey while it would do nothing.
/// Full width on the iPhone; on the Mac a pill of the sheets' shared button row, beside Cancel. Return presses it (it
/// asks first before anything is taken away).
struct ShareSheetButton: View {
    let title: String
    let role: ShareSheetButtonRole
    let isEnabled: Bool
    let action: () -> Void

    private var fill: Color {
        guard isEnabled else { return DS.Colour.ink.opacity(0.08) }
        return role == .stop ? DS.Colour.destructive : DS.Colour.accent
    }

    var body: some View {
        Button(action: action) {
            Text(title)
                .shareSheetFont(.button)
                .foregroundStyle(isEnabled ? DS.Colour.onAccent : DS.Colour.ink.opacity(0.38))
                .lineLimit(1)
                #if os(macOS)
                .padding(.horizontal, 12)
                .frame(minHeight: 28)
                #else
                .minimumScaleFactor(0.8)
                .frame(maxWidth: .infinity)
                .frame(minHeight: ShareSheetMetrics.buttonHeight)
                #endif
                .background(Capsule().fill(fill))
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .disabled(!isEnabled)
        .keyboardShortcut(.defaultAction)
        .accessibilityLabel(title)
        .accessibilityValue(title)
        .accessibilityIdentifier(AX.Share.button)
    }
}
