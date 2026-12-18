import Foundation
import Testing
@testable import TranscribeFakes
@testable import TranscribeKit

/// A contact's fingerprints (schema V12, `contact-sync.md`): what makes the same person on two devices match, what
/// never does, and how a synced list is read.
@Suite("ContactKeys")
@MainActor
struct ContactKeysTests {
    private func card(_ id: String = "c", given: String = "", family: String = "", org: String = "",
                      phones: [String] = [], emails: [String] = []) -> ContactCard {
        ContactCard(identifier: id, givenName: given, familyName: family, organisation: org,
                    phones: phones.map { ContactAddress(label: "", value: $0) },
                    emails: emails.map { ContactAddress(label: "", value: $0) })
    }

    @Test func emailsMatchWhateverTheirCaseAndSpaces() {
        let a = ContactKeys.make(card(emails: ["Karan@Northside.build"]))
        let b = ContactKeys.make(card(emails: ["  karan@northside.build "]))
        #expect(a == b && a.count == 1)
        #expect(a[0].hasPrefix("e:"))
    }

    @Test func phoneNumbersMatchAcrossFormatsAndPrefixes() {
        let international = ContactKeys.make(card(phones: ["+61 412 555 018"]))
        #expect(ContactKeys.make(card(phones: ["0412 555 018"])) == international)
        #expect(ContactKeys.make(card(phones: ["(04) 1255-5018"])) == international)
        #expect(ContactKeys.make(card(phones: ["+61 413 555 207"])) != international, "another number")
        #expect(ContactKeys.make(card(phones: ["000"])).isEmpty, "too short to tell anyone apart")
        #expect(international.allSatisfy { $0.hasPrefix("p:") })
    }

    @Test func theNameIsAKeyBesideEmailsAndPhones() {
        let named = ContactKeys.make(card(given: "José", family: "García"))
        #expect(named.count == 1 && named[0].hasPrefix("n:"))
        #expect(ContactKeys.make(card(given: "jose", family: "  garcia ")) == named, "case, accents and spaces aside")
        let withPhone = ContactKeys.make(card(given: "José", family: "García", phones: ["0412 555 018"]))
        #expect(withPhone.count == 2 && withPhone.contains(named[0]))
        #expect(ContactKeys.make(card(org: "Harbour Physio")).count == 1, "an organisation stands in for a name")
        #expect(ContactKeys.make(card()).isEmpty)
    }

    /// Two people who share only a name are never matched when the link had a number or email; the name keeps a link
    /// whose number was edited, and finds a contact that never had a number.
    @Test func aNameAloneFindsOnlyWhenTheLinkHadNoNumberOrEmail() {
        let karan = card("k", given: "Karan", family: "Mehta", phones: ["0412 555 018"])
        let keys = ContactKeys.make(karan)
        let namesake = card("other", given: "Karan", family: "Mehta", phones: ["0499 000 111"])
        #expect(ContactKeys.score(namesake, keys: keys) == 1, "the name is shared")
        #expect(!ContactKeys.canFind(namesake, keys: keys))
        #expect(ContactKeys.bestMatch(in: [namesake], keys: keys) == nil)
        #expect(ContactKeys.score(card("k", given: "Karan", family: "Mehta", phones: ["0400 111 222"]), keys: keys) > 0,
                "an edited number still keeps the link")

        let nameOnly = ContactKeys.make(card(given: "Dana", family: "White"))
        #expect(ContactKeys.bestMatch(in: [card("d", given: "Dana", family: "White", emails: ["d@w.io"])], keys: nameOnly)?
            .identifier == "d")
    }

    @Test func keysAreSortedUniqueAndHoldNoReadableDetail() {
        let karan = FakeContacts.canvasPeople[0]   // Karan Mehta: one mobile, one email, a name
        let keys = ContactKeys.make(karan)
        #expect(keys.count == 3 && keys == keys.sorted())
        #expect(ContactKeys.make(card(emails: ["a@b.c", "A@B.C"])).count == 1)
        for key in keys {
            #expect(ContactKeys.isKey(key))
            #expect(!key.contains("karan") && !key.contains("mehta") && !key.contains("412555018") && !key.contains("northside"))
        }
    }

    @Test func theBestMatchSharesTheMostKeysThenGoesByName() {
        let keys = ContactKeys.make(card(phones: ["0412 555 018"], emails: ["karan@northside.build"]))
        let both = card("both", given: "Karan", family: "Mehta", phones: ["+61412555018"], emails: ["karan@northside.build"])
        let phoneOnly = card("phone", given: "Aaron", phones: ["0412555018"])
        let nobody = card("nobody", given: "Dana", emails: ["dana@example.com"])
        #expect(ContactKeys.score(both, keys: keys) == 2 && ContactKeys.score(phoneOnly, keys: keys) == 1)
        #expect(ContactKeys.score(nobody, keys: keys) == 0)
        #expect(ContactKeys.bestMatch(in: [phoneOnly, nobody, both], keys: keys)?.identifier == "both")
        #expect(ContactKeys.bestMatch(in: [nobody], keys: keys) == nil)
        #expect(ContactKeys.bestMatch(in: [both], keys: []) == nil)
        // A tie goes by name, then by identifier, so every device and run picks the same one.
        let zed = card("z", given: "Zed", phones: ["0412555018"]), amy = card("a", given: "Amy", phones: ["0412555018"])
        #expect(ContactKeys.bestMatch(in: [zed, amy], keys: keys)?.identifier == "a")
    }

    @Test func aSyncedListDropsTheUnlinkMarkerAndJunk() {
        let keys = ContactKeys.make(FakeContacts.canvasPeople[0])
        #expect(ContactKeys.normalised([SyncSchema.noTagsMarker]) == [])
        #expect(ContactKeys.normalised(keys.reversed() + keys + ["karan@northside.build", "x:" + String(repeating: "a", count: 32)])
                == keys)
    }
}
