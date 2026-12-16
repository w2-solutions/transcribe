import Foundation
import Testing
import TranscribeCore
@testable import TranscribeKit

/// The new share sheet's model (`contact-sharing.md` "The share sheet"; boards SH-iPhone-ShareSheet and
/// SH-iPhone-Paired): rows and their state lines, the start ticks and level, what Share writes, the button, the note,
/// rules through a tag or space, "In this recording", and the question Share asks before taking something away.
@Suite("ShareSheetModel")
struct ShareSheetModelTests {
    typealias Person = ShareSheetModel.Person
    typealias Speaker = ShareSheetModel.Speaker

    let sam = UUID(uuidString: "00000000-0000-0000-0000-00000000005A")!
    let priya = UUID(uuidString: "00000000-0000-0000-0000-0000000000B1")!
    let dana = UUID(uuidString: "00000000-0000-0000-0000-0000000000DA")!
    let lee = UUID(uuidString: "00000000-0000-0000-0000-0000000000EE")!
    let recording = UUID(uuidString: "00000000-0000-0000-0000-0000000000AA")!
    let work = UUID(uuidString: "00000000-0000-0000-0000-0000000000C1")!
    let ideas = UUID(uuidString: "00000000-0000-0000-0000-0000000000C2")!
    let space = UUID(uuidString: "00000000-0000-0000-0000-0000000000C3")!
    let samVoice = UUID(uuidString: "00000000-0000-0000-0000-0000000000F1")!
    let karanVoice = UUID(uuidString: "00000000-0000-0000-0000-0000000000F2")!
    let meVoice = UUID(uuidString: "00000000-0000-0000-0000-0000000000F3")!

    func samRow(_ level: ShareLevel? = nil, pairing: SharePairing = .paired, acceptedOn: Date? = nil) -> Person {
        Person(id: sam, name: "Sam", pairing: pairing, currentLevel: level, acceptedOn: acceptedOn)
    }
    func priyaRow(_ level: ShareLevel? = nil, pairing: SharePairing = .invited) -> Person {
        Person(id: priya, name: "Priya", pairing: pairing, currentLevel: level)
    }
    func danaRow(_ level: ShareLevel? = nil, pairing: SharePairing = .notInvited) -> Person {
        Person(id: dana, name: "Dana", pairing: pairing, currentLevel: level)
    }
    func model(_ people: [Person], speakers: [Speaker] = [], contactInvites: Bool = false,
               canEdit: Bool = true) -> ShareSheetModel {
        ShareSheetModel(targetTitle: "Site handover with Karan", people: people, speakers: speakers,
                        contactInvites: contactInvites, canEdit: canEdit)
    }
    func row(_ m: ShareSheetModel, _ id: UUID) -> Person { m.people.first { $0.id == id }! }
    func line(_ m: ShareSheetModel, _ id: UUID) -> String { m.stateLine(for: row(m, id)) }

    func date(_ day: Int, _ month: Int) -> Date {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "UTC")!
        return c.date(from: DateComponents(year: 2026, month: month, day: day, hour: 9))!
    }
    let locale = Locale(identifier: "en_AU")
    let utc = TimeZone(identifier: "UTC")!

    // MARK: Start

    @Test func startsAtTranscriptWithNobodyTicked() {
        let m = ShareSheetModel(targetTitle: "Site handover with Karan", people: [])
        #expect(m.level == .transcript && m.ticked.isEmpty && !m.levelChanged)
        #expect(m.buttonTitle == "Share" && !m.isButtonEnabled && m.buttonRole == .share)
        #expect(SharePairing.allCases == [.paired, .invited, .notInvited, .paused])
    }

    @Test func pairingFollowsThePersonStatus() {
        #expect(SharePairing(.accepted) == .paired)
        #expect(SharePairing(.invited) == .invited)
        #expect(SharePairing(.notInvited) == .notInvited)
        #expect(SharePairing(.paused) == .paused)
    }

    @Test func peopleWithADirectRuleStartTickedAtTheHighestLevel() {
        let m = model([samRow(.summary), priyaRow(.audio), danaRow()])
        #expect(m.ticked == [sam, priya])
        #expect(m.level == .audio && m.startLevel == .audio)
        #expect(m.plan.isEmpty)
        #expect(m.buttonTitle == "Share" && !m.isButtonEnabled)
    }

    @Test func rowsArePairedThenInvitedThenNotInvitedThenPaused() {
        let paused = Person(id: lee, name: "Lee", pairing: .paused)
        let m = model([paused, danaRow(), priyaRow(), samRow()])
        #expect(m.people.map(\.id) == [sam, priya, dana, lee])
        // Each group keeps the order it came in (people oldest first).
        let second = Person(id: lee, name: "Lee", pairing: .paired)
        #expect(model([danaRow(), samRow(), second]).people.map(\.id) == [sam, lee, dana])
    }

    // MARK: The level line

    @Test func eachLevelHasItsLine() {
        #expect(SharingCopy.sheetLevelLine(.summary) == "The summary only. Not the transcript or the audio.")
        #expect(SharingCopy.sheetLevelLine(.transcript) == "The transcript and summary. Not the audio.")
        #expect(SharingCopy.sheetLevelLine(.audio) == "The audio, transcript and summary.")
        var m = model([samRow()])
        #expect(m.levelLine == "The transcript and summary. Not the audio.")
        m.setLevel(.audio)
        #expect(m.levelLine == "The audio, transcript and summary.")
    }

    // MARK: State lines

    @Test func theBoardsLines() {
        let m = model([samRow(), priyaRow(), danaRow(), Person(id: lee, name: "Lee", pairing: .paused)])
        #expect(line(m, sam) == "Paired · gets it straight away")
        #expect(line(m, priya) == "Invited · gets it once Priya accepts")
        #expect(line(m, dana) == "Not invited · gets an invite when you share")
        #expect(line(m, lee) == "Paused · gets it once sharing resumes")
        // Ticking a new person keeps the line: nothing has changed yet.
        var ticked = m
        ticked.toggle(sam)
        #expect(line(ticked, sam) == "Paired · gets it straight away")
    }

    @Test func aPersonWhoHasItSaysWhat() {
        let m = model([samRow(.transcript), Person(id: lee, name: "Lee", pairing: .paused, currentLevel: .audio)])
        #expect(line(m, sam) == "Has the transcript")
        #expect(line(m, lee) == "Paused · has the audio")
        #expect(line(model([samRow(.summary)]), sam) == "Has the summary")
    }

    @Test func aPendingChangeIsSaidOnTheRow() {
        var m = model([samRow(.transcript), priyaRow(.transcript), danaRow(.summary)])
        m.setLevel(.audio)
        #expect(line(m, sam) == "Has the transcript · changes to the audio when you share")
        // Not yet paired: the line says what they will get.
        #expect(line(m, priya) == "Invited · gets the audio once Priya accepts")
        #expect(line(m, dana) == "Not invited · gets the audio once invited")
        m.toggle(sam)
        m.toggle(priya)
        m.toggle(dana)
        #expect(line(m, sam) == "Has the transcript · removed when you share")
        #expect(line(m, priya) == "Invited · removed when you share")
        #expect(line(m, dana) == "Not invited · removed when you share")
    }

    @Test func throughARuleTheRowIsTickedAndLocked() {
        let viaWork = Person(id: sam, name: "Sam", pairing: .paired, viaRuleName: "Work", viaLevel: .summary,
                             viaTarget: .tag(work))
        var m = model([viaWork, danaRow()])
        let r = row(m, sam)
        #expect(r.isLockedByRule && m.isTicked(r) && !m.canToggle(r))
        #expect(!m.ticked.contains(sam))
        #expect(line(m, sam) == "Has the summary through Work")
        m.toggle(sam)
        #expect(m.isTicked(row(m, sam)) && m.plan.isEmpty)
        // A level change never writes for them.
        m.setLevel(.audio)
        #expect(m.plan.isEmpty && line(m, sam) == "Has the summary through Work")
        #expect(SharingCopy.sheetChangeIn("Work") == "Change in Work’s sharing")
        // Not yet paired, through a rule.
        let invited = Person(id: priya, name: "Priya", pairing: .invited, viaRuleName: "Work", viaLevel: .summary)
        let notInvited = Person(id: dana, name: "Dana", pairing: .notInvited, viaRuleName: "Work", viaLevel: .audio)
        let n = model([invited, notInvited])
        #expect(line(n, priya) == "Invited · gets the summary through Work once Priya accepts")
        #expect(line(n, dana) == "Not invited · gets the audio through Work once invited")
    }

    @Test func aDirectRuleBesideARuleCanBeUntickedAndKeepsTheRule() {
        let both = Person(id: sam, name: "Sam", pairing: .paired, currentLevel: .transcript, viaRuleName: "Work",
                          viaLevel: .summary, viaTarget: .tag(work))
        var m = model([both])
        #expect(m.canToggle(row(m, sam)) && m.isTicked(row(m, sam)))
        #expect(line(m, sam) == "Has the transcript")
        m.toggle(sam)
        #expect(line(m, sam) == "Has the transcript · keeps the summary through Work")
        #expect(m.plan.removals.map(\.personID) == [sam])
        // The rule higher than their own: the row names the rule.
        let higher = Person(id: sam, name: "Sam", pairing: .paired, currentLevel: .summary, viaRuleName: "Work",
                            viaLevel: .audio)
        #expect(line(model([higher]), sam) == "Has the audio through Work")
    }

    // MARK: What Share writes

    @Test func thePlanAddsChangesRemovesAndInvites() {
        var m = model([samRow(.transcript), priyaRow(.summary), danaRow(),
                       Person(id: lee, name: "Lee", pairing: .paired)])
        m.toggle(dana)
        m.toggle(lee)
        m.toggle(priya)
        m.setLevel(.audio)
        let plan = m.plan
        // Row order: Sam and Lee (paired), Priya (invited), Dana (not invited).
        #expect(m.people.map(\.id) == [sam, lee, priya, dana])
        #expect(plan.writes == [
            ShareSheetWrite(personID: sam, name: "Sam", from: .transcript, to: .audio),
            ShareSheetWrite(personID: lee, name: "Lee", from: nil, to: .audio),
            ShareSheetWrite(personID: priya, name: "Priya", from: .summary, to: nil),
            ShareSheetWrite(personID: dana, name: "Dana", from: nil, to: .audio),
        ])
        #expect(plan.adds.map(\.personID) == [lee, dana])
        #expect(plan.levelChanges.map(\.personID) == [sam])
        #expect(plan.removals.map(\.personID) == [priya])
        #expect(plan.invites == [dana])
        #expect(plan.writes.filter(\.takesSomethingAway).map(\.personID) == [priya])
    }

    @Test func untilTheLevelMovesPeopleKeepTheirOwnLevel() {
        // Sam has the transcript, Priya the audio: the sheet opens at Audio, and ticking Dana gives only Dana the audio.
        var m = model([samRow(.transcript), priyaRow(.audio, pairing: .paired), danaRow()])
        m.toggle(dana)
        #expect(m.plan.writes == [ShareSheetWrite(personID: dana, name: "Dana", from: nil, to: .audio)])
        #expect(line(m, sam) == "Has the transcript")
        // Moving the level, even back, gives everyone ticked the level shown.
        m.setLevel(.transcript)
        m.setLevel(.audio)
        #expect(m.levelChanged)
        #expect(m.plan.levelChanges == [ShareSheetWrite(personID: sam, name: "Sam", from: .transcript, to: .audio)])
    }

    @Test func aDownwardLevelTakesSomethingAway() {
        var m = model([samRow(.audio)])
        m.setLevel(.summary)
        #expect(m.plan.writes == [ShareSheetWrite(personID: sam, name: "Sam", from: .audio, to: .summary)])
        #expect(m.plan.writes[0].takesSomethingAway)
        #expect(m.buttonTitle == "Update Sharing" && m.buttonRole == .update)
    }

    // MARK: The button

    @Test func theButtonNamesWhoGetsIt() {
        var m = model([samRow(), priyaRow(), danaRow()])
        #expect(m.buttonTitle == "Share" && !m.isButtonEnabled)
        m.toggle(sam)
        #expect(m.buttonTitle == "Share with Sam" && m.isButtonEnabled && m.buttonRole == .share)
        m.toggle(priya)
        #expect(m.buttonTitle == "Share with Sam and Priya")
        m.toggle(dana)
        #expect(m.buttonTitle == "Share with 3 people")
        m.toggle(sam)
        m.toggle(priya)
        m.toggle(dana)
        #expect(m.buttonTitle == "Share" && !m.isButtonEnabled)
    }

    @Test func aNewPersonBesideALevelChangeIsStillAShare() {
        var m = model([samRow(.transcript), danaRow()])
        m.setLevel(.audio)
        m.toggle(dana)
        #expect(m.buttonTitle == "Share with Dana")
    }

    @Test func anUntickOfSomeIsAnUpdateAndOfEveryoneAStop() {
        var m = model([samRow(.transcript), priyaRow(.transcript, pairing: .paired)])
        m.toggle(priya)
        #expect(m.buttonTitle == "Update Sharing" && m.buttonRole == .update && m.isButtonEnabled)
        m.toggle(sam)
        #expect(m.buttonTitle == "Stop Sharing" && m.buttonRole == .stop && m.isButtonEnabled)
        #expect(m.plan.removals.count == 2 && m.plan.invites.isEmpty)
        // A person who has it through a rule stays ticked; everyone else unticked still stops.
        let viaWork = Person(id: lee, name: "Lee", pairing: .paired, viaRuleName: "Work", viaLevel: .summary)
        var n = model([samRow(.transcript), viaWork])
        n.toggle(sam)
        #expect(n.buttonRole == .stop)
    }

    @Test func aTickedPersonNeverInvitedIsInvitedOnShare() {
        // Dana already has the transcript but was never invited: Share invites her.
        let m = model([danaRow(.transcript)])
        #expect(m.plan.writes.isEmpty && m.plan.invites == [dana])
        #expect(m.buttonTitle == "Share with Dana" && m.isButtonEnabled)
    }

    @Test func nothingIsEditableWithSyncOff() {
        var m = model([samRow(.transcript), danaRow()], canEdit: false)
        m.toggle(dana)
        m.setLevel(.audio)
        #expect(m.ticked == [sam] && m.level == .transcript && !m.levelChanged)
        #expect(!m.canToggle(row(m, dana)) && !m.isButtonEnabled)
        #expect(m.note(platform: .iPhone) == nil)
    }

    @Test func addPersonJoinsTicked() {
        var m = model([samRow(), danaRow()])
        m.add(Person(id: lee, name: "Lee", pairing: .notInvited))
        #expect(m.people.map(\.id) == [sam, dana, lee])
        #expect(m.ticked == [lee])
        #expect(m.buttonTitle == "Share with Lee" && m.plan.invites == [lee])
    }

    // MARK: The note

    @Test func noInviteNeededForAPairedPerson() {
        var m = model([samRow(acceptedOn: date(2, 12)), priyaRow()])
        #expect(m.note(platform: .iPhone, locale: locale, timeZone: utc) == nil)
        m.toggle(sam)
        #expect(m.note(platform: .iPhone, locale: locale, timeZone: utc) == "No invite needed: Sam accepted on 2 Dec.")
        // No date known.
        var n = model([samRow()])
        n.toggle(sam)
        #expect(n.note(platform: .iPhone) == "No invite needed: Sam has accepted.")
        // Two paired people.
        var two = model([samRow(), Person(id: lee, name: "Lee", pairing: .paired)])
        two.toggle(sam)
        two.toggle(lee)
        #expect(two.note(platform: .iPhone) == "No invite needed: Sam and Lee have accepted.")
    }

    @Test func anInvitedPersonGetsItAfterAccepting() {
        var m = model([samRow(), priyaRow()])
        m.toggle(priya)
        #expect(m.note(platform: .iPhone) == "Priya gets it after accepting the invitation.")
        m.toggle(sam)
        #expect(m.note(platform: .iPhone) == "Priya gets it after accepting the invitation.")
    }

    @Test func aPersonNeverInvitedGetsAnInviteFirst() {
        var m = model([danaRow()])
        m.toggle(dana)
        #expect(m.note(platform: .iPhone) == "Dana gets an invite first.")
        #expect(m.note(platform: .mac)
            == "Dana gets an invite first. If the invitation window fails on this Mac, invite Dana from your iPhone.")
        var both = model([priyaRow(), danaRow(), Person(id: lee, name: "Lee", pairing: .notInvited)])
        both.toggle(priya)
        both.toggle(dana)
        both.toggle(lee)
        #expect(both.note(platform: .iPhone)
            == "Dana and Lee get invites first. Priya gets it after accepting the invitation.")
        #expect(both.note(platform: .mac) == "Dana and Lee get invites first. If the invitation window fails on this Mac, invite them from your iPhone. Priya gets it after accepting the invitation.")
    }

    @Test func aPausedPersonGetsItOnceSharingResumes() {
        var m = model([Person(id: lee, name: "Lee", pairing: .paused)])
        m.toggle(lee)
        #expect(m.note(platform: .iPhone) == "Lee gets it once sharing resumes.")
    }

    @Test func noNoteForALevelChangeOrAStop() {
        var m = model([samRow(.transcript)])
        m.setLevel(.audio)
        #expect(m.buttonRole == .update && m.note(platform: .iPhone) == nil)
        var s = model([samRow(.transcript)])
        s.toggle(sam)
        #expect(s.buttonRole == .stop && s.note(platform: .iPhone) == nil)
    }

    @Test func theToastNamesWhoGotIt() {
        var m = model([samRow(), priyaRow(.transcript)])
        m.toggle(sam)
        #expect(m.doneToast == "Shared with Sam")
        var u = model([samRow(.transcript)])
        u.setLevel(.audio)
        #expect(u.doneToast == "Sharing updated")
    }

    // MARK: In this recording

    @Test func speakersLinkedToAPersonShowAsThatPerson() {
        let linked = Person(id: sam, name: "Sam", pairing: .paired, slot: 2, voiceProfileID: samVoice)
        let speakers = [
            Speaker(voiceProfileID: samVoice, name: "Sam", slot: 2),
            Speaker(voiceProfileID: karanVoice, name: "Karan", slot: 0),
            Speaker(voiceProfileID: meVoice, name: "Liam", slot: 1, isMe: true),
            Speaker(voiceProfileID: karanVoice, name: "Karan", slot: 0),
        ]
        let m = model([linked, danaRow()], speakers: speakers)
        #expect(m.speakers.map(\.id) == [karanVoice])
        #expect(row(m, sam).isInRecording && !row(m, dana).isInRecording)
        #expect(m.speakers[0].line == "Speaker · not linked to a contact")
        // Release 1 (and the Mac): the section is off.
        #expect(!m.showsInThisRecording)
        #expect(model([linked], speakers: speakers, contactInvites: true).showsInThisRecording)
        #expect(!model([linked], speakers: [speakers[0]], contactInvites: true).showsInThisRecording)
        let withContact = Speaker(voiceProfileID: karanVoice, name: "Karan", slot: 0, contactName: "Karan Mehta")
        #expect(withContact.line == "Karan Mehta · in Contacts")
    }

    // MARK: Built from the index

    func index(rules: [(UUID, ShareTarget, ShareLevel)], tagIDs: Set<UUID> = []) -> SharingIndex {
        SharingIndex(people: [.init(id: sam, label: "Sam"), .init(id: priya, label: "Priya"),
                              .init(id: dana, label: "Dana")],
                     rules: rules.map { ActiveShareRule(id: UUID(), personID: $0.0, target: $0.1, level: $0.2) },
                     recordings: [.init(id: recording, isReady: true, tagIDs: tagIDs)],
                     tags: [.init(id: work, name: "💼 Work", order: 0), .init(id: ideas, name: "💡 Ideas", order: 1),
                            .init(id: space, name: "🟦 Work", order: 2)])
    }

    @Test func fromTheIndexDirectRulesTickAndTagOrSpaceRulesLock() {
        let idx = index(rules: [(sam, .recording(recording), .summary), (sam, .tag(ideas), .transcript),
                                (priya, .tag(work), .summary), (priya, .tag(ideas), .summary),
                                (dana, .tag(space), .transcript)],
                        tagIDs: [work, ideas])
        let facts: [UUID: ShareSheetModel.PersonFacts] = [
            sam: .init(status: .accepted, voiceProfileID: samVoice, slot: 3), priya: .init(status: .invited),
        ]
        let m = ShareSheetModel.make(index: idx, target: .recording(recording), title: "Weekly sync",
                                     spaceID: space, spaceName: "Work", facts: facts,
                                     speakers: [Speaker(voiceProfileID: samVoice, name: "Sam", slot: 3)])
        #expect(m.people.map(\.id) == [sam, priya, dana])
        let s = row(m, sam), p = row(m, priya), d = row(m, dana)
        #expect(s.pairing == .paired && s.currentLevel == .summary && s.viaLevel == .transcript)
        #expect(s.viaRuleName == "💡 Ideas" && s.viaTarget == .tag(ideas) && s.slot == 3 && s.isInRecording)
        // A tie between tags goes to the first in display order.
        #expect(p.pairing == .invited && p.isLockedByRule && p.viaRuleName == "💼 Work" && p.viaTarget == .tag(work))
        // The space's rule, by its own name; no facts reads as not invited.
        #expect(d.pairing == .notInvited && d.isLockedByRule && d.viaRuleName == "Work" && d.viaLevel == .transcript)
        #expect(m.ticked == [sam] && m.level == .summary)
        #expect(m.stateLine(for: s) == "Has the transcript through 💡 Ideas")
        #expect(m.stateLine(for: d) == "Not invited · gets the transcript through Work once invited")
    }

    @Test func forATagOnlyItsOwnRulesCount() {
        let idx = index(rules: [(sam, .tag(work), .audio), (priya, .tag(ideas), .summary)], tagIDs: [work])
        let m = ShareSheetModel.make(index: idx, target: .tag(work), title: "💼 Work", facts: [:],
                                     speakers: [Speaker(voiceProfileID: karanVoice, name: "Karan", slot: 0)],
                                     contactInvites: true)
        #expect(row(m, sam).currentLevel == .audio && !row(m, sam).hasViaRule)
        #expect(row(m, priya).currentLevel == nil && !row(m, priya).hasViaRule)
        #expect(m.ticked == [sam] && m.level == .audio)
        #expect(m.speakers.isEmpty && !m.showsInThisRecording)
    }

    // MARK: Asking before Share takes something away

    @Test func shareAsksOnlyWhenSomeoneLosesSomething() {
        let idx = index(rules: [(sam, .recording(recording), .transcript), (priya, .recording(recording), .audio)])
        let people = [samRow(.transcript), priyaRow(.audio, pairing: .paired), danaRow()]
        // Adding someone takes nothing away.
        var add = model(people)
        add.toggle(dana)
        #expect(add.confirmation(index: idx, target: .recording(recording)) == .apply)
        #expect(add.confirmation(index: nil, target: .recording(recording)) == .apply)
        // One removal: today's wording.
        var one = ShareSheetModel(targetTitle: "Weekly sync", people: people)
        one.toggle(sam)
        let expected = ShareLevelPrompt(title: SharingCopy.unshareTitle("Weekly sync", "Sam"),
                                        message: SharingCopy.unshareMessage("Sam"),
                                        confirm: SharingCopy.stopSharing, removesCopies: true)
        #expect(one.confirmation(index: idx, target: .recording(recording)) == .ask(expected))
        // Unreadable index: refused.
        #expect(one.confirmation(index: nil, target: .recording(recording)) == .refuse)
        // Everyone unticked: one question naming both.
        one.toggle(priya)
        guard case .ask(let both) = one.confirmation(index: idx, target: .recording(recording)) else {
            Issue.record("expected a question")
            return
        }
        #expect(both.title == "Stop sharing “Weekly sync” with Sam and Priya?")
        #expect(both.confirm == SharingCopy.stopSharing && both.removesCopies)
        #expect(both.message == SharingCopy.unshareMessage("Sam") + " " + SharingCopy.unshareMessage("Priya"))
    }

    @Test func aLoweringAndARemovalTogetherNameWhoLosesACopy() {
        let idx = index(rules: [(sam, .recording(recording), .audio), (priya, .recording(recording), .audio)])
        var m = ShareSheetModel(targetTitle: "Weekly sync", people: [samRow(.audio), priyaRow(.audio, pairing: .paired)])
        m.setLevel(.transcript)
        guard case .ask(let lower) = m.confirmation(index: idx, target: .recording(recording)) else {
            Issue.record("expected a question")
            return
        }
        #expect(lower.title == "Share less with Sam and Priya?" && lower.confirm == SharingCopy.shareLess)
        #expect(lower.message == "Sam's copy loses the audio. Priya's copy loses the audio.")
        m.toggle(priya)
        guard case .ask(let mixed) = m.confirmation(index: idx, target: .recording(recording)) else {
            Issue.record("expected a question")
            return
        }
        #expect(mixed.title == "Stop sharing “Weekly sync” with Priya?" && mixed.removesCopies)
        #expect(mixed.message == "Sam's copy loses the audio. " + SharingCopy.unshareMessage("Priya"))
    }

    @Test func removingARuleAnotherRuleOutranksAsksNothing() {
        // Sam has the summary directly and the transcript through Work: removing the summary loses nothing.
        let idx = index(rules: [(sam, .recording(recording), .summary), (sam, .tag(work), .transcript)], tagIDs: [work])
        var m = ShareSheetModel.make(index: idx, target: .recording(recording), title: "Weekly sync",
                                     facts: [sam: .init(status: .accepted)])
        m.toggle(sam)
        #expect(m.plan.removals.map(\.personID) == [sam])
        #expect(m.confirmation(index: idx, target: .recording(recording)) == .apply)
    }

    // MARK: Words

    @Test func buttonAndNoteWords() {
        #expect(SharingCopy.sheetShareWith([]) == "Share")
        #expect(SharingCopy.sheetShareWith(["Sam"]) == "Share with Sam")
        #expect(SharingCopy.sheetShareWith(["Sam", "Priya"]) == "Share with Sam and Priya")
        #expect(SharingCopy.sheetShareWith(["Sam", "Priya", "Dana", "Lee"]) == "Share with 4 people")
        #expect(SharingCopy.sheetSharedWith(["Sam", "Priya", "Dana"]) == "Shared with Sam, Priya and 1 other")
        #expect(SharingCopy.sheetNoInviteNeeded("Sam", acceptedOn: "2 Dec") == "No invite needed: Sam accepted on 2 Dec.")
        #expect(SharingCopy.sheetSpeakerLine(contactName: "  ") == "Speaker · not linked to a contact")
        #expect(SharingCopy.sheetHas(.transcript, through: nil, paused: false) == "Has the transcript")
    }
}
