import Foundation
import Testing
import TranscribeCore
@testable import TranscribeKit

/// The transcript header's subtitle and its space control (`transcript-redesign.md` "Header", `spaces.md` "Moving a
/// recording"): the boards' lines, the space pills, when a pick writes, and the reason line when the store cannot say.
@Suite("Transcript space control")
struct TranscriptSpaceControlTests {
    static let sydney = TimeZone(identifier: "Australia/Sydney")!
    static let locale = Locale(identifier: "en_AU")
    static var calendar: Calendar {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = sydney
        return c
    }

    static func date(_ iso: String) -> Date { ISO8601DateFormatter().date(from: iso)! }
    /// The boards' now: Wed 16 Dec 2026, 3:30 pm in Sydney (`TRANSCRIBE_NOW` of the canvas seed).
    static let now = date("2026-12-16T15:30:00+11:00")

    static let work = SpaceItem(id: UUID(), name: "Work", order: 0)
    static let personal = SpaceItem(id: UUID(), name: "Personal", order: 1)
    static let spaces = [work, personal]

    func subtitle(_ created: String, duration: TimeInterval = 2530, showsDate: Bool = true, source: String? = nil,
                  space: String? = "Work", form: TranscriptSubtitle.Form = .phone) -> TranscriptSubtitle {
        TranscriptSubtitle.make(createdAt: Self.date(created), duration: duration, showsDate: showsDate, source: source,
                                spaceName: space, form: form, now: Self.now, calendar: Self.calendar,
                                locale: Self.locale)
    }

    /// T-iPhone-Transcript: "Yesterday · 4:10 pm · 42 min · Work", the space name apart so it can be a control.
    @Test func thePhoneLineMatchesTheBoard() {
        let line = subtitle("2026-12-15T16:10:00+11:00")
        #expect(line.text == "Yesterday · 4:10 pm · 42 min · Work")
        #expect(line.lead == "Yesterday · 4:10 pm · 42 min · ")
        #expect(line.space == "Work")
        #expect(line.hasSpace)
    }

    /// T-Mac-Transcript: a comma after the day, and the source before the space.
    @Test func theMacLineAddsTheSource() {
        let line = subtitle("2026-12-15T16:10:00+11:00", source: "Microphone", form: .mac)
        #expect(line.text == "Yesterday, 4:10 pm · 42 min · Microphone · Work")
    }

    @Test func noSpaceReadsNoSpace() {
        let line = subtitle("2026-12-16T14:24:00+11:00", duration: 1620, space: nil)
        #expect(line.text == "Today · 2:24 pm · 27 min · No space")
        #expect(!line.hasSpace)
        #expect(line.space == TranscriptSubtitle.noSpace)
        #expect(TranscriptSpaceControl.accessibilityLabel(line) == "Space, No space")
    }

    /// Untitled: the title is the date already ("Sat 12 Dec · 3:05 pm"), so the line is "12 min · Work".
    @Test func anUntitledRecordingLeavesTheDateOut() {
        #expect(subtitle("2026-12-12T15:05:00+11:00", duration: 720, showsDate: false).text == "12 min · Work")
    }

    @Test func daysAreTodayYesterdayOrTheDate() {
        let c = Self.calendar
        #expect(TranscriptSubtitle.day(Self.date("2026-12-16T00:05:00+11:00"), now: Self.now, calendar: c, locale: Self.locale) == "Today")
        #expect(TranscriptSubtitle.day(Self.date("2026-12-15T23:59:00+11:00"), now: Self.now, calendar: c, locale: Self.locale) == "Yesterday")
        #expect(TranscriptSubtitle.day(Self.date("2026-12-10T19:30:00+11:00"), now: Self.now, calendar: c, locale: Self.locale) == "Thu 10 Dec")
        #expect(TranscriptSubtitle.day(Self.date("2025-12-10T19:30:00+11:00"), now: Self.now, calendar: c, locale: Self.locale) == "Wed 10 Dec 2025")
        // A date after today (another device's clock) reads as its date.
        #expect(TranscriptSubtitle.day(Self.date("2026-12-17T09:00:00+11:00"), now: Self.now, calendar: c, locale: Self.locale) == "Thu 17 Dec")
    }

    @Test func durationsAreTheTimelines() {
        #expect(subtitle("2026-12-15T11:30:00+11:00", duration: 3840).text == "Yesterday · 11:30 am · 1 h 4 min · Work")
        #expect(subtitle("2026-12-15T11:30:00+11:00", duration: 45).text == "Yesterday · 11:30 am · 45 s · Work")
    }

    @Test func theSourceNames() {
        #expect(TranscriptSubtitle.sourceName(recordingSource: .microphone, captureSources: .microphone) == "Microphone")
        #expect(TranscriptSubtitle.sourceName(recordingSource: .microphone, captureSources: .both) == "Microphone and Mac audio")
        #expect(TranscriptSubtitle.sourceName(recordingSource: .microphone, captureSources: .macAudio) == "Mac audio")
        #expect(TranscriptSubtitle.sourceName(recordingSource: .alwaysOn, captureSources: .microphone) == "Microphone")
        #expect(TranscriptSubtitle.sourceName(recordingSource: .imported, captureSources: .microphone) == nil)
    }

    /// A `spaceID` that names no space here (deleted elsewhere, not arrived) reads as no space.
    @Test func aSpaceThatIsNotHereReadsAsNone() {
        #expect(TranscriptSubtitle.spaceName(spaceID: Self.work.id, spaces: Self.spaces) == "Work")
        #expect(TranscriptSubtitle.spaceName(spaceID: UUID(), spaces: Self.spaces) == nil)
        #expect(TranscriptSubtitle.spaceName(spaceID: nil, spaces: Self.spaces) == nil)
    }

    /// The spaces in order, then "No space" last; the current one marked.
    @Test func thePillsAreTheSpacesThenNoSpace() {
        let options = TranscriptSpaceControl.options(spaces: Self.spaces, current: Self.personal.id)
        #expect(options.map(\.title) == ["Work", "Personal", "No space"])
        #expect(options.map(\.isCurrent) == [false, true, false])
        #expect(options.last?.isNone == true)
        #expect(options.last?.id == "none")
        let none = TranscriptSpaceControl.options(spaces: Self.spaces, current: nil)
        #expect(none.map(\.isCurrent) == [false, false, true])
        let gone = TranscriptSpaceControl.options(spaces: Self.spaces, current: UUID())
        #expect(gone.map(\.isCurrent) == [false, false, true])
        #expect(TranscriptSpaceControl.options(spaces: [], current: nil).map(\.title) == ["No space"])
    }

    /// Picking the space it was filed in makes it the user's choice; picking where it already is by hand writes
    /// nothing.
    @Test func aPickWritesUnlessItIsAlreadyThereByHand() {
        let options = TranscriptSpaceControl.options(spaces: Self.spaces, current: Self.work.id)
        let work = options[0], personal = options[1], none = options[2]
        #expect(TranscriptSpaceControl.writes(work, current: Self.work.id, spaces: Self.spaces, setByHand: false))
        #expect(!TranscriptSpaceControl.writes(work, current: Self.work.id, spaces: Self.spaces, setByHand: true))
        #expect(TranscriptSpaceControl.writes(personal, current: Self.work.id, spaces: Self.spaces, setByHand: true))
        #expect(TranscriptSpaceControl.writes(none, current: Self.work.id, spaces: Self.spaces, setByHand: true))
        #expect(!TranscriptSpaceControl.writes(none, current: nil, spaces: Self.spaces, setByHand: true))
        #expect(TranscriptSpaceControl.writes(none, current: nil, spaces: Self.spaces, setByHand: false))
    }

    @Test func theFallbackReasonReadsTheRecording() {
        typealias E = SpaceFiling.Explanation
        #expect(TranscriptSpaceControl.fallbackExplanation(current: nil, setByHand: false, spaces: Self.spaces) == E.notInSpace)
        #expect(TranscriptSpaceControl.fallbackExplanation(current: UUID(), setByHand: true, spaces: Self.spaces) == E.notInSpace)
        #expect(TranscriptSpaceControl.fallbackExplanation(current: Self.work.id, setByHand: true, spaces: Self.spaces)
                == E.byHand(space: "Work"))
        #expect(TranscriptSpaceControl.fallbackExplanation(current: Self.work.id, setByHand: false, spaces: Self.spaces)
                == E.inSpace(space: "Work"))
        #expect(E.byHand(space: "Work").line == "You put this in Work.")
    }
}
