import Foundation
import Testing
import TranscribeCore
@testable import TranscribeFakes
@testable import TranscribeKit

/// Contacts' pure rules (release 2, tranches 4.1 and 4.2; `contact-sharing.md`, `ContactRules.swift`): a contact's
/// names and lines, who an invite goes to, what a pick shows first, what the Name sheet's "From Contacts…" puts in the
/// field and links, and the person page's Contact and Sharing sections.
@Suite("ContactRules")
@MainActor
struct ContactRulesTests {
    private let karan = FakeContacts.canvasPeople[0]   // Karan Mehta, Site lead, Northside Build
    private let priya = FakeContacts.canvasPeople[3]   // Priya Nair, work then mobile

    // MARK: Names and lines

    @Test func namesAndLines() {
        #expect(karan.fullName == "Karan Mehta")
        #expect(karan.shortName == "Karan")
        #expect(karan.detailLine == "Site lead · Northside Build")
        #expect(karan.company == "Northside Build")
        let nick = ContactCard(identifier: "k", nickname: "Kaz", organisation: "Northside Build")
        #expect(nick.fullName == "Kaz" && nick.ownName == "Kaz", "a nickname before the organisation")
        #expect(ContactCard(identifier: "b", givenName: "Karan", nickname: "Kaz").ownName == "Karan")
        let company = ContactCard(identifier: "c", organisation: "Harbour Physio")
        #expect(company.fullName == "Harbour Physio")
        #expect(company.shortName == "Harbour Physio")
        #expect(company.detailLine == nil, "an organisation that is the name is not repeated")
        let jobOnly = ContactCard(identifier: "j", givenName: "Lee", jobTitle: "Electrician")
        #expect(jobOnly.detailLine == "Electrician")
        #expect(jobOnly.company == nil)
        let emailOnly = ContactCard(identifier: "e", emails: [ContactAddress(label: "home", value: "x@example.com")])
        #expect(emailOnly.fullName == "x@example.com")
        #expect(emailOnly.ownName == nil, "an address is no name of its own")
        let phoneOnly = ContactCard(identifier: "p", phones: [ContactAddress(label: "", value: "+61 400 000 000")])
        #expect(phoneOnly.fullName == "+61 400 000 000")
        #expect(ContactCard(identifier: "n").fullName == "")
        let spaced = ContactCard(identifier: "s", givenName: "  Mei ", familyName: " ")
        #expect(spaced.fullName == "Mei" && spaced.shortName == "Mei")
    }

    @Test func theMobileNumberComesFirst() {
        #expect(priya.preferredPhone?.value == "+61 414 555 321", "mobile wins over an earlier work number")
        let iphone = ContactCard(identifier: "i", phones: [ContactAddress(label: "home", value: "1"),
                                                         ContactAddress(label: "iPhone", value: "2")])
        #expect(iphone.preferredPhone?.value == "2")
        let none = ContactCard(identifier: "h", phones: [ContactAddress(label: "home", value: "1"),
                                                       ContactAddress(label: "work", value: "2")])
        #expect(none.preferredPhone?.value == "1")
        #expect(ContactCard(identifier: "z").preferredPhone == nil)
    }

    // MARK: Who an invite goes to

    @Test func anInviteRecipientTakesTheVoicesNameElseTheGivenName() {
        let fromSpeaker = InviteRecipient.make(card: karan, voiceName: "Karan M")
        #expect(fromSpeaker == InviteRecipient(name: "Karan M", phone: "+61 412 555 018",
                                               email: "karan@northside.build",
                                               contactIdentifier: FakeContacts.ID.karanMehta))
        #expect(InviteRecipient.make(card: karan).name == "Karan")
        #expect(InviteRecipient.make(card: karan, voiceName: "  ").name == "Karan")
        let sam = InviteRecipient.make(card: FakeContacts.canvasPeople[4])
        #expect(sam.phone == nil && sam.email == "sam.carter@example.com")
        #expect(InviteRecipient.make(card: priya).phone == "+61 414 555 321")
    }

    // MARK: What a pick shows first

    @Test func thePickStepFollowsAccess() {
        typealias S = ContactPickStep
        #expect(S.decide(authorization: .notDetermined, usesSystemPicker: true, accessibleMatches: 0) == .askAccess)
        #expect(S.decide(authorization: .notDetermined, usesSystemPicker: false, accessibleMatches: 3) == .askAccess)
        #expect(S.decide(authorization: .denied, usesSystemPicker: true, accessibleMatches: 0) == .denied)
        #expect(S.decide(authorization: .denied, usesSystemPicker: false, accessibleMatches: 0) == .denied)
        #expect(S.decide(authorization: .full, usesSystemPicker: true, accessibleMatches: 0) == .systemPicker)
        #expect(S.decide(authorization: .full, usesSystemPicker: false, accessibleMatches: 0) == .list(offersMore: false))
        #expect(S.decide(authorization: .limited, usesSystemPicker: true, accessibleMatches: 0) == .accessPicker)
        #expect(S.decide(authorization: .limited, usesSystemPicker: true, accessibleMatches: 2) == .list(offersMore: true))
        #expect(S.decide(authorization: .limited, usesSystemPicker: false, accessibleMatches: 0) == .list(offersMore: false))
    }

    @Test func afterApplesAccessPickerOneIsPickedAndSeveralAreChosenFrom() {
        #expect(ContactPickOutcome.afterAccessPicker([]) == .nothing)
        #expect(ContactPickOutcome.afterAccessPicker([karan]) == .picked(karan))
        #expect(ContactPickOutcome.afterAccessPicker([karan, priya]) == .choose([karan, priya]))
    }

    // MARK: The Name sheet's From Contacts…

    @Test func fromContactsFillsTheGivenNameUnlessItIsTaken() {
        let liam = ContactNaming.Voice(id: UUID(), name: "Liam")
        #expect(ContactNaming.fieldName(for: karan, voices: [liam]) == "Karan")
        let otherKaran = ContactNaming.Voice(id: UUID(), name: "karan")
        #expect(ContactNaming.fieldName(for: karan, voices: [liam, otherKaran]) == "Karan Mehta",
                "another saved voice has the given name: the full name keeps them apart")
        let linked = ContactNaming.Voice(id: UUID(), name: "K", contactIdentifier: FakeContacts.ID.karanMehta)
        #expect(ContactNaming.fieldName(for: karan, voices: [otherKaran, linked]) == "K",
                "a voice already linked to the contact is that person")
        let accented = ContactNaming.Voice(id: UUID(), name: "Káran")
        #expect(ContactNaming.fieldName(for: karan, voices: [accented]) == "Karan Mehta")
    }

    @Test func saveLinksOnlyWhileTheFieldHoldsThePickedName() {
        let voice = UUID()
        #expect(ContactNaming.voiceToLink(savedProfileID: voice, fieldName: "Karan", pickedName: "Karan") == voice)
        #expect(ContactNaming.voiceToLink(savedProfileID: voice, fieldName: " karan ", pickedName: "Karan") == voice)
        #expect(ContactNaming.voiceToLink(savedProfileID: nil, fieldName: "Karan", pickedName: "Karan") == nil,
                "Remember off stores no voice")
        #expect(ContactNaming.voiceToLink(savedProfileID: voice, fieldName: "Priya", pickedName: "Karan") == nil,
                "another voice chosen after the pick")
        #expect(ContactNaming.voiceToLink(savedProfileID: voice, fieldName: "", pickedName: "") == nil)
    }

    // MARK: The person page

    @Test func theContactSectionListsPhonesThenEmails() {
        let section = PersonContactSection.make(card: priya, voiceName: "Priya")
        #expect(section.title == "Priya Nair")
        #expect(section.subtitle == "Physiotherapist · Harbour Physio")
        #expect(section.rows.map(\.id) == ["phone.0", "phone.1", "email.0"])
        #expect(section.rows.map(\.value) == ["+61 2 5550 1234", "+61 414 555 321", "priya@harbourphysio.example"])
        #expect(section.rows[1].spoken == "+61 414 555 321, mobile")
        #expect(section.useAsName == "Priya Nair")
        let same = PersonContactSection.make(card: karan, voiceName: "karan mehta")
        #expect(same.useAsName == nil, "no Use as name when it is already the voice's name")
        let empty = PersonContactSection.make(card: ContactCard(identifier: "x"), voiceName: "Sam")
        #expect(empty.title == "Sam" && empty.rows.isEmpty && empty.useAsName == nil)
        let unlabelled = PersonContactSection.Row(kind: .email, index: 0, value: "a@b.c", label: "")
        #expect(unlabelled.spoken == "a@b.c")
    }

    @Test func theSharingSectionFollowsTheInvitation() {
        let id = UUID()
        let items: [(title: String, level: ShareLevel)] = [("Site handover with Karan", .transcript), ("💼 Work", .summary)]
        let waiting = PersonSharingSection.make(personID: id, name: "Karan", status: .invited, items: items)
        #expect(waiting.items == [.init(title: "Site handover with Karan", level: SharingCopy.level(.transcript),
                                        state: "Waiting"),
                                  .init(title: "💼 Work", level: SharingCopy.level(.summary), state: "Waiting")])
        #expect(waiting.action == .sendAgain && waiting.actionTitle == "Send Invite Again…")
        #expect(waiting.line == "Waiting for Karan to accept. After that, Karan is paired and the next share is one tap.")

        let paired = PersonSharingSection.make(personID: id, name: "Karan", status: .accepted, items: items)
        #expect(paired.items.allSatisfy { $0.state == nil })
        #expect(paired.action == nil && paired.actionTitle == nil)
        #expect(paired.line == "Paired. Shares reach Karan straight away.")

        let notSent = PersonSharingSection.make(personID: id, name: "Karan", status: .notInvited, items: items)
        #expect(notSent.action == .invite && notSent.actionTitle == "Invite Karan…")
        #expect(notSent.items.first?.state == "Not sent")
        #expect(notSent.line == SharingCopy.inviteLine("Karan"))

        let paused = PersonSharingSection.make(personID: id, name: "Karan", status: .paused, items: [])
        #expect(paused.action == nil && paused.items.isEmpty)
        #expect(paused.line == "Sharing with Karan is paused. Shares reach Karan once it resumes.")
    }

    @Test func words() {
        #expect(ContactCopy.useAsName("Karan Mehta") == "Use \u{201C}Karan Mehta\u{201D} as the name")
        #expect(ContactCopy.voiceSummary(samples: 5, recordings: 12) == "5 samples · 12 recordings")
        #expect(ContactCopy.voiceSummary(samples: 1, recordings: 1) == "1 sample · 1 recording")
        #expect(ContactCopy.pairedLine("Sam", since: "2 Dec") == "Paired since 2 Dec. Shares reach Sam straight away.")
        #expect(ContactCopy.deniedMessage == "Contacts access is off. You can turn it on in Settings.")
        #expect(ContactCopy.linkedToast("Karan Mehta") == "Linked to Karan Mehta")
    }

    // MARK: The fake's scenarios

    @Test func theFakeScenariosParse() {
        #expect(FakeContactsScenario(nil) == nil)
        #expect(FakeContactsScenario("nope") == nil)
        #expect(FakeContactsScenario(" Canvas ")?.authorization == .full)
        #expect(FakeContactsScenario("canvas-linked")?.linksCanvasVoices == true)
        #expect(FakeContactsScenario("ask")?.authorization == .notDetermined)
        #expect(FakeContactsScenario("limited")?.limitedTo == [FakeContacts.ID.karanMehta])
        #expect(FakeContactsScenario("denied")?.authorization == .denied)
    }
}
