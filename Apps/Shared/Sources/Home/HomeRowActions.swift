import SwiftUI
import TranscribeCore
import TranscribeDesign
import TranscribeKit

/// An own row's actions (`home-timeline.md` "A row"): the context menu Open, Copy, Share…, Tags…, Move to Space ▸,
/// Rename…, Delete…; on the iPhone the swipes (leading Tags; trailing Delete and Move to Space), off under VoiceOver
/// and Switch Control, which get the same actions as custom actions on the row (`accessibilityActions`). Nothing is
/// offered while the recording is captured or once it is gone (deleted by sync while on screen). Delete, the tag
/// picker, the share sheet, Rename and the swipe's Move dialog are the screen's (they hand back through the closures).
struct HomeRowActions: ViewModifier {
    let env: AppEnvironment
    let recording: Recording
    let index: Int
    let spaces: [SpaceItem]
    let onOpen: () -> Void
    let onTags: () -> Void
    let onShare: () -> Void
    let onRename: () -> Void
    /// Move to Space ▸ from the menu: the space, or nil for No Space.
    let onMove: (UUID?) -> Void
    /// The swipe's Move to Space: the screen asks which space.
    let onAskMove: () -> Void
    let onDelete: () -> Void
    let onError: (Error) -> Void

    @Environment(\.accessibilityVoiceOverEnabled) private var voiceOverEnabled
    @Environment(\.accessibilitySwitchControlEnabled) private var switchControlEnabled

    func body(content: Content) -> some View {
        content
            .contextMenu {
                if offersActions { menu }
            }
            .tint(DS.Colour.ink)
            #if os(iOS)
            .modifier(HomeRowSwipes(isEnabled: offersActions && !voiceOverEnabled && !switchControlEnabled,
                                    index: index, onTags: onTags, onAskMove: onAskMove, onDelete: onDelete))
            #endif
    }

    /// The menu's actions for VoiceOver, in the menu's order (Open is the row's own activate).
    var accessibilityActions: [RowAccessibilityAction] {
        guard offersActions else { return [] }
        var actions: [RowAccessibilityAction] = []
        if hasText { actions.append(RowAccessibilityAction(title: HomeRowCopy.copy, perform: copy)) }
        if offersShare { actions.append(RowAccessibilityAction(title: HomeRowCopy.share, perform: onShare)) }
        actions.append(RowAccessibilityAction(title: HomeRowCopy.tags, perform: onTags))
        if !spaces.isEmpty {
            actions.append(RowAccessibilityAction(title: HomeScreen.moveToSpaceTitle + "…", perform: onAskMove))
        }
        actions.append(RowAccessibilityAction(title: HomeRowCopy.rename, perform: onRename))
        actions.append(RowAccessibilityAction(title: HomeRowCopy.delete, perform: onDelete))
        return actions
    }

    @ViewBuilder private var menu: some View {
        Button(HomeRowCopy.open, systemImage: "doc.text", action: onOpen)
            .accessibilityIdentifier(AX.Home.RowMenu.open)
        if hasText {
            Button(HomeRowCopy.copy, systemImage: "doc.on.doc", action: copy)
                .accessibilityIdentifier(AX.Home.RowMenu.copy)
        }
        if offersShare {
            Button(HomeRowCopy.share, systemImage: "person.2", action: onShare)
                .accessibilityIdentifier(AX.Home.RowMenu.share)
        }
        Button(HomeRowCopy.tags, systemImage: "face.smiling", action: onTags)
            .accessibilityIdentifier(AX.Home.RowMenu.tags)
        if !spaces.isEmpty {
            Menu {
                ForEach(spaces) { space in
                    Toggle(isOn: Binding(get: { recording.spaceID == space.id },
                                         set: { if $0 { onMove(space.id) } })) {
                        Text(space.name)
                    }
                    .accessibilityIdentifier(AX.Home.RowMenu.moveTo(AX.slug(space.name)))
                }
                Divider()
                Toggle(isOn: Binding(get: { recording.spaceID == nil }, set: { if $0 { onMove(nil) } })) {
                    Text(HomeScreen.noSpaceTitle)
                }
                .accessibilityIdentifier(AX.Home.RowMenu.moveToNone)
            } label: {
                Label(HomeScreen.moveToSpaceTitle, systemImage: "square.stack")
            }
            .accessibilityIdentifier(AX.Home.RowMenu.move)
        }
        Button(HomeRowCopy.rename, systemImage: "pencil", action: onRename)
            .accessibilityIdentifier(AX.Home.RowMenu.rename)
        Divider()
        Button(HomeRowCopy.delete, systemImage: "trash", role: .destructive, action: onDelete)
            .accessibilityIdentifier(AX.Home.RowMenu.delete)
    }

    private var offersActions: Bool { !GoneModels.isGone(recording) && recording.stage != .capturing }

    /// Copy needs a finished transcript with words in it.
    private var hasText: Bool { recording.stage == .ready && !recording.noSpeech && recording.transcriptData != nil }

    /// Share… (with a person) for a finished recording while a share transport exists, as the Library's "Share with…".
    private var offersShare: Bool { recording.stage == .ready && env.sync?.sharing != nil }

    private func copy() {
        guard !GoneModels.isGone(recording), recording.transcriptData != nil else { return }
        TranscriptCommands.copy(recording, style: .withSpeakersAndTimes, hideFillers: env.settings.removeFillers)
    }
}

#if os(iOS)
/// The iPhone's swipes: leading Tags; trailing Delete, then Move to Space. Their buttons are words without icons
/// (2026-12-17; `home-scroll.md`): UIKit offers a row's swipes to accessibility clients as custom actions, and an
/// action with an image has it drawn and PNG-encoded on every accessibility query (58 % of the main thread under
/// XCUITest and `axe` in F1's profile, `redesign-gate-f1.md` "Where the time goes"; Voice Control pays it too). The
/// swipes are off under VoiceOver and Switch Control, which get the row's text-only custom actions instead.
private struct HomeRowSwipes: ViewModifier {
    let isEnabled: Bool
    let index: Int
    let onTags: () -> Void
    let onAskMove: () -> Void
    let onDelete: () -> Void

    func body(content: Content) -> some View {
        if isEnabled {
            content
                .swipeActions(edge: .leading, allowsFullSwipe: false) {
                    Button(HomeRowCopy.tagsSwipe, action: onTags)
                    .tint(DS.Colour.ink)
                    .accessibilityIdentifier(AX.Home.rowSwipeTags(index))
                }
                .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                    // No `.destructive` role: in a swipe action that role makes the List remove the row at once,
                    // before the confirmation, and the real delete then removed it a second time; UIKit's collection
                    // view asserted and the app ended (G3, 2026-12-16). The tint keeps it red.
                    Button(HomeRowCopy.deleteSwipe, action: onDelete)
                    .tint(DS.Colour.destructive)
                    .accessibilityIdentifier(AX.Home.rowSwipeDelete(index))
                    Button(HomeScreen.moveToSpaceTitle, action: onAskMove)
                    .tint(DS.Colour.secondary)
                    .accessibilityIdentifier(AX.Home.rowSwipeMove(index))
                }
        } else {
            content
        }
    }
}
#endif

/// A shared copy's actions: Open, Copy (when the copy has a transcript), Stop Receiving from Sam…. No swipes.
struct HomeSharedRowActions: ViewModifier {
    let env: AppEnvironment
    let item: SharedItem
    let senderName: String
    let onOpen: () -> Void
    let onLeave: () -> Void

    func body(content: Content) -> some View {
        content
            .contextMenu {
                Button(HomeRowCopy.open, systemImage: "doc.text", action: onOpen)
                    .accessibilityIdentifier(AX.Home.RowMenu.open)
                if hasText {
                    Button(HomeRowCopy.copy, systemImage: "doc.on.doc", action: copy)
                        .accessibilityIdentifier(AX.Home.RowMenu.copy)
                }
                Divider()
                Button(SharingCopy.stopReceivingFrom(senderName), systemImage: "xmark.circle", role: .destructive,
                       action: onLeave)
                    .accessibilityIdentifier(AX.Home.RowMenu.stopReceiving)
            }
            .tint(DS.Colour.ink)
    }

    var accessibilityActions: [RowAccessibilityAction] {
        var actions: [RowAccessibilityAction] = []
        if hasText { actions.append(RowAccessibilityAction(title: HomeRowCopy.copy, perform: copy)) }
        actions.append(RowAccessibilityAction(title: SharingCopy.stopReceivingFrom(senderName), perform: onLeave))
        return actions
    }

    /// The level carries a transcript (summary-only copies have none).
    private var hasText: Bool { item.level?.includesTranscript ?? false }

    private func copy() {
        guard let copy = env.sharedWithMe?.copy(key: item.key) else { return }
        SharedTranscriptCommands.copy(copy, style: .withSpeakersAndTimes, hideFillers: env.settings.removeFillers)
    }
}

/// The row menu's words (title case, as menus are; `home-timeline.md` "A row").
enum HomeRowCopy {
    static let open = "Open"
    static let copy = "Copy"
    static let share = "Share…"
    static let tags = "Tags…"
    static let rename = "Rename…"
    static let delete = "Delete…"
    static let tagsSwipe = "Tags"
    static let deleteSwipe = "Delete"
}

// MARK: - The ask's toast

/// A toast to show; a new message (even with the same words) shows again.
struct HomeToastMessage: Equatable {
    let id = UUID()
    let text: String
}

/// "Saved as Priya" / "Not Priya" at the top for `toastDuration` (no Undo: the Yes and No are the ask's own
/// confirm and reject; the name can be changed on the transcript).
struct HomeToastHost: ViewModifier {
    let message: HomeToastMessage?
    @State private var shown: HomeToastMessage?
    @Environment(\.toastDuration) private var duration
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        content
            .overlay(alignment: .top) {
                if let shown {
                    Toast(shown.text, systemImage: "checkmark")
                        .accessibilityIdentifier(AX.Home.askToast)
                        .padding(.top, 8)
                        .transition(.move(edge: .top).combined(with: .opacity))
                }
            }
            .onChange(of: message) { _, new in
                guard let new else { return }
                withAnimation(reduceMotion ? nil : .snappy) { shown = new }
                AccessibilityNotification.Announcement(new.text).post()
            }
            .task(id: shown?.id) {
                guard let current = shown else { return }
                try? await Task.sleep(for: duration)
                guard !Task.isCancelled, shown == current else { return }
                withAnimation(reduceMotion ? nil : .snappy) { shown = nil }
            }
    }
}
