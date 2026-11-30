import SwiftUI
import TranscribeCore
import TranscribeDesign
import TranscribeKit
import UniformTypeIdentifiers

/// The one code path for copying, sharing and exporting a stored transcript (redesign §4.11, §5.1). The transcript's
/// Copy control, its turn menu and, on the Mac, ⇧⌘C, ⌥⇧⌘C, ⇧⌘E and ⌘F (`MacCommands`) all call these, so every copy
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

    /// "Copied with speakers and times" / "Copied as text": the toast and the VoiceOver announcement.
    static func copiedText(_ style: TranscriptCopy.Style, hasSpeakers: Bool = true) -> String {
        switch style {
        case .withSpeakersAndTimes: hasSpeakers ? "Copied with speakers and times" : "Copied with times"
        case .textOnly: "Copied as text"
        }
    }

    /// Copies the recording's transcript in `style` (Copy, ⇧⌘C: `.withSpeakersAndTimes`; Copy text only, ⌥⇧⌘C:
    /// `.textOnly`). Never reads a copy setting; `hideFillers` is Hide filler words. Returns false when there is no
    /// text to copy (nothing is put on the clipboard then).
    @discardableResult
    static func copy(_ recording: Recording, style: TranscriptCopy.Style, hideFillers: Bool) -> Bool {
        guard let document = recording.transcript else { return false }
        let text = RecordingText.copy(recording, document: document, style: style, hideFillers: hideFillers)
        guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return false }
        Pasteboard.copy(text)
        let hasSpeakers = document.turns.contains { $0.effectiveSpeakerKey != nil }
        AccessibilityNotification.Announcement(copiedText(style, hasSpeakers: hasSpeakers)).post()
        NotificationCenter.default.post(name: didCopy, object: recording.id, userInfo: ["style": style])
        return true
    }

    /// Share… and Export…: the named `.txt` with the header (title, date and length, speakers, tags) and the body
    /// with speakers and times. Nil without a transcript.
    static func export(_ recording: Recording, hideFillers: Bool) -> TranscriptExport? {
        guard let document = recording.transcript else { return nil }
        return RecordingText.export(recording, document: document, tags: recording.tags, hideFillers: hideFillers)
    }

    /// ⇧⌘E on the Mac: the visible transcript of `recordingID` opens its save panel (the same as Copy ▸ Export…).
    static func requestExport(recordingID: UUID) {
        NotificationCenter.default.post(name: exportRequest, object: recordingID)
    }

    /// ⌘F on the Mac while a transcript is shown: opens its Find in transcript bar.
    static func requestFind(recordingID: UUID) {
        NotificationCenter.default.post(name: findRequest, object: recordingID)
    }
}

/// The Copy control at the top right of a transcript (redesign §4.11): a click or tap copies with speakers and times;
/// a long press (iPhone) or the menu arrow (Mac) offers Copy text only, Share… and (Mac) Export….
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

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        Menu {
            Button(withTimesTitle, systemImage: "doc.on.doc") { onCopy(.withSpeakersAndTimes) }
                .accessibilityIdentifier(AX.Transcript.CopyMenu.withSpeakers)
            Button(Self.title("Copy text only", mac: "Copy Text Only"), systemImage: "text.alignleft") { onCopy(.textOnly) }
                .accessibilityIdentifier(AX.Transcript.CopyMenu.textOnly)
            if share != nil || onExport != nil {
                Divider()
            }
            if let share {
                ShareLink(item: share, preview: SharePreview(share.fileName)) {
                    Label("Share…", systemImage: "square.and.arrow.up")
                }
                .accessibilityIdentifier(AX.Transcript.Menu.shareText)
            }
            #if os(macOS)
            if let onExport {
                Button("Export…", systemImage: "square.and.arrow.down", action: onExport)
                    .accessibilityIdentifier(AX.Transcript.CopyMenu.export)
            }
            #endif
        } label: {
            Label("Copy", systemImage: didCopy ? "checkmark" : "doc.on.doc")
                .contentTransition(reduceMotion ? .identity : .symbolEffect(.replace))
        } primaryAction: {
            onCopy(.withSpeakersAndTimes)
        }
        .menuIndicator(.hidden)
        .help(Self.title("Copy with speakers and times", mac: "Copy with Speakers and Times (⇧⌘C)"))
        .accessibilityLabel("Copy transcript")
        .accessibilityIdentifier(AX.Transcript.copyButton)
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
