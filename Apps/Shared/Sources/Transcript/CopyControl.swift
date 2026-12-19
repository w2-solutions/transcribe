import SwiftUI
import TranscribeCore
import TranscribeDesign
import TranscribeKit
import UniformTypeIdentifiers

/// The one code path for copying, sharing and exporting a stored transcript (redesign §4.11, §5.1). The transcript's
/// Copy control, the Library row menu's Copy transcript and, on the Mac, ⇧⌘C, ⌥⇧⌘C, ⇧⌘E and ⌘F (`MacCommands`) all
/// call these, so every copy
/// has the same text (`RecordingText`) and the same feedback: an open transcript of that recording morphs its Copy
/// glyph to a checkmark and shows the toast; VoiceOver always hears the same words.
@MainActor
enum TranscriptCommands {
    /// Posted after `copy`: `object` is the recording's id, `userInfo["style"]` the `TranscriptCopy.Style`.
    static let didCopy = Notification.Name("ai.w2solutions.transcribe.transcriptDidCopy")
    /// Asks the open transcript of the recording (`object`) to show its Export… save panel (Mac).
    static let exportRequest = Notification.Name("ai.w2solutions.transcribe.transcriptExportRequest")
    /// Asks the open transcript of the recording (`object`) to open Find in transcript.
    static let findRequest = Notification.Name("ai.w2solutions.transcribe.transcriptFindRequest")
    /// Asks the open transcript of the recording (`object`) to show its tag picker (Mac ⌘T).
    static let tagsRequest = Notification.Name("ai.w2solutions.transcribe.transcriptTagsRequest")
    /// Asks the open transcript of the recording (`object`) to start renaming its title in place (round 2, D1).
    static let renameRequest = Notification.Name("ai.w2solutions.transcribe.transcriptRenameRequest")

    /// "Copied with speakers and times" / "Copied as text": the toast and the VoiceOver announcement.
    static func copiedText(_ style: TranscriptCopy.Style, hasSpeakers: Bool = true) -> String {
        switch style {
        case .withSpeakersAndTimes: hasSpeakers ? "Copied with speakers and times" : "Copied with times"
        case .textOnly: "Copied as text"
        }
    }

    /// Copies the recording's transcript in `style` (Copy, ⇧⌘C: `.withSpeakersAndTimes`; Copy text only, ⌥⇧⌘C:
    /// `.textOnly`; the Library row menu's Copy transcript). Never reads a copy setting; `hideFillers` is Hide filler
    /// words. Returns false when there is no text to copy (nothing is put on the clipboard then).
    ///
    /// Feedback: an open transcript of the recording morphs its glyph and shows the toast; when none is on screen
    /// (a copy from a Library row), the screen's `copyFeedbackToast()` host shows the same toast. Either way VoiceOver
    /// hears the toast's words once.
    @discardableResult
    static func copy(_ recording: Recording, style: TranscriptCopy.Style, hideFillers: Bool) -> Bool {
        guard let document = recording.transcript else { return false }
        let text = RecordingText.copy(recording, document: document, style: style, hideFillers: hideFillers)
        guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return false }
        Pasteboard.copy(text)
        let hasSpeakers = document.turns.contains { $0.effectiveSpeakerKey != nil }
        let words = copiedText(style, hasSpeakers: hasSpeakers)
        AccessibilityNotification.Announcement(words).post()
        NotificationCenter.default.post(name: didCopy, object: recording.id,
                                        userInfo: ["style": style, "text": words,
                                                   "shownByTranscript": isShown(recording.id)])
        return true
    }

    // MARK: Which transcripts are on screen

    /// Open transcripts by recording id (a count: the Mac can briefly hold the outgoing and incoming view of the same
    /// recording). Lets a copy made elsewhere know whether a transcript will show its feedback.
    private static var shown: [UUID: Int] = [:]

    static func transcriptAppeared(_ id: UUID) { shown[id, default: 0] += 1 }

    static func transcriptDisappeared(_ id: UUID) {
        guard let n = shown[id] else { return }
        shown[id] = n > 1 ? n - 1 : nil
    }

    /// A transcript of this recording is on screen (it shows copy feedback and takes export and find requests).
    static func isShown(_ id: UUID) -> Bool { shown[id] != nil }

    /// Share… and Export…: the named `.txt` with the header (title, date and length, speakers, tags) and the body
    /// with speakers and times. Nil without a transcript.
    static func export(_ recording: Recording, hideFillers: Bool) -> TranscriptExport? {
        guard let document = recording.transcript else { return nil }
        return RecordingText.export(recording, document: document, tags: recording.tags, hideFillers: hideFillers)
    }

    /// ⇧⌘E on the Mac: the visible transcript of `recordingID` opens its save panel (the same as Copy ▸ Export…).
    /// False when no transcript of it is on screen; the caller then exports `export(_:hideFillers:)` itself.
    @discardableResult
    static func requestExport(recordingID: UUID) -> Bool {
        guard isShown(recordingID) else { return false }
        NotificationCenter.default.post(name: exportRequest, object: recordingID)
        return true
    }

    /// ⌘T on the Mac: the transcript of `recordingID` shows its tag picker, anchored to its "Add tag" while that is on
    /// screen. False when no transcript of it is on screen (the list then anchors the picker to the row).
    @discardableResult
    static func requestTags(recordingID: UUID) -> Bool {
        guard isShown(recordingID) else { return false }
        NotificationCenter.default.post(name: tagsRequest, object: recordingID)
        return true
    }

    /// Rename… for a recording whose transcript is on screen (the Mac list's row menu, the Mac's selected row): its
    /// title turns into a field in place (round 2, D1). False when none is on screen; the caller then renames its own
    /// way.
    @discardableResult
    static func requestRename(recordingID: UUID) -> Bool {
        guard isShown(recordingID) else { return false }
        NotificationCenter.default.post(name: renameRequest, object: recordingID)
        return true
    }

    /// ⌘F on the Mac while a transcript is shown: opens its Find in transcript bar. False when none is on screen.
    @discardableResult
    static func requestFind(recordingID: UUID) -> Bool {
        guard isShown(recordingID) else { return false }
        NotificationCenter.default.post(name: findRequest, object: recordingID)
        return true
    }

    /// Find texts waiting for a transcript that is about to appear (a search result opened with a keyword on).
    private static var pendingFind: [UUID: String] = [:]

    /// A Library search result opened with a keyword on (round 3): its transcript opens with Find in transcript
    /// already showing `text` at its first match, the keyboard left down. Posted at once when that transcript is on
    /// screen; otherwise kept until it appears (`takePendingFind`).
    static func openWithFind(recordingID: UUID, text: String) {
        if isShown(recordingID) {
            NotificationCenter.default.post(name: findRequest, object: recordingID, userInfo: ["text": text])
        } else {
            pendingFind[recordingID] = text
        }
    }

    /// The find text waiting for this transcript, once.
    static func takePendingFind(_ recordingID: UUID) -> String? {
        pendingFind.removeValue(forKey: recordingID)
    }

    /// Asks the open transcript of the recording (`object`) to scroll to the section starting at `userInfo["start"]`
    /// (V13, `tag-sections.md`).
    static let sectionRequest = Notification.Name("ai.w2solutions.transcribe.transcriptSectionRequest")
    private static var pendingSection: [UUID: Double] = [:]

    /// A result found by a section's tag (Liam, 2026-12-18): its transcript opens at that section. Posted at once when
    /// the transcript is on screen; otherwise kept until it appears (`takePendingSection`).
    static func openAtSection(recordingID: UUID, start: Double) {
        if isShown(recordingID) {
            NotificationCenter.default.post(name: sectionRequest, object: recordingID, userInfo: ["start": start])
        } else {
            pendingSection[recordingID] = start
        }
    }

    static func takePendingSection(_ recordingID: UUID) -> Double? {
        pendingSection.removeValue(forKey: recordingID)
    }
}

extension View {
    /// The copy toast for copies no open transcript shows (a Library row's Copy transcript, ⇧⌘C with the transcript
    /// off screen): the same words and id as the transcript's own toast. Put it on the screen that hosts the rows.
    func copyFeedbackToast() -> some View {
        modifier(CopyFeedbackToast())
    }
}

private struct CopyFeedbackToast: ViewModifier {
    @State private var text: String?

    func body(content: Content) -> some View {
        content
            .toast(text, systemImage: "checkmark", id: AX.Transcript.copiedToast)
            .onReceive(NotificationCenter.default.publisher(for: TranscriptCommands.didCopy)) { note in
                guard note.userInfo?["shownByTranscript"] as? Bool == false,
                      let words = note.userInfo?["text"] as? String else { return }
                // Nil first, so the same words show again on a second copy.
                text = nil
                Task {
                    await Task.yield()
                    text = words
                }
            }
    }
}

/// The Copy control at the top right of a transcript (redesign §4.11): a click or tap copies with speakers and times;
/// a long press (iPhone) or the menu arrow (Mac) offers Copy text only, Copy summary (with a ready summary), Share…
/// and (Mac) Export….
struct CopyControl: View {
    enum Layout { case ready, processing }

    let layout: Layout
    /// The glyph shows a checkmark for 1.5 s after any copy of this transcript.
    let didCopy: Bool
    let onCopy: (TranscriptCopy.Style) -> Void
    /// Share…: the named text file; nil hides the item (the processing layout has none).
    let share: TranscriptExport?
    /// Export… (Mac only).
    let onExport: (() -> Void)?
    /// Copy summary: nil hides it (no ready summary).
    var onCopySummary: (() -> Void)? = nil
    /// Share with… (iPhone; `sharing-ui.md`): the share sheet for this recording. nil hides it (the Mac has a toolbar
    /// item of its own).
    var onShareWith: (() -> Void)? = nil

    /// Mac (glass build of 2026-12-19): drawn for a `GlassToolbarGroup`: "Copy" as a `GlassToolbarButton` (a click
    /// copies with speakers and times) and a small arrow after it that opens the same menu.
    var glass: Bool = false
    /// The glass form's title; false leaves the symbol alone (a narrow window).
    var showsTitle: Bool = true

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        if glass {
            HStack(spacing: 0) {
                GlassToolbarButton(showsTitle ? "Copy" : nil, systemImage: didCopy ? "checkmark" : "doc.on.doc",
                                   help: Self.title("Copy with speakers and times", mac: "Copy with Speakers and Times (⇧⌘C)"),
                                   id: AX.Transcript.copyButton) {
                    onCopy(.withSpeakersAndTimes)
                }
                Menu {
                    items
                } label: {
                    Image(systemName: "chevron.down")
                        .font(.system(size: 8, weight: .bold))
                        .foregroundStyle(DS.Colour.secondary)
                        .frame(width: 16, height: 28)
                        .contentShape(Rectangle())
                }
                .menuStyle(.button)
                .buttonStyle(.plain)
                .menuIndicator(.hidden)
                .fixedSize()
                .help(Self.title("Copy options", mac: "Copy Options"))
                .accessibilityLabel("Copy options")
                .accessibilityIdentifier(AX.Transcript.copyMenuArrow)
            }
        } else {
            Menu {
                items
            } label: {
                Label("Copy", systemImage: didCopy ? "checkmark" : "doc.on.doc")
                    .contentTransition(reduceMotion ? .identity : .symbolEffect(.replace))
            } primaryAction: {
                onCopy(.withSpeakersAndTimes)
            }
            #if os(iOS)
            // The Mac shows the menu arrow (a click on the body copies, the arrow opens the menu): with it hidden the
            // menu opened only on a press and hold, which nothing on screen suggests (F2, 2026-12-04).
            .menuIndicator(.hidden)
            #endif
            .help(Self.title("Copy with speakers and times", mac: "Copy with Speakers and Times (⇧⌘C)"))
            .accessibilityLabel(Self.title("Copy with speakers and times", mac: "Copy transcript"))
            .accessibilityIdentifier(AX.Transcript.copyButton)
        }
    }

    @ViewBuilder private var items: some View {
        Button(withTimesTitle, systemImage: "doc.on.doc") { onCopy(.withSpeakersAndTimes) }
            .accessibilityIdentifier(AX.Transcript.CopyMenu.withSpeakers)
        Button(Self.title("Copy text only", mac: "Copy Text Only"), systemImage: "text.alignleft") { onCopy(.textOnly) }
            .accessibilityIdentifier(AX.Transcript.CopyMenu.textOnly)
        if let onCopySummary {
            Button(SummaryCopy().copySummary, systemImage: "text.append", action: onCopySummary)
                .accessibilityIdentifier(AX.Transcript.CopyMenu.summary)
        }
        if share != nil || onExport != nil || onShareWith != nil {
            Divider()
        }
        if let share {
            ShareLink(item: share, preview: SharePreview(share.fileName)) {
                Label("Share…", systemImage: "square.and.arrow.up")
            }
            .accessibilityIdentifier(AX.Transcript.Menu.shareText)
        }
        if let onShareWith {
            Button(SharingCopy(platform: .current).shareWith, systemImage: "person.2", action: onShareWith)
                .accessibilityIdentifier(AX.Transcript.copyMenuShareWith)
        }
        #if os(macOS)
        if let onExport {
            Button("Export…", systemImage: "square.and.arrow.down", action: onExport)
                .accessibilityIdentifier(AX.Transcript.CopyMenu.export)
        }
        #endif
    }

    private var withTimesTitle: String {
        layout == .ready ? Self.title("Copy with speakers and times", mac: "Copy with Speakers and Times")
            : Self.title("Copy with times", mac: "Copy with Times")
    }

    /// Sentence case on the iPhone, macOS title case on the Mac (spec section 6).
    static func title(_ phone: String, mac: String) -> String {
        #if os(macOS)
        mac
        #else
        phone
        #endif
    }
}

extension View {
    /// Mac: the Export… save panel for `export` (a plain-text file with the export's file name).
    @ViewBuilder
    func transcriptExporter(isPresented: Binding<Bool>, export: TranscriptExport?,
                            onError: @escaping (String) -> Void) -> some View {
        #if os(macOS)
        fileExporter(isPresented: isPresented, item: export, contentTypes: [.plainText],
                     defaultFilename: export?.fileName) { result in
            if case .failure(let error) = result { onError(error.localizedDescription) }
        }
        #else
        self
        #endif
    }
}
