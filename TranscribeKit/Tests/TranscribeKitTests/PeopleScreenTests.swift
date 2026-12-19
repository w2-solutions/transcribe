import Foundation
import Testing
import TranscribeCore
@testable import TranscribeKit

/// People's wording (`people.md` "People", `PeopleScreen.swift`): the unnamed row's day and length, the discard toast
/// and hint, the empty text and a voice row's VoiceOver label.
@Suite("PeopleScreen")
struct PeopleScreenTests {
    typealias S = PeopleScreen
    let locale = Locale(identifier: "en_AU")
    var calendar: Calendar {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "Australia/Sydney")!
        c.locale = locale
        return c
    }

    /// 2026-12-16 15:30 in Sydney.
    var now: Date { ISO8601DateFormatter().date(from: "2026-12-16T15:30:00+11:00")! }

    private func date(_ iso: String) -> Date { ISO8601DateFormatter().date(from: iso)! }

    @Test func dayIsTodayYesterdayOrTheDate() {
        #expect(S.day(date("2026-12-16T14:24:00+11:00"), now: now, calendar: calendar, locale: locale) == "Today")
        #expect(S.day(date("2026-12-16T00:05:00+11:00"), now: now, calendar: calendar, locale: locale) == "Today")
        #expect(S.day(date("2026-12-15T23:55:00+11:00"), now: now, calendar: calendar, locale: locale) == "Yesterday")
        #expect(S.day(date("2026-12-10T19:30:00+11:00"), now: now, calendar: calendar, locale: locale) == "Thu 10 Dec")
        #expect(S.day(date("2025-12-04T10:00:00+11:00"), now: now, calendar: calendar, locale: locale) == "Thu 4 Dec 2025")
    }

    @Test func unnamedSubtitleNamesTheDayAndTheRecordingsLength() {
        let physio = date("2026-12-16T14:24:00+11:00")
        #expect(S.unnamedSubtitle(recordedAt: physio, duration: 27 * 60 + 40, now: now, calendar: calendar,
                                  locale: locale) == "Today · 27 min recording")
        let weekly = date("2026-12-15T11:30:00+11:00")
        #expect(S.unnamedSubtitle(recordedAt: weekly, duration: 64 * 60, now: now, calendar: calendar,
                                  locale: locale) == "Yesterday · 1 h 4 min recording")
        #expect(S.unnamedSpokenSubtitle(recordedAt: physio, duration: 27 * 60, now: now, calendar: calendar,
                                        locale: locale) == "Today, recording of 27 minutes")
    }

    @Test func discardWording() {
        #expect(S.discardToast(ordinal: 3) == "Discarded “Speaker 3”")
        #expect(S.undo == "Undo")
        #expect(S.discard == "Discard")
        #expect(S.discardLabel == "Discard this voice")
        #expect(S.undoSeconds == 5)
        #expect(S.discardHint(platform: .iPhone, ordinal: 3).hasPrefix("Swipe an unnamed voice left to discard it"))
        #expect(S.discardHint(platform: .iPhone, ordinal: 2).contains("The recording keeps “Speaker 2”."))
        #expect(S.discardHint(platform: .iPhone, ordinal: nil).contains("The recording keeps this voice."))
        #expect(!S.discardHint(platform: .mac, ordinal: 3).contains("Swipe"))
        #expect(S.discardHint(platform: .mac, ordinal: 4).contains("“Speaker 4”"))
    }

    @Test func emptyTextUnderAllAndUnderASpace() {
        #expect(S.emptyText(spaceName: nil).hasPrefix("No people yet."))
        #expect(S.emptyText(spaceName: "Work") == "Nobody in Work yet. Open a person to add them to it.")
    }

    @Test func voiceLabelSaysYouAndSharing() {
        #expect(S.voiceLabel(name: "Liam", isMe: true, sharesWith: false, subtitle: "In 61 recordings")
                == "Liam, you. In 61 recordings")
        #expect(S.voiceLabel(name: "Sam", isMe: false, sharesWith: true, subtitle: "In 9 recordings")
                == "Sam, you share with them. In 9 recordings")
        #expect(S.voiceLabel(name: "Mei", isMe: false, sharesWith: false, subtitle: "In 4 recordings")
                == "Mei. In 4 recordings")
    }
}
