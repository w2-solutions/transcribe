import Foundation
import Testing
import TranscribeCore
@testable import TranscribeKit

/// Every always-on string (design §11, with the owner's answers of 2026-11-28) on the iPhone, the iPad and the Mac.
@Suite struct AlwaysOnCopyTests {
    static let platforms: [(DevicePlatform, String)] = [(.iPhone, "iPhone"), (.iPad, "iPad"), (.mac, "Mac")]
    static let utc = TimeZone(identifier: "UTC")!
    static let enAU = Locale(identifier: "en_AU")

    static func status(_ s: AlwaysOnStatus, keepGoing: Bool = false, kept: TimeInterval = 0, buffered: TimeInterval = 0,
                       _ platform: DevicePlatform = .iPhone) -> String {
        AlwaysOnCopy.status(s, keepGoing: keepGoing, keptSeconds: kept, bufferedSeconds: buffered, platform: platform)
    }

    @Test func spans() {
        #expect(AlwaysOnCopy.span(0) == "under 1 min")
        #expect(AlwaysOnCopy.span(59) == "under 1 min")
        #expect(AlwaysOnCopy.span(60) == "1 min")
        #expect(AlwaysOnCopy.span(48 * 60 + 10) == "48 min")
        #expect(AlwaysOnCopy.span(15 * 60 + 0.5) == "15 min")
        #expect(AlwaysOnCopy.span(59 * 60 + 40) == "1 h")
        #expect(AlwaysOnCopy.span(74 * 60) == "1 h 14 min")
        #expect(AlwaysOnCopy.span(3 * 3600) == "3 h")
    }

    // MARK: Status

    @Test func listening() {
        for (platform, _) in Self.platforms {
            #expect(Self.status(.listening, buffered: 48 * 60, platform) == "Listening · last 48 min")
            #expect(Self.status(.listening, buffered: 3600, platform) == "Listening · last hour")
            #expect(Self.status(.listening, buffered: 59 * 60 + 45, platform) == "Listening · last hour")
            #expect(Self.status(.listening, buffered: 20, platform) == "Listening · under 1 min")
            #expect(Self.status(.listening, keepGoing: true, kept: 72 * 60, buffered: 3600, platform)
                    == "Keep going · 1 h 12 min kept")
        }
    }

    @Test func everyStatusOnEveryPlatform() {
        for (platform, noun) in Self.platforms {
            let expected: [(AlwaysOnStatus, String)] = [
                (.off, "Off"),
                (.starting, "Starting…"),
                (.paused(.recording), "Paused while recording"),
                (.paused(.dictating), "Paused while dictating"),
                (.paused(.call), "Paused · a call or another app has the microphone"),
                (.paused(.lowPower), "Paused · Low Power Mode"),
                (.paused(.hot), "Paused · \(noun) is hot"),
                (.paused(.storage), "Paused · storage almost full"),
                (.paused(.asleep), "Paused while the \(noun) sleeps"),
                (.paused(.userSwitched), "Paused · another user is using this \(noun)"),
                (.paused(.micSilent), "Paused · built-in microphone is off"),
                (.paused(.retrying), "Paused · trying again"),
            ]
            for (s, text) in expected {
                #expect(Self.status(s, platform) == text, "\(platform) \(s)")
                // Keep going changes only the listening line.
                #expect(Self.status(s, keepGoing: true, kept: 600, platform) == text, "\(platform) \(s)")
            }
            for reason in AlwaysOnStatus.NeedsReason.allCases {
                #expect(Self.status(.needsYou(reason), platform) == "Paused · open Transcribe to listen")
            }
            for u in AlwaysOnStatus.Unavailable.allCases {
                #expect(Self.status(.unavailable(u), platform) == "Not available")
            }
        }
        #expect(Self.status(.paused(.hot), .mac) == "Paused · Mac is hot")
        #expect(Self.status(.paused(.asleep), .mac) == "Paused while the Mac sleeps")
        #expect(Self.status(.paused(.userSwitched), .mac) == "Paused · another user is using this Mac")
    }

    @Test func theLidNoteIsTheMacsOnly() {
        #expect(AlwaysOnCopy.statusNote(.paused(.micSilent), platform: .mac) == "The Mac's lid may be closed.")
        #expect(AlwaysOnCopy.statusNote(.paused(.micSilent), platform: .iPhone) == nil)
        #expect(AlwaysOnCopy.statusNote(.listening, platform: .mac) == nil)
        #expect(AlwaysOnCopy.statusNote(.paused(.retrying), platform: .mac) == nil)
    }

    /// While a save is written the second line says so, on every platform and over any other note.
    @Test func savingShowsUnderTheStatus() {
        #expect(AlwaysOnCopy.saving == "Saving…")
        for platform in [DevicePlatform.iPhone, .mac] {
            #expect(AlwaysOnCopy.statusNote(.listening, platform: platform, saving: true) == "Saving…")
            #expect(AlwaysOnCopy.statusNote(.paused(.micSilent), platform: platform, saving: true) == "Saving…")
            #expect(AlwaysOnCopy.statusNote(.listening, platform: platform, saving: false) == nil)
        }
    }

    /// A toast with a button stays long enough to reach it; with VoiceOver every toast stays 20 s.
    @Test func toastDisplayTimes() {
        let open = AlwaysOnToast(kind: .saved(.last(5)), recordingID: UUID(), audioSeconds: 300).copy(platform: .iPhone)
        let plain = AlwaysOnToast(kind: .nothingToSave).copy(platform: .iPhone)
        #expect(AlwaysOnToast.displaySeconds(open, voiceOver: false) == 8)
        #expect(AlwaysOnToast.displaySeconds(plain, voiceOver: false) == 4)
        #expect(AlwaysOnToast.displaySeconds(open, voiceOver: true) == 20)
        #expect(AlwaysOnToast.displaySeconds(plain, voiceOver: true) == 20)
    }

    // MARK: Footnotes

    @Test func unavailableFootnotes() {
        for (platform, noun) in Self.platforms {
            let f = { AlwaysOnCopy.unavailableFootnote($0, platform: platform) }
            #expect(f(.noBuiltInMic) == "This \(noun) has no built-in microphone, so always-on can't run here.")
            #expect(f(.otherCopy) == "Always-on runs in the other copy of Transcribe that's open.")
            #expect(f(.cannotMix) == "Always-on can't run beside other audio on this \(noun), so it's off.")
            #expect(f(.debugBuild) == "Always-on is off in Debug builds. Launch with -alwaysOnDebug to try it.")
        }
        #expect(AlwaysOnCopy.unavailableFootnote(.micDenied, platform: .iPhone)
                == "Transcribe can't use the microphone. Allow it in Settings.")
        #expect(AlwaysOnCopy.unavailableFootnote(.micDenied, platform: .mac)
                == "Transcribe can't use the microphone. Allow it in System Settings.")
    }

    @Test func settingsFootnotes() {
        for (platform, noun) in Self.platforms {
            #expect(AlwaysOnCopy.settingsFootnote(on: false, platform: platform)
                    == "Keeps the last hour of sound from this \(noun)'s built-in microphone, so you can save something after it's said. Nothing is turned into text or synced until you save it.")
            #expect(AlwaysOnCopy.settingsFootnote(on: true, platform: platform)
                    == "Listening with the built-in microphone, even with AirPods connected. Only the last hour is kept on this \(noun). Turning this off asks whether to delete what wasn’t saved or keep it until it expires.")
            // With Keep going on, nothing is deleted: the footnote never says only the last hour is kept.
            let keeping = AlwaysOnCopy.settingsFootnote(on: true, keepGoing: true, platform: platform)
            #expect(keeping
                    == "Listening with the built-in microphone, even with AirPods connected. Keep going is on, so nothing is deleted until you turn it off. Turning this off saves what Keep going kept.")
            #expect(!keeping.contains("Only the last hour"))
            #expect(AlwaysOnCopy.settingsFootnote(on: false, keepGoing: true, platform: platform)
                    == AlwaysOnCopy.settingsFootnote(on: false, platform: platform))
        }
        // The Mac pauses only while another user's session is in front, not for every user logged in.
        let mac = AlwaysOnCopy.consentParagraphs(platform: .mac, musicVerified: true).joined(separator: " ")
        #expect(!mac.contains("logged in"))
        #expect(AlwaysOnCopy.notificationsDenied
                == "Notifications are off, so Transcribe can't tell you when always-on is paused.")
        #expect(AlwaysOnCopy.settingsHeader == "Always-on")
        #expect(AlwaysOnCopy.settingsToggle == "Always-on listening")
    }

    @Test func panel() {
        #expect(AlwaysOnCopy.saveButton(.last(5)) == "Last 5 min")
        #expect(AlwaysOnCopy.saveButton(.last(15)) == "Last 15 min")
        #expect(AlwaysOnCopy.saveButton(.last(60)) == "Last hour")
        #expect(AlwaysOnCopy.saveButton(.all(7)) == "All 7 min")
        #expect(AlwaysOnCopy.saveButton(.all(60)) == "All 60 min")
        #expect(AlwaysOnCopy.customSavePrefix == "Last" && AlwaysOnCopy.customSaveUnit == "min")
        #expect(AlwaysOnCopy.customSaveButton == "Save")
        #expect(AlwaysOnCopy.customSaveFieldLabel == "Minutes to save")
        #expect(AlwaysOnCopy.customSaveHint(.empty) == nil)
        #expect(AlwaysOnCopy.customSaveHint(.valid(.last(7))) == nil)
        #expect(AlwaysOnCopy.customSaveHint(.tooLong(max: 20)) == "Always-on has only the last 20 min. Enter 20 or less.")
        #expect(AlwaysOnCopy.customSaveHint(.notANumber(max: 20)) == "Enter a number of minutes, from 1 to 20.")
        #expect(AlwaysOnCopy.keepGoingTitle == "Keep going")
        #expect(AlwaysOnCopy.turnOff == "Turn Off Always-On")
        // Issue #108's rewrite (2026-12-19): a "break" is time Transcribe wasn't listening, and Keep going's own off
        // saves one recording.
        #expect(AlwaysOnCopy.keepGoingFootnote(platform: .iPhone)
                == "Keep going keeps everything instead of deleting sound after an hour. It saves a recording every 3 hours of audio, and whenever Transcribe stopped listening for an hour or more (for example Transcribe was closed), then carries on. Turning Keep going off saves what it has kept as one recording.")
        #expect(AlwaysOnCopy.keepGoingFootnote(window: .week, platform: .mac)
                == "Keep going keeps everything instead of deleting sound after 7 days. It saves a recording every 3 hours of audio, and whenever Transcribe stopped listening for an hour or more (for example the Mac was in sleep mode), then carries on. Turning Keep going off saves what it has kept as one recording.")
        #expect(AlwaysOnCopy.saveButtonsNote(window: .hour)
                == "Always-on holds the last hour. Saving keeps a copy of the last few minutes and leaves everything else as it is.")
        #expect(AlwaysOnCopy.saveButtonsNote(window: .day).hasPrefix("Always-on holds the last day."))
        #expect(AlwaysOnCopy.backgroundProcessingFootnote(platform: .iPhone)
                == "Recordings saved while Transcribe is in the background are transcribed when you open it.")
        #expect(AlwaysOnCopy.backgroundProcessingFootnote(platform: .iPad) != nil)
        #expect(AlwaysOnCopy.backgroundProcessingFootnote(platform: .mac) == nil)
    }

    // MARK: Toasts

    @Test func toasts() {
        #expect(AlwaysOnCopy.toastSaved(.last(15), audioSeconds: 900.5, missedSeconds: 0)
                == AlwaysOnToastCopy(text: "Saved the last 15 min", offersOpen: true))
        #expect(AlwaysOnCopy.toastSaved(.last(60), audioSeconds: 3600, missedSeconds: 10).text == "Saved the last hour")
        #expect(AlwaysOnCopy.toastSaved(.all(7), audioSeconds: 420, missedSeconds: 0).text == "Saved the last 7 min")
        #expect(AlwaysOnCopy.toastSaved(.last(15), audioSeconds: 11 * 60, missedSeconds: 4 * 60)
                == AlwaysOnToastCopy(text: "Saved 11 min. Always-on wasn't listening for 4 min of it.", offersOpen: true))
        #expect(AlwaysOnCopy.toastSaved(.last(5), audioSeconds: 260, missedSeconds: 40).text
                == "Saved 4 min. Always-on wasn't listening for 1 min of it.")
        #expect(AlwaysOnCopy.toastKeepGoingPart(audioSeconds: 3 * 3600)
                == AlwaysOnToastCopy(text: "Keep going saved 3 h. Still keeping.", offersOpen: true))
        #expect(AlwaysOnCopy.toastKeepGoingEnded(audioSeconds: 74 * 60)
                == AlwaysOnToastCopy(text: "Saved 1 h 14 min", offersOpen: true, offersDelete: true))
        #expect(AlwaysOnCopy.nothingToSave == AlwaysOnToastCopy(text: "Nothing to save yet"))
        for (platform, noun) in Self.platforms {
            #expect(AlwaysOnCopy.toastNotEnoughSpace(platform: platform)
                    == AlwaysOnToastCopy(text: "Not enough space to save. Free up space on this \(noun) and try again."))
        }
        #expect(AlwaysOnCopy.toastOpen == "Open" && AlwaysOnCopy.toastDelete == "Delete")
    }

    // MARK: Notifications

    @Test func notifications() {
        let expected: [(AlwaysOnNotice.Kind, String, String)] = [
            (.call, "Always-on paused", "A call or another app needed the microphone. Tap to listen again."),
            (.lowPower, "Always-on paused for Low Power Mode", "Open Transcribe with Low Power Mode off to listen again."),
            (.hot, "Always-on paused: iPhone is hot", "Open Transcribe once it has cooled down to listen again."),
            (.storage, "Always-on paused: iPhone storage is almost full", "Free up space, then open Transcribe to listen again."),
            (.stopped, "Always-on stopped", "Tap to listen again."),
            (.relaunched, "Always-on is off", "Open Transcribe to listen again."),
        ]
        #expect(expected.count == AlwaysOnNotice.Kind.allCases.count)
        for (kind, title, body) in expected {
            let n = AlwaysOnCopy.notification(kind)
            #expect(n.title == title, "\(kind)")
            #expect(n.body == body, "\(kind)")
        }
        #expect(AlwaysOnCopy.notification(.hot, platform: .iPad).title == "Always-on paused: iPad is hot")
        #expect(AlwaysOnCopy.notification(.storage, platform: .iPad).title == "Always-on paused: iPad storage is almost full")
        // General wording: an interruption may come from any app.
        #expect(!AlwaysOnCopy.notification(.call).title.contains("by a call"))
    }

    // MARK: Consent

    static let law = "Recording people without their agreement is against the law in many places, including most of Australia. Tell people when Transcribe is listening."
    static let music = "Music and podcasts may pause when it starts."

    static func iPhoneConsent(_ noun: String) -> [String] {
        [
            "Your \(noun)'s built-in microphone stays on while Transcribe is open or in the background, even with AirPods connected. The orange dot shows the whole time.",
            "Only the last hour of sound is kept, on this \(noun). Older sound is deleted while Transcribe runs, or the next time it opens, unless you save it or Keep going keeps it.",
            "Nothing is turned into text, synced or used to learn voices until you save it. Saving, and Keep going, make a normal recording.",
            "It pauses for calls, Low Power Mode, a hot \(noun), low storage and while you record. If a call or another app pauses it, Transcribe sends a notification so you can turn it back on. After a restart or an update, open Transcribe to listen again.",
        ]
    }

    @Test func iPhoneConsent() {
        for (platform, noun) in [(DevicePlatform.iPhone, "iPhone"), (.iPad, "iPad")] {
            #expect(AlwaysOnCopy.consentParagraphs(platform: platform, musicVerified: false)
                    == Self.iPhoneConsent(noun) + [Self.music, Self.law])
            #expect(AlwaysOnCopy.consentParagraphs(platform: platform, musicVerified: true)
                    == Self.iPhoneConsent(noun) + [Self.law])
        }
    }

    @Test func macConsent() {
        for verified in [false, true] {
            let paragraphs = AlwaysOnCopy.consentParagraphs(platform: .mac, musicVerified: verified)
            #expect(paragraphs == [
                "This Mac's built-in microphone stays on while Transcribe is open, even with AirPods or a headset connected. The orange dot in the menu bar shows the whole time.",
                "Only the last hour of sound is kept, on this Mac, unless you choose up to 7 days in Settings. Older sound is deleted while Transcribe runs, or the next time it opens, unless you save it or Keep going keeps it.",
                "Nothing is turned into text, synced, used to learn voices or shared with AI apps until you save it. Saving, and Keep going, make a normal recording.",
                "It pauses while the Mac sleeps or another user is using it, and while you record or dictate. It starts again when Transcribe opens. Mac audio is never recorded by always-on.",
                Self.law,
            ])
            let text = paragraphs.joined(separator: " ")
            #expect(text.contains("AI apps"))
            #expect(text.contains("Mac audio"))
            #expect(!text.contains("notification"))
            #expect(!text.contains("Music"))
            #expect(!text.contains("iPhone"))
        }
        #expect(AlwaysOnCopy.consentTitle == "Always-on listening")
        #expect(AlwaysOnCopy.consentTurnOn == "Turn On" && AlwaysOnCopy.consentNotNow == "Not Now")
    }

    /// No always-on string makes a promise the design rules out (§14), except the Mac's silent-microphone status.
    @Test func noStringOverpromises() {
        let forbidden = ["only when you record", "only while recording", "Nothing is recorded", "never listens",
                         "deleted for good", "deleted after an hour", "end-to-end"]
        var texts: [String] = []
        for (platform, _) in Self.platforms {
            texts += AlwaysOnCopy.consentParagraphs(platform: platform, musicVerified: false)
            texts += AlwaysOnStatus.Unavailable.allCases.map { AlwaysOnCopy.unavailableFootnote($0, platform: platform) }
            texts += [AlwaysOnCopy.settingsFootnote(on: true, platform: platform),
                      AlwaysOnCopy.settingsFootnote(on: true, keepGoing: true, platform: platform),
                      AlwaysOnCopy.settingsFootnote(on: false, platform: platform),
                      AlwaysOnCopy.toastNotEnoughSpace(platform: platform).text,
                      AlwaysOnCopy.toastKeepGoingNotSaved(notEnoughSpace: true, platform: platform).text,
                      AlwaysOnCopy.toastKeepGoingNotSaved(notEnoughSpace: false, platform: platform).text]
            texts += AlwaysOnNotice.Kind.allCases.map { AlwaysOnCopy.notification($0, platform: platform).body }
            texts += AlwaysOnStatus.PauseKind.allCases.filter { $0 != .micSilent }
                .map { AlwaysOnCopy.status(.paused($0), keepGoing: false, keptSeconds: 0, bufferedSeconds: 0, platform: platform) }
        }
        texts += [AlwaysOnCopy.keepGoingFootnote(platform: .iPhone), AlwaysOnCopy.keepGoingFootnote(platform: .mac),
                  AlwaysOnCopy.notificationsDenied]
        for text in texts {
            for phrase in forbidden + ["microphone is off"] {
                #expect(!text.contains(phrase), "“\(text)” says “\(phrase)”")
            }
        }
    }
}
