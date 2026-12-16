import Foundation
import Testing
import TranscribeCore
@testable import TranscribeKit

/// The Mac People section's logic (`people.md` "Mac People", `MacPeopleModel.swift`): search, the keyboard's walk,
/// the selection after a discard, and the wording.
@Suite("MacPeopleModel")
struct MacPeopleModelTests {
    typealias M = MacPeopleModel
    typealias L = PeopleListModel

    let physio = UUID(), weekly = UUID(), footy = UUID()
    let karanID = UUID(), liamID = UUID(), meiID = UUID(), danaID = UUID(), samPersonID = UUID(), samVoiceID = UUID()

    /// 2026-12-16 15:30 in Melbourne.
    let now = Date(timeIntervalSince1970: 1_797_395_400)

    var calendar: Calendar {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "Australia/Melbourne")!
        return c
    }
    let locale = Locale(identifier: "en_AU")

    private func unnamed() -> [L.UnnamedVoice] {
        [
            L.UnnamedVoice(recordingID: physio, key: "S2", ordinal: 2, slot: 2, suggestedName: "Priya",
                           recordedAt: now.addingTimeInterval(-3_600), recordingDuration: 1_620, seconds: 40),
            L.UnnamedVoice(recordingID: weekly, key: "S4", ordinal: 4, slot: 3,
                           recordedAt: now.addingTimeInterval(-86_400), recordingDuration: 3_840, seconds: 30),
            L.UnnamedVoice(recordingID: footy, key: "S3", ordinal: 3, slot: 2,
                           recordedAt: now.addingTimeInterval(-6 * 86_400), recordingDuration: 1_080, seconds: 20),
        ]
    }

    private func people() -> [L.Person] {
        [
            L.Person(id: liamID, name: "Liam", slot: 3, isMe: true, recordingCount: 61),
            L.Person(id: karanID, name: "Karan", slot: 0, recordingCount: 12, company: "Northside Build"),
            L.Person(id: meiID, name: "Mei", slot: 5, recordingCount: 4),
            L.Person(id: samVoiceID, name: "Sam", slot: 1, recordingCount: 9),
        ]
    }

    private func sharing() -> [L.SharingPerson] {
        [L.SharingPerson(id: danaID, label: "Dana"),
         L.SharingPerson(id: samPersonID, label: "Sam", voiceProfileID: samVoiceID, recordingCount: 2)]
    }

    // MARK: Search

    @Test func anEmptyQueryIsTheListAsItIs() {
        let a = M.content(unnamed: unnamed(), people: people(), spaceID: nil, showAllUnnamed: false,
                          sharingWith: sharing(), query: "  ")
        let b = L.content(unnamed: unnamed(), people: people(), spaceID: nil, showAllUnnamed: false,
                          sharingWith: sharing())
        #expect(a == b)
        #expect(a.sharingWith.map(\.label) == ["Dana"])
    }

    @Test func searchMatchesNamesOrganisationsAndQuotes() {
        let byName = M.content(unnamed: unnamed(), people: people(), spaceID: nil, showAllUnnamed: false, query: "kar")
        #expect(byName.voices.map(\.name) == ["Karan"])
        #expect(byName.unnamed.isEmpty && byName.unnamedTotal == 0)

        let byCompany = M.content(unnamed: [], people: people(), spaceID: nil, showAllUnnamed: false,
                                  query: "northside")
        #expect(byCompany.voices.map(\.name) == ["Karan"])

        let byQuote = M.content(unnamed: [], people: people(), spaceID: nil, showAllUnnamed: false, query: "CHECKLIST",
                                quotes: [karanID: ["Thanks for coming out. I want to go down the checklist"]])
        #expect(byQuote.voices.map(\.name) == ["Karan"])
    }

    @Test func searchIgnoresDiacritics() {
        let people = [L.Person(id: UUID(), name: "Zoë", slot: 1)]
        let found = M.content(unnamed: [], people: people, spaceID: nil, showAllUnnamed: false, query: "zoe")
        #expect(found.voices.count == 1)
    }

    @Test func searchFindsUnnamedVoicesByTitleOrRecordingAndShowsEveryMatch() {
        let titles = [physio: "Physio appointment", weekly: "Weekly sync", footy: "Footy club committee"]
        let byTitle = M.content(unnamed: unnamed(), people: [], spaceID: nil, showAllUnnamed: false, query: "priya",
                                recordingTitles: titles)
        #expect(byTitle.unnamed.map(\.title) == ["Priya?"])
        let byRecording = M.content(unnamed: unnamed(), people: [], spaceID: nil, showAllUnnamed: false,
                                    query: "weekly", recordingTitles: titles)
        #expect(byRecording.unnamed.map(\.title) == ["Speaker 4"])

        // Seven matches while searching: all show, no "Show all".
        let many = (1...7).map { i in
            L.UnnamedVoice(recordingID: UUID(), key: "S\(i)", ordinal: i, slot: 0,
                           recordedAt: now.addingTimeInterval(Double(-i) * 60), recordingDuration: 60, seconds: 10)
        }
        let all = M.content(unnamed: many, people: [], spaceID: nil, showAllUnnamed: false, query: "speaker")
        #expect(all.unnamed.count == 7 && !all.showsShowAll)
    }

    @Test func searchKeepsALinkedPersonOutEvenWhenTheirVoiceDoesNotMatch() {
        let found = M.content(unnamed: [], people: people(), spaceID: nil, showAllUnnamed: false,
                              sharingWith: sharing(), query: "sam")
        #expect(found.voices.map(\.name) == ["Sam"])
        #expect(found.sharingWith.isEmpty)
        let dana = M.content(unnamed: [], people: people(), spaceID: nil, showAllUnnamed: false,
                             sharingWith: sharing(), query: "dan")
        #expect(dana.sharingWith.map(\.label) == ["Dana"])
        #expect(dana.voices.isEmpty)
    }

    @Test func searchUnderASpaceStillScopes() {
        let work = UUID()
        var inWork = people()
        inWork[1].spaceIDs = [work]
        let found = M.content(unnamed: [], people: inWork, spaceID: work, showAllUnnamed: false,
                              sharingWith: sharing(), sharedWithYou: [L.Sender(ownerKey: "sam", name: "Sam", recordingCount: 1)],
                              query: "a")
        #expect(found.voices.map(\.name) == ["Karan"])
        #expect(found.sharingWith.isEmpty && found.sharedWithYou.isEmpty)
    }

    // MARK: Rows and the keyboard

    @Test func rowsAreUnnamedThenVoicesThenSharingWith() {
        let content = L.content(unnamed: unnamed(), people: people(), spaceID: nil, showAllUnnamed: false,
                                sharingWith: sharing(),
                                sharedWithYou: [L.Sender(ownerKey: "sam", name: "Sam", recordingCount: 1)])
        let rows = M.rows(content)
        #expect(rows == [
            .unnamed(recordingID: physio, key: "S2"), .unnamed(recordingID: weekly, key: "S4"),
            .unnamed(recordingID: footy, key: "S3"),
            .person(liamID), .person(karanID), .person(meiID), .person(samVoiceID),
            .sharingWith(danaID),
        ])
    }

    @Test func stepMovesAndStopsAtTheEnds() {
        let a = MacPeopleItem.person(liamID), b = MacPeopleItem.person(karanID), c = MacPeopleItem.sharingWith(danaID)
        let rows = [a, b, c]
        #expect(M.step(nil, by: 1, in: rows) == a)
        #expect(M.step(nil, by: -1, in: rows) == c)
        #expect(M.step(a, by: 1, in: rows) == b)
        #expect(M.step(b, by: -1, in: rows) == a)
        #expect(M.step(a, by: -1, in: rows) == a)
        #expect(M.step(c, by: 1, in: rows) == c)
        #expect(M.step(.person(UUID()), by: 1, in: rows) == a)
        #expect(M.step(a, by: 1, in: []) == nil)
    }

    @Test func afterADiscardTheNextUnnamedVoiceIsSelected() {
        let u1 = MacPeopleItem.unnamed(recordingID: physio, key: "S2")
        let u2 = MacPeopleItem.unnamed(recordingID: weekly, key: "S4")
        let u3 = MacPeopleItem.unnamed(recordingID: footy, key: "S3")
        let liam = MacPeopleItem.person(liamID)
        let rows = [u1, u2, u3, liam]
        #expect(M.selection(after: u1, in: rows) == u2)
        // The last unnamed voice goes back up, never on to a saved voice.
        #expect(M.selection(after: u3, in: rows) == u2)
        #expect(M.selection(after: u1, in: [u1, liam]) == nil)
        #expect(M.selection(after: .unnamed(recordingID: UUID(), key: "S1"), in: rows) == nil)
    }

    @Test func resolveDropsWhatIsGone() {
        let rows: [MacPeopleItem] = [.person(liamID), .sharingWith(danaID)]
        #expect(M.resolve(.person(liamID), in: rows) == .person(liamID))
        #expect(M.resolve(.person(karanID), in: rows) == nil)
        #expect(M.resolve(nil, in: rows) == nil)
    }

    // MARK: Wording

    @Test func unnamedSubtitles() {
        let v = unnamed()
        #expect(M.unnamedSubtitle(v[0], now: now, calendar: calendar, locale: locale) == "Today · 27 min recording")
        #expect(M.unnamedSubtitle(v[1], now: now, calendar: calendar, locale: locale) == "Yesterday · 1 h 4 min recording")
        #expect(M.unnamedSubtitle(v[2], now: now, calendar: calendar, locale: locale) == "Thu 10 Dec · 18 min recording")
        let lastYear = now.addingTimeInterval(-365 * 86_400)
        #expect(M.day(lastYear, now: now, calendar: calendar, locale: locale) == "Tue 16 Dec 2025")
    }

    @Test func discardWordingUsesTheNameTheTranscriptKeeps() {
        let priya = unnamed()[0]
        #expect(M.keptName(priya) == "Speaker 2")
        #expect(M.discardToast(priya) == "Discarded \u{201C}Speaker 2\u{201D}")
        #expect(M.discardNote(priya)
            == "Discard keeps \u{201C}Speaker 2\u{201D} in this transcript, learns nothing and never asks about this voice again.")
        #expect(M.fromRecording("Weekly sync") == "From \u{201C}Weekly sync\u{201D}")
        #expect(M.undoSeconds == 5)
    }

    @Test func emptyTexts() {
        #expect(M.emptyText(spaceName: nil, query: "")
            == "No voices yet. Name a speaker in any transcript and Transcribe will recognise them next time.")
        #expect(M.emptyText(spaceName: "Work", query: "") == "No one in Work yet.")
        #expect(M.emptyText(spaceName: "Work", query: " kar ") == "No people match \u{201C}kar\u{201D}.")
    }

    @Test func voiceLabels() {
        let p = people()
        #expect(M.voiceLabel(p[0], sharedWith: false, platform: .mac) == "Liam, you. In 61 recordings")
        #expect(M.voiceLabel(p[3], sharedWith: true, platform: .mac) == "Sam. In 9 recordings. You share with Sam")
        let priya = L.Person(id: UUID(), name: "Priya", slot: 2, needsResample: true)
        #expect(M.voiceLabel(priya, sharedWith: false, platform: .mac) == "Priya. Needs a new sample on this Mac")
    }
}
