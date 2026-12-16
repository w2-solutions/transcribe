import Foundation
import Testing
import TranscribeCore
@testable import TranscribeKit

/// The chat panel's rules for the redesign of 2026-12-16 (`ChatPanelRules`, `transcript-redesign.md` "Chat").
@Suite struct ChatPanelRulesTests {
    private func answer(_ text: String, _ status: ChatMessage.Status) -> ChatMessage {
        ChatMessage(id: 1, role: .answer, text: text, status: status)
    }

    /// Copy shows under an answer that has stopped changing and has words; never under a question or a streaming answer.
    @Test func copyOffers() {
        #expect(ChatPanelRules.offersCopy(answer("Friday [0:04].", .done)))
        #expect(ChatPanelRules.offersCopy(answer("Friday", .stopped)))
        #expect(ChatPanelRules.offersCopy(answer("Friday, Friday", .failed(.cutShort))))
        #expect(!ChatPanelRules.offersCopy(answer("Fri", .streaming)))
        #expect(!ChatPanelRules.offersCopy(answer("", .failed(.declined))))
        #expect(!ChatPanelRules.offersCopy(answer("  \n", .failed(.error))))
        #expect(!ChatPanelRules.offersCopy(answer("", .stopped)))
        #expect(!ChatPanelRules.offersCopy(ChatMessage(id: 0, role: .user, text: "When?", status: .done)))
    }

    /// The copied text reads every time without its brackets, whatever the recording's length; anything else in
    /// brackets stays as written.
    @Test func copyText() {
        #expect(ChatPanelRules.copyText("Karan said Friday [0:04]. Liam agreed [0:12].")
                == "Karan said Friday 0:04. Liam agreed 0:12.")
        #expect(ChatPanelRules.copyText("Late on [1:02:03] and [125:00].") == "Late on 1:02:03 and 125:00.")
        #expect(ChatPanelRules.copyText("Lunch at [12:34pm], see [1:2] and [note].")
                == "Lunch at [12:34pm], see [1:2] and [note].")
        #expect(ChatPanelRules.copyText("  [[0:04] then.\n") == "[0:04 then.")
        #expect(ChatPanelRules.copyText("No times here.") == "No times here.")
        #expect(ChatPanelRules.copyText("") == "")
    }

    /// Open Settings: when the model needs setting up, or whenever the list holds more than Apple's model.
    @Test func openSettings() {
        for reason in LanguageUnavailableReason.allCases {
            #expect(ChatPanelRules.offersOpenSettings(reason, onlyApple: false), "\(reason)")
            #expect(ChatPanelRules.offersOpenSettings(reason, onlyApple: true) == (reason == .notSetUp), "\(reason)")
        }
    }

    /// Only a model that is getting ready by itself shows a spinner.
    @Test func progress() {
        for reason in LanguageUnavailableReason.allCases {
            #expect(ChatPanelRules.showsProgress(reason) == (reason == .modelNotReady), "\(reason)")
        }
    }

    /// The redesign's wording is plain and in sentence case.
    @Test func wording() {
        #expect(ChatRedesignCopy.copy == "Copy")
        #expect(ChatRedesignCopy.copied == "Copied")
        #expect(ChatRedesignCopy.explainer.hasPrefix("Ask about one recording."))
        #expect(ChatRedesignCopy.explainer.hasSuffix("plays that moment."))
    }
}

/// The chat explainer shows on the first chat a device opens, and never again (`ChatExplainerStore`).
@MainActor @Suite struct ChatExplainerStoreTests {
    private func settings(prefix: String = "") -> (AppSettings, UserDefaults) {
        let defaults = UserDefaults(suiteName: "chat-explainer-\(UUID().uuidString)")!
        return (AppSettings(defaults: defaults, fakeKeyPrefix: prefix), defaults)
    }

    @Test func unseenUntilMarked() {
        let (settings, _) = settings()
        let store = ChatExplainerStore(settings: settings)
        #expect(!store.seen)
        #expect(ChatExplainerStore.shows(seenBefore: store.seen))
        store.markSeen()
        #expect(store.seen)
        #expect(!ChatExplainerStore.shows(seenBefore: store.seen))
        // A new store over the same settings (the next panel) reads it too.
        #expect(ChatExplainerStore(settings: settings).seen)
    }

    /// Kept behind the settings' prefix, so a fake-engine run never hides it in the installed app.
    @Test func keptBehindThePrefix() {
        let (settings, defaults) = settings(prefix: AppSettings.fakeKeyPrefix)
        ChatExplainerStore(settings: settings).markSeen()
        #expect(defaults.bool(forKey: AppSettings.fakeKeyPrefix + ChatExplainerStore.key))
        #expect(!defaults.bool(forKey: ChatExplainerStore.key))
        #expect(ChatExplainerStore.key == "chat.explainerSeen")
    }
}
