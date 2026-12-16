import SwiftUI
import TranscribeCore
import TranscribeDesign
import TranscribeKit

// MARK: - The row menu (redesign §4.6)

extension View {
    /// A recording row's context menu and VoiceOver actions, shared by the iPhone Library and the Mac list (redesign
    /// §4.6; favourites removed in round 2): Rename… · Tags ▸ · Copy transcript · Share… · Delete. The tag toggles and
    /// Copy are
    /// applied here; Rename, the tag picker and Delete hand back to the screen, which owns those alerts, the picker and
    /// the delete confirmation. Empty while the recording is capturing or gone (deleted by sync while on screen).
    ///
    /// - Parameters:
    ///   - tags: the recording's tags in display order (`recording.tags(resolvingIn:)` with the list's one dictionary);
    ///     Share's header lists them.
    ///   - allTags: every tag; the Tags submenu offers the first 8 in display order.
    ///   - onError: a failed tag or copy write. nil: the modifier shows its own alert.
    ///   - onShareWith: "Share with…" (`sharing-ui.md`): opens the screen's share sheet for this recording. Offered
    ///     for ready recordings while a share transport exists; nil leaves it out.
    func recordingRowActions(recording: Recording, tags: [Tag], allTags: [Tag], onRename: @escaping () -> Void,
                             onTagsPicker: @escaping () -> Void, onDelete: @escaping () -> Void,
                             onShareWith: (() -> Void)? = nil,
                             onError: ((Error) -> Void)? = nil) -> some View {
        modifier(RecordingRowMenu(recording: recording, tags: tags, allTags: allTags, onRename: onRename,
                                  onTagsPicker: onTagsPicker, onDelete: onDelete, onShareWith: onShareWith,
                                  onError: onError))
    }
}

/// The handlers `RecordingRow` turns into VoiceOver custom actions on its summary element (Tags…, Copy
/// transcript, Delete). `recordingRowActions` puts them in the environment of the row it wraps, so the actions and
/// the context menu always do the same thing.
struct RecordingRowAccessibilityActions {
    var openTags: () -> Void
    /// nil while the recording has nothing to copy (not ready, or no speech).
    var copyTranscript: (() -> Void)?
    var delete: () -> Void
}

extension EnvironmentValues {
    @Entry var recordingRowAccessibilityActions: RecordingRowAccessibilityActions? = nil
}

/// Menu wording: sentence case on the iPhone, macOS title case on the Mac (as the Mac's other menus are).
enum RecordingRowMenuCopy {
    static let rename = "Rename…"
    static let tags = "Tags"
    static let tagsPicker = "Tags…"
    static let share = "Share…"
    static let delete = "Delete"
    #if os(macOS)
    static let findTag = "Add or Find a Tag…"
    static let copyTranscript = "Copy Transcript"
    #else
    static let findTag = "Add or find a tag…"
    static let copyTranscript = "Copy transcript"
    #endif
    /// The Tags submenu lists at most this many tags; the picker has the rest.
    static let menuTagLimit = 8
}

private struct RecordingRowMenu: ViewModifier {
    @Environment(AppEnvironment.self) private var env
    let recording: Recording
    let tags: [Tag]
    let allTags: [Tag]
    let onRename: () -> Void
    let onTagsPicker: () -> Void
    let onDelete: () -> Void
    let onShareWith: (() -> Void)?
    let onError: ((Error) -> Void)?
    @State private var failure: RowFailure?
    /// A tag toggled off that takes a copy (or part of one) from someone: asked first (`sharing-ui.md`).
    @State private var untagging: UntagQuestion?
    @Environment(\.untagAsker) private var untagAsker

    func body(content: Content) -> some View {
        content
            .contextMenu {
                // A recording deleted (by sync) while its menu is open offers nothing: every action would fail.
                if offersActions { menu }
            }
            // Menu glyphs in ink, as in the transcript's menus: accent means only playing, selected or a link.
            .tint(DS.Colour.ink)
            .environment(\.recordingRowAccessibilityActions, offersActions ? accessibilityActions : nil)
            .alert(failure?.title ?? "", isPresented: Binding(get: { failure != nil }, set: { if !$0 { failure = nil } })) {
                Button("OK", role: .cancel) {}
            } message: {
                Text(failure?.message ?? "")
            }
            .untagQuestion($untagging) { removeTag($0) }
    }

    private var offersActions: Bool { !GoneModels.isGone(recording) && recording.stage != .capturing }

    /// Copy and Share need a finished transcript with words in it.
    private var hasText: Bool { recording.stage == .ready && !recording.noSpeech && recording.transcriptData != nil }

    @ViewBuilder private var menu: some View {
        Button(RecordingRowMenuCopy.rename, systemImage: "pencil", action: onRename)
        tagsMenu
        if hasText {
            Button(RecordingRowMenuCopy.copyTranscript, systemImage: "doc.on.doc", action: copyTranscript)
            RowShareLink(recording: recording, tags: tags, hideFillers: env.settings.removeFillers)
        }
        if let onShareWith, recording.stage == .ready, env.sync?.sharing != nil {
            Button(SharingCopy(platform: .current).shareWith, systemImage: "person.2", action: onShareWith)
                .accessibilityIdentifier(AX.Library.rowMenuShareWith)
        }
        Divider()
        Button(RecordingRowMenuCopy.delete, systemImage: "trash", role: .destructive, action: onDelete)
    }

    /// Up to 8 tags as checkmark toggles that apply at once, then the picker; with no tags yet, the picker alone.
    @ViewBuilder private var tagsMenu: some View {
        if allTags.isEmpty {
            Button(RecordingRowMenuCopy.tagsPicker, systemImage: "face.smiling", action: onTagsPicker)
        } else {
            Menu {
                ForEach(allTags.sorted(by: Folder.displayOrder).prefix(RecordingRowMenuCopy.menuTagLimit)) { tag in
                    Toggle(isOn: Binding(get: { recording.hasTag(tag.id) }, set: { setTag(tag.id, on: $0) })) {
                        TagMenuLabel(emoji: tag.displayEmoji, title: tag.title,
                                     emojiLine: tag.title.isEmpty ? tag.displayEmoji : "\(tag.displayEmoji)  \(tag.title)")
                    }
                }
                Divider()
                Button(RecordingRowMenuCopy.findTag, action: onTagsPicker)
            } label: {
                Label(RecordingRowMenuCopy.tags, systemImage: "face.smiling")
            }
        }
    }

    private var accessibilityActions: RecordingRowAccessibilityActions {
        RecordingRowAccessibilityActions(
            openTags: onTagsPicker,
            copyTranscript: hasText ? { copyTranscript() } : nil,
            delete: onDelete)
    }

    // MARK: Actions

    private func setTag(_ id: UUID, on: Bool) {
        guard !GoneModels.isGone(recording) else { return }
        if !on {
            switch UntagQuestion.make(env: env, tagID: id, recording: recording) {
            case .remove: break
            case .ask(let question):
                // From the row's context menu: asked once the menu has gone.
                if let untagAsker { UntagQuestion.ask(question, untagAsker) } else { UntagQuestion.ask(question) { untagging = $0 } }
                return
            case .refuse:
                // Who would lose a copy cannot be read: the tag stays (a removal never applies without asking).
                report(StoreError.invariant(SharingCopy.couldntChangeLevel), title: TagCopy.updateFailed)
                return
            }
        }
        do {
            if on { try env.store.addTag(id, toRecording: recording.id) } else {
                try env.store.removeTag(id, fromRecording: recording.id)
            }
        } catch {
            report(error, title: TagCopy.updateFailed)
        }
    }

    private func removeTag(_ question: UntagQuestion) {
        guard !GoneModels.isGone(recording) else { return }
        do { try env.store.removeTag(question.tagID, fromRecording: question.recordingID) } catch {
            report(error, title: TagCopy.updateFailed)
        }
    }

    /// The manual copy: always with speakers and times (redesign §0, "Copy settings"); only Hide filler words applies.
    /// Through `TranscriptCommands`, the one copy path: the toast shows on the transcript when it is open (the Mac's
    /// selected row), else on the list's `copyFeedbackToast()` host; VoiceOver hears the same words.
    private func copyTranscript() {
        guard !GoneModels.isGone(recording), recording.transcriptData != nil else { return }
        TranscriptCommands.copy(recording, style: .withSpeakersAndTimes, hideFillers: env.settings.removeFillers)
    }

    private func report(_ error: Error, title: String) {
        if let onError { onError(error) } else { failure = RowFailure(title: title, message: LibraryErrors.message(for: error)) }
    }
}

private struct RowFailure: Equatable {
    var title: String
    var message: String
}

/// "Share…": the transcript as a text file with its header. A view of its own so the transcript is decoded only when
/// the menu is built, not on every pass of the row's body.
private struct RowShareLink: View {
    let recording: Recording
    let tags: [Tag]
    let hideFillers: Bool

    var body: some View {
        if let data = recording.transcriptData, let document = try? TranscriptDocument.decode(data) {
            let export = RecordingText.export(recording, document: document, tags: tags, hideFillers: hideFillers)
            ShareLink(item: export, preview: SharePreview(export.fileName)) {
                Label(RecordingRowMenuCopy.share, systemImage: "square.and.arrow.up")
            }
        }
    }
}
