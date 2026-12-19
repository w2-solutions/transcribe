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
///
/// Drawn to the redesign of 2026-12-16 (boards T-iPhone-Chat, T-iPhone-ChatStates, T-Mac-Transcript;
/// `transcript-redesign.md` "Chat"): a centred "Chat" with New chat at the left and Done at the right on the iPhone; the
/// empty chat as a white card (the first chat on a device adds the explainer, `ChatExplainerStore`) with the
/// suggestions as accent pills; "Copy" under each finished answer (`ChatCopyButton`); the field as a white capsule with
/// the send or stop disc inside it; a chat that can't run says why in ink, with a spinner while the model gets ready and
/// "Open Settings" where `ChatPanelRules.offersOpenSettings` says so. Every id, label, value and behaviour of before is
/// kept.
///
/// Glass build of 2026-12-19: `showsHeader: false` is the panel inside the transcript inspector's Chat tab (the tab is
/// the title; New Chat is a small trailing button in a row of its own), and `live` makes it the chat over a running
/// recording's live text (`MacRecordingPane`, `recording-in-place.md`; board M-Recording-Chat): its own title, the
/// "Live · up to 12:01" line, the live intro and suggestions, and a footnote under the field. In both it draws no
/// ground of its own, since it sits on the inspector's glass surface.
struct ChatPanel: View {
    let chat: TranscriptChat
    /// The iPhone's Done (closes the sheet; the chat is kept). Nil on the Mac.
    var onDone: (() -> Void)? = nil
    /// "Open Settings" when the chosen model is not set up or the list holds more than Apple's model
    /// (`ChatPanelRules.offersOpenSettings`). Nil: on the iPhone, inside a sheet (`onDone` set), the panel closes the
    /// sheet and pushes Settings itself; otherwise not offered.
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
    /// Mac: closes the side panel (the header's ×, and Esc while the field is empty and nothing is being answered; the
    /// chat is kept). Nil on the iPhone, whose sheet has Done.
    var onClose: (() -> Void)? = nil
    /// Mac: goes up each time the person opens the panel (the pane header's Chat, ⌘J, ⋯); the field then takes the
    /// focus. Arriving at another recording with the panel already open leaves the focus where it is (0).
    var focusRequest = 0
    /// False inside the inspector's Chat tab: no "Chat" title row; New Chat is a small trailing button.
    var showsHeader = true
    /// Set for the chat while recording: the live title, intro, suggestions and note, and `beforeSend` runs before
    /// every question (the chat then reads the live text as it is now).
    var live: LiveChatPanelInfo? = nil

    @Environment(AppEnvironment.self) private var env
    #if os(iOS)
    @Environment(Router.self) private var router
    #endif
    @State private var draft = ""
    /// Whether the empty chat shows the explainer: read once, when the panel first appears (`ChatExplainerStore`).
    @State private var showsExplainer: Bool?
    /// The field's caret or selection (the Mac's ⇧Return adds its line there).
    @State private var draftSelection: TextSelection?
    @FocusState private var fieldFocused: Bool

    private let copy = SummaryCopy()

    var body: some View {
        // One container, `chat.panel`, on both platforms. A `chat.sheet` container around it (tranche 2.7) hid the
        // panel's own id from XCUITest: SwiftUI folds a container whose only child is a container into one element,
        // which kept the outer id (G3, 2026-12-16).
        panel
    }

    private var panel: some View {
        VStack(spacing: 0) {
            if live != nil {
                liveHeader
            } else if showsHeader {
                header
            } else {
                tabRow
            }
            switch chat.availability {
            case .available:
                messages
                if chat.rowRemoved { rowRemovedLine } else { inputBar }
            case .unavailable where chat.rowRemoved:
                unavailable(SummaryCopy.chatRowRemoved, settings: nil)
            case .unavailable(let reason):
                // Apple Intelligence's own reasons while this device lists only Apple's model; otherwise the list is
                // where to look ("Chat needs a model that's ready on this Mac. Check Settings → Models.").
                let onlyApple = env.ranking?.ownRowsAreOnlyApple ?? true
                unavailable(copy.chatUnavailable(reason, onlyApple: onlyApple),
                            settings: ChatPanelRules.offersOpenSettings(reason, onlyApple: onlyApple)
                                ? openSettingsAction : nil,
                            progress: ChatPanelRules.showsProgress(reason))
            case .noText:
                unavailable(SummaryCopy.noText, settings: nil)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .modifier(ChatPanelGround(isPlain: showsHeader && live == nil))
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier(AX.Chat.panel)
        // A new chat (New Chat, or an empty chat picking its model again) prepares too.
        .task(id: ObjectIdentifier(chat)) { await chat.prepare() }
        // The explainer shows on the first chat this device ever opens, and stays for as long as this panel does.
        .onAppear {
            guard showsExplainer == nil else { return }
            // The live chat has its own intro and never counts as the device's first chat.
            guard live == nil else { showsExplainer = false; return }
            let store = ChatExplainerStore(settings: env.settings)
            showsExplainer = ChatExplainerStore.shows(seenBefore: store.seen)
            store.markSeen()
        }
        // Apple Intelligence turned on or off, or the model became ready, while the panel shows.
        .onChange(of: env.providers?.availabilityRevision) { chat.refreshAvailability() }
        // VoiceOver hears a finished answer once (the streaming text itself only updates frequently).
        .onChange(of: chat.messages.last?.status) { _, status in
            guard status == .done, let last = chat.messages.last, last.role == .answer else { return }
            AccessibilityNotification.Announcement(last.text).post()
        }
        #if os(macOS)
        .onKeyPress(.escape) {
            // Esc stops an answer; with nothing being answered and the field empty it closes the panel; otherwise it
            // is left to Find's close button and the window.
            if chat.isResponding {
                chat.stop()
                return .handled
            }
            guard let onClose, draft.isEmpty else { return .ignored }
            onClose()
            return .handled
        }
        // Opened by the person: the field takes the focus once the inspector has slid in, so they can type at once.
        .task(id: focusRequest) {
            guard focusRequest > 0 else { return }
            try? await Task.sleep(for: .milliseconds(150))
            guard !Task.isCancelled else { return }
            fieldFocused = true
        }
        #endif
    }

    // MARK: Header

    private var header: some View {
        #if os(iOS)
        // T-iPhone-Chat: "Chat" centred, New chat (and play/pause while this recording plays) at the left, Done at the
        // right in the accent's text shade.
        ZStack {
            Text(SummaryCopy.chatTitle)
                .font(.headline)
                .foregroundStyle(DS.Colour.ink)
                .accessibilityAddTraits(.isHeader)
            HStack(spacing: 0) {
                newChatButton
                if let playbackURL {
                    ChatPlayPause(url: playbackURL)
                }
                Spacer(minLength: 8)
                if let onDone {
                    Button(SummaryCopy.done, action: onDone)
                        .font(DS.Typo.headline)
                        .foregroundStyle(DS.Colour.accentText)
                        .padding(.horizontal, 8)
                        .frame(minHeight: DS.Space.hit)
                        .contentShape(Rectangle())
                        .buttonStyle(.plain)
                        .accessibilityIdentifier(AX.Chat.done)
                }
            }
        }
        .padding(.horizontal, 8)
        .padding(.top, 6)
        .padding(.bottom, 2)
        #else
        // "Chat" in 15 pt bold, centred, with New Chat at the left and Close (×) at the right: the iPhone's layout, so
        // the panel closes from itself as well as from the pane header's Chat (2026-12-18, Liam: opening and closing
        // the side chat should be more intuitive).
        ZStack {
            Text(SummaryCopy.chatTitle)
                .font(.system(size: 15, weight: .bold))
                .foregroundStyle(DS.Colour.ink)
                .accessibilityAddTraits(.isHeader)
            HStack(spacing: 4) {
                newChatButton
                if let playbackURL {
                    ChatPlayPause(url: playbackURL)
                }
                Spacer(minLength: 8)
                if let onClose {
                    closeButton(onClose)
                }
            }
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 6)
        #endif
    }

    /// The inspector's Chat tab (`showsHeader: false`): the tab names the panel, so only New Chat shows, small, at the
    /// trailing edge of a row of its own.
    private var tabRow: some View {
        HStack(spacing: 4) {
            Spacer(minLength: 0)
            #if os(iOS)
            if let playbackURL {
                ChatPlayPause(url: playbackURL)
            }
            #endif
            newChatButton
        }
        .padding(.horizontal, 8)
        .padding(.top, 2)
    }

    /// The chat while recording (board M-Recording-Chat): "Chat while recording" with New Chat and Close at the
    /// right, then "Live · up to 12:01" with a green dot.
    private var liveHeader: some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 4) {
                Text(LiveChatCopy.title)
                    .font(.system(size: 14, weight: .bold))
                    .foregroundStyle(DS.Colour.ink)
                    .lineLimit(1)
                    .minimumScaleFactor(0.85)
                    .accessibilityAddTraits(.isHeader)
                    .accessibilityIdentifier(AX.LiveChat.title)
                Spacer(minLength: 4)
                newChatButton
                #if os(macOS)
                if let onClose {
                    closeButton(onClose)
                }
                #endif
            }
            if let live {
                StatusDotLabel(LiveChatCopy.live(upTo: live.coveredUpTo), tone: .on)
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel(LiveChatCopy.live(upTo: live.coveredUpTo))
                    .accessibilityValue(LiveChatCopy.live(upTo: live.coveredUpTo))
                    .staticTextOnMac()
                    .accessibilityIdentifier(AX.LiveChat.live)
            }
        }
        .padding(.leading, 14)
        .padding(.trailing, 8)
        .padding(.top, 8)
        .padding(.bottom, 6)
    }

    #if os(macOS)
    /// The Mac panel's ×: closes the side panel, keeping the chat (⌘J or the pane header's Chat brings it back).
    private func closeButton(_ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Label(SummaryCopy.closeChat, systemImage: "xmark")
                .labelStyle(.iconOnly)
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(DS.Colour.secondary)
                .frame(minWidth: 30, minHeight: 30)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(SummaryCopy.closeChatHelp)
        .accessibilityLabel(SummaryCopy.closeChat)
        .accessibilityIdentifier(AX.Chat.close)
    }
    #endif

    /// New Chat (D18): a new chat with the model the list picks now; also while the chat can't run (its model
    /// unavailable or its row removed), to pick another model.
    private var newChatButton: some View {
        let disabled = onNewChat == nil ? chat.messages.isEmpty : !chat.offersNewChat
        #if os(iOS)
        let tint = disabled ? DS.Colour.tertiary : DS.Colour.accentText
        let glyph = Font.system(size: 17, weight: .regular)
        let box: CGFloat = DS.Space.hit
        #else
        let tint = disabled ? DS.Colour.tertiary : DS.Colour.secondary
        let glyph = Font.system(size: 14, weight: .regular)
        let box: CGFloat = 30
        #endif
        return Button {
            draft = ""
            if let onNewChat { onNewChat() } else { chat.reset() }
        } label: {
            Label(copy.newChat, systemImage: "square.and.pencil")
                .labelStyle(.iconOnly)
                .font(glyph)
                .foregroundStyle(tint)
                .frame(minWidth: box, minHeight: box)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(disabled)
        .help(copy.newChat)
        .accessibilityLabel(copy.newChat)
        .accessibilityIdentifier(AX.Chat.newChat)
    }

    // MARK: Messages

    private var messages: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 12) {
                if chat.messages.isEmpty {
                    if live != nil { liveEmptyState } else { emptyState }
                }
                ForEach(Array(chat.messages.enumerated()), id: \.element.id) { i, message in
                    if message.role == .answer {
                        // The answer, then "Copy" once it has stopped changing; one container (`chat.answer.<i>`)
                        // around both, the answer keeping its own `chat.message.<i>`.
                        VStack(alignment: .leading, spacing: 4) {
                            ChatMessageRow(index: i, message: message, content: answerText(message.text))
                                .equatable()
                            if ChatPanelRules.offersCopy(message) {
                                ChatCopyButton(index: i, answer: message.text)
                            }
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .accessibilityElement(children: .contain)
                        .accessibilityIdentifier(AX.Chat.answer(i))
                    } else {
                        ChatMessageRow(index: i, message: message, content: AttributedString(message.text))
                            .equatable()
                    }
                }
                if live != nil, !chat.messages.isEmpty {
                    // Under the answers: why no answer names a person yet.
                    Text(LiveChatCopy.namesLater)
                        .font(ChatStyle.note)
                        .foregroundStyle(DS.Colour.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityIdentifier(AX.LiveChat.namesLater)
                }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 8)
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

    /// A new chat (ChatStates board): a white card with the explainer on this device's first chat, the note, and the
    /// two suggestions as accent pills; a suggestion asks itself.
    private var emptyState: some View {
        VStack(alignment: .leading, spacing: 12) {
            if showsExplainer == true {
                Text(ChatRedesignCopy.explainer)
                    .font(ChatStyle.status)
                    .foregroundStyle(DS.Colour.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier(AX.Chat.explainer)
            }
            Text(copy.chatNote)
                .font(ChatStyle.note)
                .foregroundStyle(DS.Colour.secondary)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier(AX.Chat.note)
            ForEach(Array(SummaryCopy.suggestions.enumerated()), id: \.offset) { i, suggestion in
                Button {
                    chat.send(suggestion)
                } label: {
                    ChatPillLabel(title: suggestion)
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier(AX.Chat.suggestion(i))
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .surfaceCard()
    }

    /// A new chat over the live text (board M-Recording-Chat): the intro, that names come after Stop, and the three
    /// live suggestions as pills; a suggestion asks itself, after the chat took the live text as it is now.
    private var liveEmptyState: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(LiveChatCopy.intro)
                .font(ChatStyle.status)
                .foregroundStyle(DS.Colour.secondary)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier(AX.LiveChat.intro)
            Text(LiveChatCopy.namesLater)
                .font(ChatStyle.note)
                .foregroundStyle(DS.Colour.secondary)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier(AX.LiveChat.namesLater)
            ForEach(Array(LiveChatCopy.suggestions.enumerated()), id: \.offset) { i, suggestion in
                Button {
                    live?.beforeSend()
                    chat.send(suggestion)
                } label: {
                    ChatPillLabel(title: suggestion)
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier(AX.Chat.suggestion(i))
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .surfaceCard()
    }

    // MARK: Input

    /// The field as a white capsule with a hairline, the send disc (accent, white arrow) or the stop disc (ink, white
    /// square) inside it at the trailing end.
    private var inputBar: some View {
        VStack(alignment: .leading, spacing: 0) {
            inputField
            if live != nil {
                Text(LiveChatCopy.footnote)
                    .font(.system(size: 11))
                    .foregroundStyle(DS.Colour.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, 16)
                    .padding(.bottom, 10)
                    .accessibilityIdentifier(AX.LiveChat.footnote)
            }
        }
    }

    private var inputField: some View {
        HStack(alignment: .bottom, spacing: 6) {
            TextField(SummaryCopy.chatPrompt, text: $draft, selection: $draftSelection, axis: .vertical)
                .lineLimit(1...5)
                .font(ChatStyle.body)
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
                .padding(.vertical, ChatStyle.fieldTextInset)
                .frame(minHeight: ChatStyle.fieldHeight)
                .accessibilityIdentifier(AX.Chat.field)
            if chat.isResponding {
                Button { chat.stop() } label: {
                    ChatDisc(systemImage: "stop.fill", fill: DS.Colour.ink, glyph: DS.Colour.onInk)
                }
                .buttonStyle(.plain)
                .help(SummaryCopy.stop)
                .accessibilityLabel(SummaryCopy.stop)
                .accessibilityIdentifier(AX.Chat.stop)
            } else {
                Button { send() } label: {
                    ChatDisc(systemImage: "arrow.up",
                             fill: canSend ? DS.Colour.accent : DS.Colour.neutralFill,
                             glyph: canSend ? DS.Colour.onAccent : DS.Colour.tertiary)
                }
                .buttonStyle(.plain)
                .disabled(!canSend)
                .help(SummaryCopy.send)
                .accessibilityLabel(SummaryCopy.send)
                .accessibilityIdentifier(AX.Chat.send)
            }
        }
        .padding(.leading, 14)
        .padding(.trailing, ChatStyle.discInset)
        .background {
            let shape = RoundedRectangle(cornerRadius: ChatStyle.fieldHeight / 2, style: .continuous)
            shape.fill(DS.Colour.surface)
                .overlay { shape.strokeBorder(DS.Colour.ink.opacity(0.14), lineWidth: 1) }
        }
        .padding(.horizontal, 12)
        .padding(.top, 6)
        .padding(.bottom, live != nil ? 6 : 10)
    }

    private var canSend: Bool {
        !chat.isResponding && !draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    private func send() {
        guard canSend else { return }
        // The chat while recording first takes the live text as it is now.
        live?.beforeSend()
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
            .font(ChatStyle.status)
            .foregroundStyle(DS.Colour.secondary)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 16)
            .padding(.vertical, 12)
            .accessibilityIdentifier(AX.Chat.rowRemoved)
    }

    // MARK: Unavailable

    /// "Open Settings": the caller's, else on the iPhone inside the sheet, close it and push Settings (Summaries is a
    /// section of its root).
    private var openSettingsAction: (() -> Void)? {
        if let onOpenSettings { return onOpenSettings }
        #if os(iOS)
        if let onDone {
            return {
                onDone()
                router.path.append(.settings)
            }
        }
        #endif
        return nil
    }

    /// Can't run here (ChatStates board): why, in ink, with a small spinner while the model is still getting ready by
    /// itself, and "Open Settings" as a pill when there is something to set.
    private func unavailable(_ text: String, settings: (() -> Void)?, progress: Bool = false) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                if progress {
                    ProgressView()
                        .controlSize(.small)
                        .accessibilityHidden(true)
                }
                Text(text)
                    .font(ChatStyle.status)
                    .foregroundStyle(DS.Colour.ink)
                    // No `fixedSize(vertical:)`: while the Mac inspector slides in its width starts near zero, and a
                    // text fixed to its ideal height then measured a word a line, about 1,200 pt, which pushed the
                    // window's header, toolbar and this panel out of view (2026-12-18,
                    // `MacChatTests.testNoReadyModelOpensTheSummariesSettings`). The panel's own height bounds it.
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .accessibilityIdentifier(AX.Chat.unavailable)
            }
            if let settings {
                Button(action: settings) {
                    ChatPillLabel(title: SummaryCopy.openSettings)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(SummaryCopy.openSettings)
                .accessibilityIdentifier(AX.Chat.openSettings)
            }
            Spacer(minLength: 0)
        }
        .padding(16)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }
}

/// What makes a `ChatPanel` the chat while recording (`LiveChatSession`, `recording-in-place.md`).
struct LiveChatPanelInfo {
    /// How far the live text the chat reads goes, as the recording's clock writes it ("12:01").
    var coveredUpTo: String
    /// Runs before every question (`LiveChatSession.refreshBeforeSend`).
    var beforeSend: () -> Void
}

/// The panel's ground: the app's plain ground as a sheet or a column of its own; none inside a glass inspector (the
/// inspector's Chat tab, the chat while recording), whose surface it sits on.
private struct ChatPanelGround: ViewModifier {
    let isPlain: Bool
    func body(content: Content) -> some View {
        if isPlain { content.screenBackground() } else { content }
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
            // The question: a trailing bubble, ink on 7 % ink, at most about four fifths of the width.
            HStack {
                Spacer(minLength: 48)
                Text(content)
                    .font(ChatStyle.body)
                    .lineSpacing(ChatStyle.bubbleLineSpacing)
                    .foregroundStyle(DS.Colour.ink)
                    .fixedSize(horizontal: false, vertical: true)
                    .textSelection(.enabled)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 9)
                    .background(RoundedRectangle(cornerRadius: 18, style: .continuous).fill(ChatStyle.bubbleFill))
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
                HStack(spacing: 8) {
                    ProgressView().controlSize(.small)
                    Text(SummaryCopy.answering)
                        .font(ChatStyle.status)
                        .foregroundStyle(DS.Colour.secondary)
                }
            } else if !message.text.isEmpty {
                Text(content)
                    .font(ChatStyle.body)
                    .lineSpacing(ChatStyle.answerLineSpacing)
                    .foregroundStyle(DS.Colour.ink)
                    // Times that play (O2) are links, in the accent (links are one of its uses).
                    .tint(DS.Colour.accent)
                    .fixedSize(horizontal: false, vertical: true)
                    .textSelection(.enabled)
            }
            if let status {
                Text(status)
                    .font(ChatStyle.status)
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
