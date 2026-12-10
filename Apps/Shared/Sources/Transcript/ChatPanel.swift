import SwiftUI
import TranscribeCore
import TranscribeDesign
import TranscribeKit

/// The chat with one transcript (`summaries-ui.md` "Decisions: chat UI"): the iPhone's sheet and the Mac's inspector.
/// A header ("Chat", New Chat, Done on the iPhone); the messages, newest at the bottom (a question in a trailing bubble,
/// an answer in plain ink text with no bubble); an empty chat shows the note and two suggestions; an unavailable chat
/// shows why and no input bar. While an answer is made, "Answering" shows before its first words and Send becomes
/// Stop (on the Mac Esc stops too). Nothing here is saved: the `TranscriptChat` lives as long as the transcript's view.
///
/// An answer's text goes through `answerText` on its way to the row, as an `AttributedString`. The transcript hands in
/// `ChatCitations.attributed` (O2): while its audio can play here, times such as "[0:04]" are links to
/// `transcribe-time://<seconds>`, which this panel's `openURL` turns into `onPlayAt`; otherwise they read as text. On
/// the iPhone, while the recording plays, the header has a play/pause control, since the player bar is under the sheet.
struct ChatPanel: View {
    let chat: TranscriptChat
    /// The iPhone's Done (closes the sheet; the chat is kept). Nil on the Mac.
    var onDone: (() -> Void)? = nil
    /// The Mac's "Open Settings" when the chosen model is not set up. Nil: not offered.
    var onOpenSettings: (() -> Void)? = nil
    /// New Chat (D18): the transcript replaces this chat with a new one, with the model the list picks now. Nil (a
    /// shared copy, which always uses Apple's model): New Chat clears this chat.
    var onNewChat: (() -> Void)? = nil
    /// What an answer's text shows as (O2: times that play are links).
    var answerText: (String) -> AttributedString = { AttributedString($0) }
    /// A time in an answer was chosen (O2): play the recording from there, in seconds.
    var onPlayAt: ((TimeInterval) -> Void)? = nil
    /// iPhone (O2): the recording's audio, for the header's play/pause while it plays. Nil on the Mac, whose player bar
    /// stays in view beside the inspector.
    var playbackURL: URL? = nil

    @Environment(AppEnvironment.self) private var env
    @State private var draft = ""
    /// The field's caret or selection (the Mac's ⇧Return adds its line there).
    @State private var draftSelection: TextSelection?
    @FocusState private var fieldFocused: Bool

    private let copy = SummaryCopy()

    var body: some View {
        VStack(spacing: 0) {
            header
            Divider()
            switch chat.availability {
            case .available:
                messages
                if chat.rowRemoved { rowRemovedLine } else { inputBar }
            case .unavailable where chat.rowRemoved:
                unavailable(SummaryCopy.chatRowRemoved, settings: nil)
            case .unavailable(let reason):
                // Apple Intelligence's own reasons while this device lists only Apple's model; otherwise the list is
                // where to look ("Chat needs a model that's ready on this Mac. Check Settings → Summaries.").
                let onlyApple = env.ranking?.ownRowsAreOnlyApple ?? true
                unavailable(copy.chatUnavailable(reason, onlyApple: onlyApple),
                            settings: reason == .notSetUp || !onlyApple ? onOpenSettings : nil)
            case .noText:
                unavailable(SummaryCopy.noText, settings: nil)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .screenBackground()
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier(AX.Chat.panel)
        // A new chat (New Chat, or an empty chat picking its model again) prepares too.
        .task(id: ObjectIdentifier(chat)) { await chat.prepare() }
        // Apple Intelligence turned on or off, or the model became ready, while the panel shows.
        .onChange(of: env.providers?.availabilityRevision) { chat.refreshAvailability() }
        // VoiceOver hears a finished answer once (the streaming text itself only updates frequently).
        .onChange(of: chat.messages.last?.status) { _, status in
            guard status == .done, let last = chat.messages.last, last.role == .answer else { return }
            AccessibilityNotification.Announcement(last.text).post()
        }
        #if os(macOS)
        .onKeyPress(.escape) {
            // Esc stops an answer; otherwise it is left to Find's close button and the window.
            guard chat.isResponding else { return .ignored }
            chat.stop()
            return .handled
        }
        #endif
    }

    // MARK: Header

    private var header: some View {
        HStack(spacing: 8) {
            Text(SummaryCopy.chatTitle)
                .font(DS.Typo.headline)
                .foregroundStyle(DS.Colour.ink)
                .accessibilityAddTraits(.isHeader)
            Spacer(minLength: 8)
            if let playbackURL {
                ChatPlayPause(url: playbackURL)
            }
            Button {
                draft = ""
                if let onNewChat { onNewChat() } else { chat.reset() }
            } label: {
                Label(copy.newChat, systemImage: "square.and.pencil")
                    .labelStyle(.iconOnly)
                    .font(.system(size: 17, weight: .regular))
                    .foregroundStyle(DS.Colour.ink)
                    .frame(minWidth: DS.Space.hit, minHeight: DS.Space.hit)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            // D18: also while the chat can't run (its model unavailable or its row removed), to pick another model.
            .disabled(onNewChat == nil ? chat.messages.isEmpty : !chat.offersNewChat)
            .help(copy.newChat)
            .accessibilityLabel(copy.newChat)
            .accessibilityIdentifier(AX.Chat.newChat)
            if let onDone {
                Button(SummaryCopy.done, action: onDone)
                    .font(DS.Typo.headline)
                    .foregroundStyle(DS.Colour.ink)
                    .frame(minHeight: DS.Space.hit)
                    .accessibilityIdentifier(AX.Chat.done)
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 6)
    }

    // MARK: Messages

    private var messages: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 14) {
                if chat.messages.isEmpty {
                    emptyState
                }
                ForEach(Array(chat.messages.enumerated()), id: \.element.id) { i, message in
                    ChatMessageRow(index: i, message: message,
                                   content: message.role == .answer ? answerText(message.text) : AttributedString(message.text))
                        .equatable()
                }
            }
            .padding(16)
        }
        .defaultScrollAnchor(.bottom)
        .scrollDismissesKeyboard(.interactively)
        // A time in an answer (O2) plays the recording from there; any other link opens as usual.
        .environment(\.openURL, OpenURLAction { url in
            guard let seconds = ChatCitations.seconds(from: url) else { return .systemAction }
            onPlayAt?(seconds)
            return .handled
        })
    }

    /// The note and the two suggestions; a suggestion asks itself.
    private var emptyState: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(copy.chatNote)
                .font(DS.Typo.meta)
                .foregroundStyle(DS.Colour.secondary)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier(AX.Chat.note)
            ForEach(Array(SummaryCopy.suggestions.enumerated()), id: \.offset) { i, suggestion in
                Button {
                    chat.send(suggestion)
                } label: {
                    Text(suggestion)
                        .font(DS.Typo.subheadline)
                        .foregroundStyle(DS.Colour.ink)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 8)
                        .background(Capsule(style: .continuous).strokeBorder(DS.Colour.chipStroke, lineWidth: 1))
                        .contentShape(Capsule(style: .continuous))
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier(AX.Chat.suggestion(i))
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    // MARK: Input

    private var inputBar: some View {
        HStack(alignment: .bottom, spacing: 8) {
            TextField(SummaryCopy.chatPrompt, text: $draft, selection: $draftSelection, axis: .vertical)
                .lineLimit(1...5)
                .font(DS.Typo.subheadline)
                .foregroundStyle(DS.Colour.ink)
                .textFieldStyle(.plain)
                .focused($fieldFocused)
                // iPhone: the arrow sends; Return adds a line, so the key keeps its "return" label (no
                // `.submitLabel(.send)`: a "send" key that adds a line misleads; final review).
                #if os(macOS)
                // Return sends; ⇧Return adds a line. (`onSubmit` too, in case the field's editor takes Return first.)
                .onSubmit { send() }
                .onKeyPress(.return, phases: .down) { press in
                    if press.modifiers.contains(.shift) {
                        insertNewLine()
                        return .handled
                    }
                    send()
                    return .handled
                }
                #endif
                .padding(.horizontal, 14)
                .padding(.vertical, 9)
                .background {
                    RoundedRectangle(cornerRadius: 18, style: .continuous).fill(DS.Colour.fieldFill)
                        .overlay {
                            RoundedRectangle(cornerRadius: 18, style: .continuous)
                                .strokeBorder(DS.Colour.chipStroke, lineWidth: 1)
                        }
                }
                .accessibilityIdentifier(AX.Chat.field)
            if chat.isResponding {
                Button { chat.stop() } label: {
                    Label(SummaryCopy.stop, systemImage: "stop.circle.fill")
                        .labelStyle(.iconOnly)
                        .font(.system(size: 28))
                        .foregroundStyle(DS.Colour.ink)
                        .frame(minWidth: DS.Space.hit, minHeight: DS.Space.hit)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help(SummaryCopy.stop)
                .accessibilityLabel(SummaryCopy.stop)
                .accessibilityIdentifier(AX.Chat.stop)
            } else {
                Button { send() } label: {
                    Label(SummaryCopy.send, systemImage: "arrow.up.circle.fill")
                        .labelStyle(.iconOnly)
                        .font(.system(size: 28))
                        .foregroundStyle(canSend ? DS.Colour.ink : DS.Colour.tertiary)
                        .frame(minWidth: DS.Space.hit, minHeight: DS.Space.hit)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .disabled(!canSend)
                .help(SummaryCopy.send)
                .accessibilityLabel(SummaryCopy.send)
                .accessibilityIdentifier(AX.Chat.send)
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
    }

    private var canSend: Bool {
        !chat.isResponding && !draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    private func send() {
        guard canSend else { return }
        chat.send(draft)
        draft = ""
    }

    /// The Mac's ⇧Return: a new line at the caret, in place of any selection (as the field's own typing would put
    /// it), with the caret after it.
    private func insertNewLine() {
        var range: Range<String.Index>?
        if case .selection(let r)? = draftSelection?.indices {
            range = r
        } else if case .multiSelection(let set)? = draftSelection?.indices {
            range = set.ranges.first
        }
        let result = TextInsertion.insert("\n", into: draft, replacing: range)
        draft = result.text
        draftSelection = TextSelection(insertionPoint: result.caret)
    }

    /// D18: the pinned row was removed from the list after the chat began; its messages stay, nothing more is sent.
    private var rowRemovedLine: some View {
        Text(SummaryCopy.chatRowRemoved)
            .font(DS.Typo.subheadline)
            .foregroundStyle(DS.Colour.secondary)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 16)
            .padding(.vertical, 12)
            .accessibilityIdentifier(AX.Chat.rowRemoved)
    }

    // MARK: Unavailable

    private func unavailable(_ text: String, settings: (() -> Void)?) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(text)
                .font(DS.Typo.subheadline)
                .foregroundStyle(DS.Colour.secondary)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier(AX.Chat.unavailable)
            if let settings {
                Button(SummaryCopy.openSettings, action: settings)
                    .font(DS.Typo.subheadline.weight(.semibold))
                    .foregroundStyle(DS.Colour.ink)
                    .accessibilityIdentifier(AX.Chat.openSettings)
            }
            Spacer(minLength: 0)
        }
        .padding(16)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }
}

/// One message. Equatable, so while an answer streams only its row redraws. A question is a trailing bubble; an answer
/// is plain ink text, then its status line when it was stopped, cut short or failed. VoiceOver: the label is the text
/// (or, for an answer with none, its status line), the value the message's slug (`AX.Chat.message`), the status line a
/// hint.
private struct ChatMessageRow: View, Equatable {
    let index: Int
    let message: ChatMessage
    let content: AttributedString

    var body: some View {
        switch message.role {
        case .user:
            HStack {
                Spacer(minLength: 40)
                Text(content)
                    .font(DS.Typo.cardBody)
                    .foregroundStyle(DS.Colour.ink)
                    .fixedSize(horizontal: false, vertical: true)
                    .textSelection(.enabled)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 9)
                    .background(RoundedRectangle(cornerRadius: 18, style: .continuous).fill(DS.Colour.neutralFill))
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(message.text)
            .accessibilityValue(Self.slug(message))
            .staticTextOnMac()
            .accessibilityIdentifier(AX.Chat.message(index))
            .macStateProbe(AX.Chat.messageState(index), value: Self.slug(message))
        case .answer:
            answer
        }
    }

    @ViewBuilder private var answer: some View {
        let status = Self.statusLine(message)
        let row = VStack(alignment: .leading, spacing: 6) {
            if message.status == .streaming, message.text.isEmpty {
                HStack(spacing: 6) {
                    ProgressView().controlSize(.small)
                    Text(SummaryCopy.answering)
                        .font(DS.Typo.meta)
                        .foregroundStyle(DS.Colour.secondary)
                }
            } else if !message.text.isEmpty {
                Text(content)
                    .font(DS.Typo.cardBody)
                    .lineSpacing(3)
                    .foregroundStyle(DS.Colour.ink)
                    // Times that play (O2) are links, in the accent (links are one of its uses).
                    .tint(DS.Colour.accent)
                    .fixedSize(horizontal: false, vertical: true)
                    .textSelection(.enabled)
            }
            if let status {
                Text(status)
                    .font(DS.Typo.meta)
                    .foregroundStyle(DS.Colour.secondary)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        // An answer with times that play keeps its text as a child, so its links can be reached (VoiceOver's Links
        // rotor, tests' `app.links`); otherwise the row is one element.
        .accessibilityElement(children: hasLinks ? .contain : .ignore)
        .accessibilityLabel(message.text.isEmpty ? (status ?? SummaryCopy.answering) : message.text)
        .accessibilityValue(Self.slug(message))
        .accessibilityHint(message.text.isEmpty ? "" : (status ?? ""))
        .staticTextOnMac()
        .accessibilityIdentifier(AX.Chat.message(index))
        if message.status == .streaming {
            row.accessibilityAddTraits(.updatesFrequently)
                .macStateProbe(AX.Chat.messageState(index), value: Self.slug(message))
        } else {
            row
                .macStateProbe(AX.Chat.messageState(index), value: Self.slug(message))
        }
    }

    /// The answer shows at least one time that plays (O2).
    private var hasLinks: Bool { content.runs.contains { $0.link != nil } }

    /// The line under an answer that did not finish: "Stopped", "The answer was cut short.", "Couldn't answer that.".
    static func statusLine(_ m: ChatMessage) -> String? {
        switch m.status {
        case .streaming, .done: nil
        case .stopped: SummaryCopy.stopped
        case .failed(.cutShort): SummaryCopy.cutShort
        case .failed(.declined), .failed(.error): SummaryCopy.couldNotAnswer
        }
    }

    /// The accessibility value tests read.
    static func slug(_ m: ChatMessage) -> String {
        if m.role == .user { return "user" }
        switch m.status {
        case .streaming: return "answering"
        case .done: return "answer"
        case .stopped: return "stopped"
        case .failed(.declined): return "declined"
        case .failed(.cutShort): return "cutShort"
        case .failed(.error): return "failed"
        }
    }
}

/// iPhone (O2): play/pause in the chat header while the transcript's recording plays or was paused part-way, since the
/// player bar is under the sheet. Hidden before playback starts, while a voice sample clip plays and while recording.
/// While playing it reads only `isPlaying`, so the playback clock never redraws it.
private struct ChatPlayPause: View {
    let url: URL
    @Environment(AppEnvironment.self) private var env

    var body: some View {
        let player = env.player
        let shown = ChatCitations.showsPlayPause(recorderActive: env.recorder.isActive, loadedURL: player.loadedURL,
                                                 url: url, playingClipID: player.playingClipID,
                                                 isPlaying: player.isPlaying, currentTime: player.currentTime)
        if shown {
            Button { player.toggle() } label: {
                Label(player.isPlaying ? SummaryCopy.pause : SummaryCopy.play,
                      systemImage: player.isPlaying ? "pause.fill" : "play.fill")
                    .labelStyle(.iconOnly)
                    .font(.system(size: 17, weight: .regular))
                    .foregroundStyle(DS.Colour.ink)
                    .contentTransition(.symbolEffect(.replace))
                    .frame(minWidth: DS.Space.hit, minHeight: DS.Space.hit)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help(player.isPlaying ? SummaryCopy.pause : SummaryCopy.play)
            .accessibilityLabel(player.isPlaying ? SummaryCopy.pause : SummaryCopy.play)
            .accessibilityIdentifier(AX.Chat.playPause)
        }
    }
}
