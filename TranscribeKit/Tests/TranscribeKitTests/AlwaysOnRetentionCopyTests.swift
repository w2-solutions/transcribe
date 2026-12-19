import Foundation
import Testing
import TranscribeCore
@testable import TranscribeKit

/// The strings of issue #109 (approved by Liam 2026-12-19): the Mac's "Keep sound for" and its consent sheet, the
/// question when always-on is turned off, sound kept while off, Settings' "Holding …" line, Delete All, long spans and
/// Choose Span….
@Suite struct AlwaysOnRetentionCopyTests {
    static let utc = TimeZone(identifier: "UTC")!
    static let enAU = Locale(identifier: "en_AU")

    @Test func longSpans() {
        #expect(AlwaysOnCopy.longSpan(48 * 60) == "48 min")
        #expect(AlwaysOnCopy.longSpan(74 * 60) == "1 h 14 min")
        #expect(AlwaysOnCopy.longSpan(200 * 60) == "3 h 20 min")
        #expect(AlwaysOnCopy.longSpan(14 * 3600 + 20 * 60) == "14 h")
        #expect(AlwaysOnCopy.longSpan(167.6 * 3600) == "168 h")
    }

    @Test func theWindowsWords() {
        #expect(AlwaysOnWindow.allCases.map(AlwaysOnCopy.windowOption) == ["1 hour", "1 day", "7 days"])
        #expect(AlwaysOnWindow.allCases.map(AlwaysOnCopy.windowNoun) == ["hour", "day", "7 days"])
        #expect(AlwaysOnWindow.allCases.map(AlwaysOnCopy.windowAge) == ["an hour", "a day", "7 days"])
        #expect(AlwaysOnCopy.onlyTheLast(.hour) == "Only the last hour is kept")
        #expect(AlwaysOnCopy.onlyTheLast(.week) == "Only the last 7 days are kept")
        #expect(AlwaysOnCopy.windowTitle == "Keep sound for")
        #expect(AlwaysOnCopy.windowFootnote.contains("10 GB"))
        #expect(AlwaysOnCopy.windowFootnote.contains("5 GB free"))
    }

    @Test func theWindowConsentSheet() {
        #expect(AlwaysOnCopy.windowConsentTitle(.day) == "Keep sound for 1 day?")
        #expect(AlwaysOnCopy.windowConsentConfirm(.day) == "Keep for 1 Day")
        #expect(AlwaysOnCopy.windowConsentConfirm(.week) == "Keep for 7 Days")
        let paragraphs = AlwaysOnCopy.windowConsentParagraphs(.week)
        #expect(paragraphs.first?.contains("up to 7 days") == true)
        #expect(paragraphs.joined().contains("other people's speech"))
        #expect(paragraphs.last == AlwaysOnCopy.law)
    }

    @Test func theMacConsentNamesItsWindow() {
        let hour = AlwaysOnCopy.consentParagraphs(platform: .mac, musicVerified: true)
        #expect(hour[1].hasPrefix("Only the last hour of sound is kept, on this Mac, unless you choose up to 7 days in Settings."))
        let day = AlwaysOnCopy.consentParagraphs(platform: .mac, musicVerified: true, window: .day)
        #expect(day[1].hasPrefix("The last day of sound is kept, on this Mac (Keep sound for, in Settings)."))
        let week = AlwaysOnCopy.consentParagraphs(platform: .mac, musicVerified: true, window: .week)
        #expect(week[1].hasPrefix("The last 7 days of sound are kept, on this Mac"))
        // The iPhone has no window: its paragraphs ignore it.
        #expect(AlwaysOnCopy.consentParagraphs(platform: .iPhone, musicVerified: true, window: .week)
                == AlwaysOnCopy.consentParagraphs(platform: .iPhone, musicVerified: true))
    }

    @Test func settingsFootnotesNameTheWindow() {
        #expect(AlwaysOnCopy.settingsFootnote(on: true, platform: .mac, window: .day)
                == "Listening with the built-in microphone, even with AirPods connected. Only the last day is kept on this Mac. Turning this off asks whether to delete what wasn’t saved or keep it until it expires.")
        #expect(AlwaysOnCopy.settingsFootnote(on: false, platform: .mac, window: .week)
                .hasPrefix("Keeps the last 7 days of sound from this Mac's built-in microphone"))
        #expect(AlwaysOnCopy.keptWhileOffFootnote(window: .hour)
                == "Always-on is off. The sound it kept is deleted once it's older than an hour. Until then you can save it, or delete it now.")
    }

    @Test func theTurnOffQuestion() {
        #expect(AlwaysOnCopy.offQuestionTitle(heldSeconds: 200 * 60)
                == "Always-on holds 3 h 20 min of sound that isn't saved.")
        #expect(AlwaysOnCopy.offQuestionMessage(window: .day)
                == "Keep it, and it's deleted once it's older than a day. Until then you can save it, or delete it, in Settings → Always-on.")
        #expect([AlwaysOnCopy.offKeep, AlwaysOnCopy.offDelete, AlwaysOnCopy.offCancel]
                == ["Keep Until It Expires", "Delete Now", "Cancel"])
        #expect(AlwaysOnOffChoice.keep.keepsBuffer)
        #expect(!AlwaysOnOffChoice.delete.keepsBuffer)
    }

    @Test func theHeldLine() {
        let now = Date(timeIntervalSince1970: 2 * 86_400 + 15 * 3600)          // day 2, 3:00 pm UTC
        let yesterday = Date(timeIntervalSince1970: 86_400 + 9 * 3600 + 5 * 60)  // day 1, 9:05 am
        let summary = BufferSummary(audioSeconds: 14 * 3600, bytes: 520_000_000, oldest: yesterday)
        #expect(AlwaysOnCopy.held(summary, now: now, locale: Self.enAU, timeZone: Self.utc)
                == "Holding 14 h · 520 MB · oldest yesterday 9:05 am")
        #expect(AlwaysOnCopy.held(BufferSummary(audioSeconds: 0, bytes: 0, oldest: nil), now: now) == nil)
        #expect(AlwaysOnCopy.size(400_000) == "under 1 MB")
        #expect(AlwaysOnCopy.size(36_000_000) == "36 MB")
        #expect(AlwaysOnCopy.size(1_234_000_000) == "1.2 GB")
        let earlier = Date(timeIntervalSince1970: 2 * 86_400 + 8 * 3600)
        #expect(AlwaysOnCopy.relativeTime(earlier, now: now, locale: Self.enAU, timeZone: Self.utc) == "today 8:00 am")
        let fourDays = Date(timeIntervalSince1970: 10 * 86_400 + 9 * 3600)
        let fourDaysLater = fourDays.addingTimeInterval(4 * 86_400)
        #expect(AlwaysOnCopy.relativeTime(fourDays, now: fourDaysLater, locale: Self.enAU, timeZone: Self.utc)
                .hasSuffix(" 9:00 am"))
        #expect(!AlwaysOnCopy.relativeTime(fourDays, now: fourDaysLater, locale: Self.enAU, timeZone: Self.utc)
                .hasPrefix("today"))
    }

    @Test func deleteAll() {
        #expect(AlwaysOnCopy.saveKept == "Save…")
        #expect(AlwaysOnCopy.deleteAll == "Delete All")
        #expect(AlwaysOnCopy.deleteAllTitle == "Delete all unsaved sound?")
        #expect(AlwaysOnCopy.deleteAllMessage(heldSeconds: 14 * 3600, platform: .mac)
                == "The 14 h of sound always-on kept on this Mac is deleted now. Recordings you saved stay.")
    }

    @Test func longSaves() {
        #expect(AlwaysOnCopy.saveButton(.all(840)) == "All 14 h")
        #expect(AlwaysOnCopy.saveButton(.all(60)) == "All 60 min")
        #expect(AlwaysOnCopy.toastSavedSpan(audioSeconds: 130 * 60, missedSeconds: 0, parts: 1).text == "Saved 2 h 10 min")
        #expect(AlwaysOnCopy.toastSavedSpan(audioSeconds: 432 * 60, missedSeconds: 0, parts: 3).text
                == "Saved 7 h 12 min as 3 recordings")
        #expect(AlwaysOnCopy.toastSavedSpan(audioSeconds: 130 * 60, missedSeconds: 240, parts: 1).text
                == "Saved 2 h 10 min. Always-on wasn't listening for 4 min of it.")
    }

    @Test func chooseSpan() {
        #expect(AlwaysOnCopy.chooseSpan == "Choose Span…")
        #expect(AlwaysOnCopy.spanNote(audioSeconds: 2) == "Choose a span with at least 3 seconds of sound.")
        #expect(AlwaysOnCopy.spanNote(audioSeconds: 30) == "Under 1 min of sound.")
        #expect(AlwaysOnCopy.spanNote(audioSeconds: 130 * 60) == "2 h 10 min of sound.")
        #expect(AlwaysOnCopy.spanNote(audioSeconds: 7 * 3600)
                == "7 h of sound. It's saved as recordings of up to 3 hours each.")
    }

    @Test func aLongWindowsStatus() {
        let status = AlwaysOnCopy.status(.listening, keepGoing: false, keptSeconds: 0, bufferedSeconds: 14 * 3600,
                                         platform: .mac)
        #expect(status == "Listening · last 14 h")
        #expect(AlwaysOnCopy.status(.listening, keepGoing: false, keptSeconds: 0, bufferedSeconds: 3600, platform: .mac)
                == "Listening · last hour")
    }
}

/// Where the window reaches other types' wording: the privacy sentence, the menu bar's items and HUD, the Now card's
/// pills (issue #109).
@Suite struct AlwaysOnWindowWordingTests {
    @Test func thePrivacySentenceNamesTheMacsWindow() {
        let hour = DeviceCopy(platform: .mac, alwaysOn: true).privacyDetail
        #expect(hour.contains("the last hour of sound is kept on this Mac only"))
        let day = DeviceCopy(platform: .mac, alwaysOn: true, alwaysOnWindow: .day).privacyDetail
        #expect(day.contains("the last day of sound is kept on this Mac only"))
        let week = DeviceCopy(platform: .mac, alwaysOn: true, alwaysOnWindow: .week).privacyDetail
        #expect(week.contains("the last 7 days of sound are kept on this Mac only"))
        // The iPhone keeps an hour whatever is passed.
        #expect(DeviceCopy(platform: .iPhone, alwaysOn: true, alwaysOnWindow: .week).privacyDetail
                == DeviceCopy(platform: .iPhone, alwaysOn: true).privacyDetail)
        #expect(DeviceCopy(platform: .iPhone, alwaysOnWindow: .week).alwaysOnWindow == .hour)
        // Off, the window says nothing.
        #expect(DeviceCopy(platform: .mac, alwaysOnWindow: .week).privacyDetail
                == DeviceCopy(platform: .mac).privacyDetail)
    }

    @Test func theMenuBarNamesLongSaves() {
        #expect(MenuBarCopy.saveTitle(.all(840)) == "Save All 14 h")
        #expect(MenuBarCopy.saveTitle(.all(7)) == "Save All 7 Minutes")
        #expect(MenuBarCopy.savedAll(minutes: 840).title == "Saved all 14 h")
    }

    @Test func theNowCardsAllPillNamesLongSaves() {
        #expect(NowCardSave(choice: .all(840), slot: .all).title == "All 14 h")
        #expect(NowCardSave(choice: .all(48), slot: .all).title == "All 48")
    }
}
