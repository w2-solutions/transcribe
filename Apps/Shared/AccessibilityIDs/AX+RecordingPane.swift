// Record in place and chat while recording (glass build of 2026-12-19, `recording-in-place.md`; boards M-Recording,
// M-Recording-Chat, M-PopOut). The recording screen's own ids stay in `AX.Recording`, the chat panel's in `AX.Chat`.
extension AX {
    /// The running recording in the Mac main window's detail pane, and the window's way back.
    enum RecordingPane {
        /// "Pop Out": moves the recording to the small Recording window.
        static let popOut = "recordingPane.popOut"
        /// "Chat" (⌘J): value "open" or "closed".
        static let chat = "recordingPane.chat"
        /// The Recording window's "Show in Transcribe".
        static let showInApp = "recordingPane.showInApp"
    }

    /// The chat over the live text. The panel itself keeps `chat.panel`, its field `chat.field`, and so on.
    enum LiveChat {
        /// "Chat while recording".
        static let title = "liveChat.title"
        /// "Live · up to 12:01" (label = value = the line).
        static let live = "liveChat.live"
        /// "Ask about what has been said so far. …" over an empty chat.
        static let intro = "liveChat.intro"
        /// "Names come after you stop, when speakers are separated."
        static let namesLater = "liveChat.namesLater"
        /// The line under the field.
        static let footnote = "liveChat.footnote"
    }
}
