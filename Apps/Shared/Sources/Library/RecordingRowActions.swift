import SwiftUI
import TranscribeCore
import TranscribeKit

// MARK: - The row menu (redesign §4.6)

extension View {
    /// A recording row's context menu and VoiceOver actions, shared by the iPhone Library and the Mac list (redesign
    /// §4.6): Rename… · Tags ▸ · Favourite · Copy transcript · Share… · Delete. Favourite, the tag toggles and Copy are
    /// applied here; Rename, the tag picker and Delete hand back to the screen, which owns those alerts, the picker and
    /// the delete confirmation. Empty while the recording is capturing or gone (deleted by sync while on screen).
    ///
    /// - Parameters:
    ///   - tags: the recording's tags in display order (`recording.tags(resolvingIn:)` with the list's one dictionary);
    ///     Share's header lists them.
    ///   - allTags: every tag; the Tags submenu offers the first 8 in display order.
    ///   - onError: a failed favourite, tag or copy write. nil: the modifier shows its own alert.
    func recordingRowActions(recording: Recording, tags: [Tag], allTags: [Tag], onRename: @escaping () -> Void,
                             onTagsPicker: @escaping () -> Void, onDelete: @escaping () -> Void,
                             onError: ((Error) -> Void)? = nil) -> some View {
        modifier(RecordingRowMenu(recording: recording, tags: tags, allTags: allTags, onRename: onRename,
                                  onTagsPicker: onTagsPicker, onDelete: onDelete, onError: onError))
    }
}

/// The handlers `RecordingRow` turns into VoiceOver custom actions on its summary element (Favourite, Tags…, Copy
/// transcript, Delete). `recordingRowActions` puts them in the environment of the row it wraps, so the actions and
/// the context menu always do the same thing.
struct RecordingRowAccessibilityActions {
    var favouriteTitle: String
    var toggleFavourite: () -> Void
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
    static let favourite = "Favourite"
    static let share = "Share…"
    static let delete = "Delete"
    #if os(macOS)
    static let findTag = "Add or Find a Tag…"
    static let unfavourite = "Remove from Favourites"
    static let copyTranscript = "Copy Transcript"
    #else
    static let findTag = "Add or find a tag…"
    static let unfavourite = "Remove from favourites"
    static let copyTranscript = "Copy transcript"
    #endif
    /// VoiceOver hears this after Copy transcript (the row has no toast of its own).
    static let copiedAnnouncement = "Copied with speakers and times"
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
    let onError: ((Error) -> Void)?
    @State private var failure: RowFailure?

    func body(content: Content) -> some View {
        content
            .contextMenu {
                // A recording deleted (by sync) while its menu is open offers nothing: every action would fail.
                if offersActions { menu }
            }
            .environment(\.recordingRowAccessibilityActions, offersActions ? accessibilityActions : nil)
            .alert(failure?.title ?? "", isPresented: Binding(get: { failure != nil }, set: { if !$0 { failure = nil } })) {
                Button("OK", role: .cancel) {}
            } message: {
                Text(failure?.message ?? "")
            }
    }

    private var offersActions: Bool { !GoneModels.isGone(recording) && recording.stage != .capturing }

    /// Copy and Share need a finished transcript with words in it.
    private var hasText: Bool { recording.stage == .ready && !recording.noSpeech && recording.transcriptData != nil }

    @ViewBuilder private var menu: some View {
        Button(RecordingRowMenuCopy.rename, systemImage: "pencil", action: onRename)
        tagsMenu
        Button(recording.isFavourite ? RecordingRowMenuCopy.unfavourite : RecordingRowMenuCopy.favourite,
               systemImage: recording.isFavourite ? "star.slash" : "star") {
            setFavourite(!recording.isFavourite)
        }
        if hasText {
            Button(RecordingRowMenuCopy.copyTranscript, systemImage: "doc.on.doc", action: copyTranscript)
            RowShareLink(recording: recording, tags: tags, hideFillers: env.settings.removeFillers)
        }
        Divider()
        Button(RecordingRowMenuCopy.delete, systemImage: "trash", role: .destructive, action: onDelete)
    }

    /// Up to 8 tags as checkmark toggles that apply at once, then the picker; with no tags yet, the picker alone.
    @ViewBuilder private var tagsMenu: some View {
        if allTags.isEmpty {
            Button(RecordingRowMenuCopy.tagsPicker, systemImage: "tag", action: onTagsPicker)
        } else {
            Menu {
                ForEach(allTags.sorted(by: Folder.displayOrder).prefix(RecordingRowMenuCopy.menuTagLimit)) { tag in
                    Toggle(tag.name, isOn: Binding(get: { recording.hasTag(tag.id) },
                                                   set: { setTag(tag.id, on: $0) }))
                }
                Divider()
                Button(RecordingRowMenuCopy.findTag, action: onTagsPicker)
            } label: {
                Label(RecordingRowMenuCopy.tags, systemImage: "tag")
            }
        }
    }

    private var accessibilityActions: RecordingRowAccessibilityActions {
        RecordingRowAccessibilityActions(
            favouriteTitle: recording.isFavourite ? RecordingRowMenuCopy.unfavourite : RecordingRowMenuCopy.favourite,
            toggleFavourite: { setFavourite(!recording.isFavourite) },
            openTags: onTagsPicker,
            copyTranscript: hasText ? { copyTranscript() } : nil,
            delete: onDelete)
    }

    // MARK: Actions

    private func setFavourite(_ on: Bool) {
        guard !GoneModels.isGone(recording) else { return }
        do { try env.store.setFavourite(id: recording.id, on) } catch { report(error, title: "Something went wrong") }
    }

    private func setTag(_ id: UUID, on: Bool) {
        guard !GoneModels.isGone(recording) else { return }
        do {
            if on { try env.store.addTag(id, toRecording: recording.id) } else {
                try env.store.removeTag(id, fromRecording: recording.id)
            }
        } catch {
            report(error, title: TagCopy.updateFailed)
        }
    }

    /// The manual copy: always with speakers and times (redesign §0, "Copy settings"); only Hide filler words applies.
    private func copyTranscript() {
        guard !GoneModels.isGone(recording), let data = recording.transcriptData else { return }
        do {
            let document = try TranscriptDocument.decode(data)
            Pasteboard.copy(RecordingText.copy(recording, document: document, style: .withSpeakersAndTimes,
                                               hideFillers: env.settings.removeFillers))
            AccessibilityNotification.Announcement(RecordingRowMenuCopy.copiedAnnouncement).post()
        } catch {
            report(error, title: "Couldn't copy the transcript")
        }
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

// MARK: - The menu before the redesign

/// The row's menu before the redesign (Rename, Favourite, Move to folder, Delete), kept only while `LibraryView` and
/// `MacRecordingList` still use it; they move to `recordingRowActions(...)` and F2 deletes this.
/// Favourite and Move are applied here; Rename, New folder and Delete hand back to the screen.
struct RecordingRowActions: ViewModifier {
    @Environment(AppEnvironment.self) private var env
    let recording: Recording
    let folders: [Folder]
    let onRename: () -> Void
    let onNewFolder: () -> Void
    let onDelete: () -> Void
    let onError: (Error) -> Void

    func body(content: Content) -> some View {
        content.contextMenu {
            // A recording deleted (by sync) while its menu is open offers nothing: every action would fail.
            if !GoneModels.isGone(recording), recording.stage != .capturing {
                Button("Rename", systemImage: "pencil") { onRename() }
                Button(recording.isFavourite ? "Unfavourite" : "Favourite",
                       systemImage: recording.isFavourite ? "star.slash" : "star") {
                    setFavourite(!recording.isFavourite)
                }
                Menu("Move to folder", systemImage: "folder") {
                    Button {
                        move(to: nil)
                    } label: {
                        if recording.folder == nil { Label("No folder", systemImage: "checkmark") } else { Text("No folder") }
                    }
                    ForEach(folders) { folder in
                        Button {
                            move(to: folder.id)
                        } label: {
                            if recording.folder?.id == folder.id {
                                Label(folder.name, systemImage: "checkmark")
                            } else {
                                Text(folder.name)
                            }
                        }
                    }
                    Divider()
                    Button("New folder…", systemImage: "folder.badge.plus") { onNewFolder() }
                }
                Divider()
                Button("Delete", systemImage: "trash", role: .destructive) { onDelete() }
            }
        }
    }

    private func setFavourite(_ on: Bool) {
        do { try env.store.setFavourite(id: recording.id, on) } catch { onError(error) }
    }

    private func move(to folderID: UUID?) {
        do { try env.store.move(recordingID: recording.id, toFolder: folderID) } catch { onError(error) }
    }
}
