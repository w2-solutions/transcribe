// The glass build's Mac menus, call prompt and Last Dictation panel (2026-12-19, workstream W9; `mac-menus.md`).
// Items of the app menus and of the menu bar item's menu carry no ids (SwiftUI gives every one `menuAction:`); tests
// find them by title. These are the new controls outside those menus.
extension AX {
    enum MacMenus {
        /// The call prompt's ⋯ (a menu: "Don't Ask About Calls", "Call Settings…").
        static let callPromptMore = "callPrompt.more"
        static let callPromptDontAsk = "callPrompt.more.dontAsk"
        static let callPromptSettings = "callPrompt.more.settings"
        /// Last Dictation's "Word list…" (opens Settings → Dictation).
        static let lastDictationWordList = "dictationWords.panel.wordList"
        /// Last Dictation's "Learn from my fixes is on" / "…is off" (a text; tests read its string).
        static let lastDictationLearning = "dictationWords.panel.learning"
    }
}
