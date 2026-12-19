import Foundation
import Testing
import TranscribeCore
@testable import TranscribeFakes
@testable import TranscribeKit

/// New Contact… (Settings → Sharing and the share sheet, 2026-12-19; `contact-sharing-new.md`): the form's rules, and
/// saving through `ContactBook` to the fake Contacts, which then reads the new contact like any other.
@Suite("NewContactDraft")
@MainActor
struct NewContactDraftTests {
    @Test func aNameAndOneAddressAreEnough() {
        #expect(NewContactDraft(givenName: "Karan", phone: "+61 412 555 018").canSave)
        #expect(NewContactDraft(familyName: "Mehta", email: "karan@northside.build").canSave)
        #expect(NewContactDraft(givenName: " ", phone: "0412555018").problem == .noName)
        #expect(NewContactDraft(givenName: "Karan", organisation: "Northside Build").problem == .noAddress,
                "a company is no way to send an invite")
        #expect(NewContactDraft().problem == .noName, "the name is asked first")
    }

    @Test func numbersAndEmailsAreChecked() {
        for good in ["+61 412 555 018", "(02) 5550-1234", "0412555018"] {
            #expect(NewContactDraft.isPhone(good), "\(good)")
        }
        for bad in ["12345", "call me", "0412 555 01x"] {
            #expect(!NewContactDraft.isPhone(bad), "\(bad)")
        }
        for good in ["karan@northside.build", "a.b@c.co"] {
            #expect(NewContactDraft.isEmail(good), "\(good)")
        }
        for bad in ["karan", "@northside.build", "karan@northside", "karan@.build", "karan@build.", "a b@c.co",
                    "a@b@c.co"] {
            #expect(!NewContactDraft.isEmail(bad), "\(bad)")
        }
        #expect(NewContactDraft(givenName: "K", phone: "123").problem == .badPhone)
        #expect(NewContactDraft(givenName: "K", phone: "0412555018", email: "nope").problem == .badEmail)
    }

    @Test func theCardIsTrimmedAndLabelled() {
        let card = NewContactDraft(givenName: " Karan ", familyName: "Mehta", organisation: "Northside Build ",
                                   phone: " +61 412 555 018", email: "karan@northside.build ").card(identifier: "x")
        #expect(card.fullName == "Karan Mehta")
        #expect(card.organisation == "Northside Build")
        #expect(card.phones == [ContactAddress(label: "mobile", value: "+61 412 555 018")])
        #expect(card.emails == [ContactAddress(label: "work", value: "karan@northside.build")])
        let home = NewContactDraft(givenName: "Sam", email: "sam@example.com").card(identifier: "y")
        #expect(home.emails.first?.label == "home", "no company: a home address")
        #expect(home.phones.isEmpty)
    }

    @Test func everyProblemHasWords() {
        for problem in [NewContactDraft.Problem.noName, .noAddress, .badPhone, .badEmail] {
            #expect(!NewContactCopy.message(problem).isEmpty)
        }
    }

    @Test func savingAddsTheContactAndInviteReadsIt() async throws {
        let h = try WP3Harness()
        defer { h.cleanup() }
        let contacts = FakeContacts()
        let book = ContactBook(access: contacts, store: h.store)
        let before = book.revision
        let card = try await book.createContact(NewContactDraft(givenName: "Lee", familyName: "Wong",
                                                                organisation: "Harbour Physio",
                                                                phone: "+61 416 555 777"))
        #expect(book.revision > before, "views read Contacts again")
        #expect(book.card(identifier: card.identifier)?.fullName == "Lee Wong")
        #expect(book.contacts(matching: "Lee").map(\.identifier) == [card.identifier])
        let recipient = InviteRecipient.make(card: card)
        #expect(recipient.name == "Lee")
        #expect(recipient.phone == "+61 416 555 777")
        #expect(recipient.contactIdentifier == card.identifier)
    }

    @Test func neverAskedAsksFirstAndLimitedAccessCanReadWhatItMade() async throws {
        let h = try WP3Harness()
        defer { h.cleanup() }
        let asking = FakeContacts(authorization: .notDetermined, grantOnRequest: .limited)
        let book = ContactBook(access: asking, store: h.store)
        let card = try await book.createContact(NewContactDraft(givenName: "Lee", email: "lee@example.com"))
        #expect(asking.requests == 1)
        #expect(book.card(identifier: card.identifier) != nil, "a contact the app made joins a limited grant")
    }

    @Test func deniedSavesNothing() async throws {
        let h = try WP3Harness()
        defer { h.cleanup() }
        let denied = FakeContacts(authorization: .denied)
        let book = ContactBook(access: denied, store: h.store)
        await #expect(throws: NewContactError.accessDenied) {
            _ = try await book.createContact(NewContactDraft(givenName: "Lee", email: "lee@example.com"))
        }
        #expect(denied.created == 0)
    }
}
