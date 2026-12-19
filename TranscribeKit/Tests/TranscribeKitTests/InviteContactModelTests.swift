import Foundation
import Testing
@testable import TranscribeKit

/// The Invite screen's rules (`InviteContactModel`, board SH-iPhone-Invite, `contact-sharing-invite.md`): the
/// addresses and the first choice, the words, Apple not finding someone, what Send asks the coordinator for, and what
/// follows each outcome.
@Suite("InviteContactModel")
struct InviteContactModelTests {
    let recording = UUID(uuidString: "00000000-0000-0000-0000-0000000000A1")!
    let voiceID = UUID(uuidString: "00000000-0000-0000-0000-0000000000B1")!
    let person = UUID(uuidString: "00000000-0000-0000-0000-0000000000C1")!
    let link = URL(string: "https://w2solutions.ai/transcribe/invite#abc")!

    func karan(voice: Bool = true, options: [InviteAddressOption]? = nil, sender: String = "Liam") -> InviteContactModel {
        InviteContactModel(
            contactName: "Karan Mehta", contactSubtitle: "Site lead · Northside Build", contactIdentifier: "c-karan",
            voice: voice ? InviteVoice(id: voiceID, name: "Karan", slot: 0, recordings: 12) : nil,
            options: options ?? [
                InviteAddressOption(address: .email("karan@northside.build"), label: "work"),
                InviteAddressOption(address: .phone("+61 412 555 018"), label: "mobile"),
            ],
            level: .transcript, senderName: sender, target: .recording(recording), targetTitle: "Site handover with Karan")
    }

    @Test func theBoardsWords() {
        let m = karan()
        #expect(m.title == "Invite Karan")
        #expect(m.initial == "K")
        #expect(m.voiceLine == "Same person as the speaker Karan · 12 recordings")
        #expect(m.options.map(\.address.display) == ["+61 412 555 018", "karan@northside.build"], "phones first")
        #expect(m.options.map { m.line(for: $0) } == ["mobile · Messages", "work · Mail"])
        #expect(m.selected?.address == .phone("+61 412 555 018"), "the first mobile number is chosen first")
        #expect(m.channel == .messages)
        #expect(m.buttonTitle == "Send Invite in Messages")
        #expect(SharingCopy.inviteTheyGet(m.personLabel) == "Karan gets")
        #expect(SharingCopy.yourNameAs(m.personLabel) == "Your name as Karan sees it")
        #expect(InviteContactModel(contactName: "Karan Mehta", voice: InviteVoice(id: voiceID, name: "Karan", slot: 0,
                                                                                   recordings: 1),
                                   options: [], senderName: "Liam", target: nil, targetTitle: nil)
            .voiceLine == "Same person as the speaker Karan · 1 recording")
    }

    @Test func theLabelIsTheVoiceElseTheGivenName() {
        #expect(karan().personLabel == "Karan")
        #expect(karan(voice: false).personLabel == "Karan", "the first word of the name")
        let given = InviteContactModel(contactName: "Mehta Karan", givenName: "Karan", options: [], senderName: "Liam",
                                       target: nil, targetTitle: nil)
        #expect(given.personLabel == "Karan")
        #expect(karan(voice: false).voiceLine == nil)
    }

    /// Liam, 2026-12-19: "i shouldn't be asked to type their name if i am selecting them from my contacts list".
    @Test func aNamedContactNeedsNoTypedName() throws {
        var m = karan(voice: false)
        #expect(!m.asksForTheirName)
        #expect(m.savedName == "Karan Mehta", "the contact's whole name is saved")
        #expect(m.isSendEnabled)
        m.setTypedName("Someone")
        #expect(m.typedName.isEmpty)
        #expect(m.request()?.label == "Karan Mehta")
        #expect(karan().savedName == "Karan", "a voice keeps its own name")
        let company = InviteContactModel(contactName: "Harbour Physio", givenName: "Harbour Physio",
                                         options: [], senderName: "Liam", target: nil, targetTitle: nil)
        #expect(company.personLabel == "Harbour Physio" && !company.asksForTheirName)
    }

    @Test func aContactWithNoNameGoesByItsAddressAndMayBeNamed() {
        let options = [InviteAddressOption(address: .phone("+61 412 555 018"), label: "mobile"),
                       InviteAddressOption(address: .email("k@n.build"), label: "work")]
        var m = InviteContactModel(contactName: " ", options: options, senderName: "Liam", target: nil, targetTitle: nil)
        #expect(m.asksForTheirName)
        #expect(m.savedName == "+61 412 555 018")
        #expect(m.isSendEnabled, "the address is enough")
        m.select(options[1].id)
        #expect(m.savedName == "k@n.build", "the chosen address")
        m.setTypedName("Karan")
        #expect(m.savedName == "Karan" && m.title == "Invite Karan")
        let empty = InviteContactModel(contactName: "", options: [], senderName: "Liam", target: nil, targetTitle: nil)
        #expect(empty.asksForTheirName && !empty.isSendEnabled)
    }

    @Test func theFirstChoiceIsAMobileElseAnEmailElseAPhone() {
        let home = InviteAddressOption(address: .phone("02 9555 0101"), label: "home")
        let work = InviteAddressOption(address: .email("k@n.build"), label: "work")
        let mobile = InviteAddressOption(address: .phone("0412 555 018"), label: "iPhone")
        #expect(karan(options: [home, work, mobile]).selected == mobile)
        #expect(karan(options: [home, work]).selected == work)
        #expect(karan(options: [home]).selected == home)
        #expect(karan(options: []).selected == nil)
        #expect(!karan(options: []).isSendEnabled)
    }

    @Test func addressesAreListedOnceAndUnusableOnesDropped() {
        let m = InviteContactModel.make(
            recipient: InviteRecipient(name: "Karan Mehta", phone: "+61412555018", email: "Karan@Northside.build",
                                       contactIdentifier: "c-karan"),
            more: [InviteAddressOption(address: .phone("+61 412 555 018"), label: "mobile"),
                   InviteAddressOption(address: .email("karan@northside.build"), label: "work"),
                   InviteAddressOption(address: .email("not-an-address"), label: "other")],
            level: nil, senderName: nil, target: .recording(recording), targetTitle: "Site handover with Karan")
        #expect(m.options.count == 2)
        #expect(m.options.map(\.label) == ["mobile", "work"], "a later duplicate's label fills a missing one")
        #expect(m.level == .transcript, "Transcript by default")
        #expect(m.contactIdentifier == "c-karan")
        #expect(!m.isSendEnabled, "no sender name yet")
    }

    @Test func choosingAnEmailSendsInMail() {
        var m = karan()
        m.select(m.options[1].id)
        #expect(m.channel == .mail)
        #expect(m.buttonTitle == "Send Invite in Mail")
    }

    @Test func sendAsksForTheChosenAddressAndLocks() throws {
        var m = karan()
        m.setLevel(.audio)
        let asked = m.request()
        let request = try #require(asked)
        #expect(request == ContactInvite(personID: nil, label: "Karan", senderName: "Liam", voiceProfileID: voiceID,
                                         contactIdentifier: "c-karan", target: .recording(recording), level: .audio,
                                         address: .phone("+61 412 555 018")))
        #expect(m.phase == .sending)
        #expect(!m.isSendEnabled)
        let twice = m.request()
        #expect(twice == nil, "never twice at once")
        m.select(m.options[1].id)
        #expect(m.selected?.address == .phone("+61 412 555 018"), "nothing changes while sending")
    }

    @Test func aSenderNameIsNeeded() {
        #expect(!karan(sender: "  ").isSendEnabled)
        #expect(!karan(sender: String(repeating: "x", count: 41)).isSendEnabled)
        #expect(karan(sender: " Liam ").isSendEnabled)
    }

    @Test func appleNotFindingAnAddressKeepsTheScreenAndSaysSo() throws {
        var m = karan()
        _ = m.request()
        let first = m.handle(.noAppleAccount)
        #expect(first == .stay)
        let phone = m.options[0]
        #expect(m.isNotFound(phone))
        #expect(m.line(for: phone) == "No Apple Account found for +61 412 555 018.")
        #expect(m.notFoundHint == "Try another of Karan’s addresses, or ask Karan which one their Apple Account uses.")
        #expect(!m.isSendEnabled, "not the same address again")
        m.select(m.options[1].id)
        #expect(m.isSendEnabled, "another address stays selectable")
        _ = m.request()
        let second = m.handle(.noAppleAccount)
        #expect(second == .stay)
        #expect(m.allNotFound)
        #expect(m.notFoundHint == "Apple can't find an Apple Account for any of Karan’s addresses. Ask Karan which one to use, then add it to the contact.")
    }

    @Test func anInviteComposesThenTheSendCloses() throws {
        var m = karan()
        _ = m.request()
        let step = m.handle(.invited(personID: person, link: link))
        #expect(step == .compose(link: link))
        #expect(m.personID == person)
        #expect(m.phase == .editing)
        #expect(m.composerFinished(sent: false) == .stay)
        #expect(m.composerFinished(sent: true) == .done(toast: "Invite sent to Karan."))
        // Sending again reuses the person.
        let again = m.request()
        #expect(again?.personID == person)
        #expect(m.copiedToast == "Invite link copied. It opens only for Karan.")
    }

    @Test func someoneAlreadyPairedCloses() {
        var m = karan()
        _ = m.request()
        let step = m.handle(.alreadyPaired(personID: person))
        #expect(step == .done(toast: "Karan has already accepted. Shares reach Karan straight away."))
    }

    @Test func failuresSayWhy() {
        var m = karan()
        _ = m.request()
        m.failed(ShareTransportError.networkUnavailable)
        #expect(m.errorLine == "You're offline. Try again when you're connected.")
        #expect(m.isSendEnabled, "Send again")
        m.failed(ShareTransportError.noAccount)
        #expect(m.errorLine == SharingCopy.syncNeeded)
        m.failed(ShareTransportError.permissionFailure)
        #expect(m.errorLine == "Couldn't invite Karan. Try again.")
        m.select(m.options[1].id)
        #expect(m.errorLine == nil)
    }

    @Test func theMessageAndSubject() {
        let m = karan()
        #expect(m.messageBody(link: link)
            == "Liam shared “Site handover with Karan” with you in Transcribe: https://w2solutions.ai/transcribe/invite#abc")
        #expect(m.mailSubject == "Liam shared a recording with you")
        let tag = InviteContactModel(contactName: "Karan Mehta", options: [], senderName: "Liam",
                                     target: .tag(recording), targetTitle: "Work")
        #expect(tag.mailSubject == "Liam shared recordings with you")
        #expect(tag.messageBody(link: link) == "Liam shared “Work” with you in Transcribe: https://w2solutions.ai/transcribe/invite#abc")
        let none = InviteContactModel(contactName: "Karan Mehta", options: [], senderName: "Liam", target: nil,
                                      targetTitle: nil)
        #expect(none.messageBody(link: link) == "Liam shares recordings with you in Transcribe: https://w2solutions.ai/transcribe/invite#abc")
    }

    @Test func syncOffDisablesEverything() {
        var m = karan()
        m.canEdit = false
        #expect(!m.isSendEnabled)
        m.setLevel(.audio)
        #expect(m.level == .transcript)
    }
}
