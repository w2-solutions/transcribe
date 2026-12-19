// The Mac transcript's inspector (glass build of 2026-12-19, `transcript-redesign.md` "Glass build"). The Chat tab
// keeps `AX.Transcript.chatToggle`, which the pane header's Chat toggle carried before.
extension AX {
    enum Inspector {
        /// The toolbar's inspector toggle (its own glass group, after Share, Copy and ⋯); selected while it shows.
        static let toggle = "inspector.toggle"
        /// The Summary / Info / Chat control; value the chosen tab's raw value.
        static let tabs = "inspector.tabs"
        /// A tab's segment: `summary` or `info` (Chat's is `AX.Transcript.chatToggle`).
        static func tab(_ raw: String) -> String { "inspector.tab.\(raw)" }
        /// Info: a person's talk time line ("18:20 · 44%"), by the chip's index.
        static func talkTime(_ i: Int) -> String { "inspector.info.talkTime.\(i)" }
        /// Info: the space control (opens the space popover).
        static let space = "inspector.info.space"
        /// Info: "Change…" beside "Shared with" (opens the share sheet).
        static let sharedChange = "inspector.info.sharedWith.change"
        /// Info: the source line and the line saying where the audio is.
        static let source = "inspector.info.source"
        static let audio = "inspector.info.audio"
    }
}
