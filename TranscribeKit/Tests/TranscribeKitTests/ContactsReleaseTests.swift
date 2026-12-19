import Foundation
import Testing
@testable import TranscribeKit

/// What ships when (`ContactsRelease`, `contact-sharing.md` "What ships when"; decided 2026-12-17): Contacts on a
/// person is on in every build, Release included, on the iPhone and, from V12, the Mac (`contact-sync.md`, Liam
/// 2026-12-18); contact invites are on in Release builds too, on the iPhone (Liam, 2026-12-17: release 2 ships whole)
/// and the Mac (Liam, 2026-12-18: Add from Contacts… in the Mac's share sheet). The source checks pin that the apps read the two switches
/// where they should (`InviteLinkTests.bothSignedAppsClaimTheInviteDomain` pins the universal link).
@Suite("ContactsRelease")
struct ContactsReleaseTests {
    private static let invitesOn = [ContactsRelease.envInvites: "1"]
    private static let fakeBook = ["TRANSCRIBE_CONTACTS": "canvas"]

    @Test func contactsOnAPersonAreOnEveryPlatform() {
        #expect(ContactsRelease.contactsOnPerson(platform: .iPhone))
        #expect(ContactsRelease.contactsOnPerson(platform: .iPad))
        #expect(ContactsRelease.contactsOnPerson(platform: .mac), "V12: the Mac links voices to contacts too")
    }

    @Test func invitesAreOnInEveryReleaseBuild() {
        let environments: [[String: String]] = [[:], Self.invitesOn, Self.fakeBook, Self.invitesOn.merging(Self.fakeBook) { a, _ in a }]
        for platform in DevicePlatform.allCases {
            for environment in environments {
                for arguments in [["Transcribe"], ["Transcribe", "-uiTesting"], ["Transcribe", "-useFakeEngine"]] {
                    #expect(ContactsRelease.invites(platform: platform, debugBuild: false,
                                                    arguments: arguments, environment: environment),
                            "\(platform) \(arguments) \(environment)")
                }
            }
        }
    }

    /// The Mac has invites as the iPhone does (2026-12-18), with the same Debug UI-test rule.
    @Test func invitesAreOnTheMacToo() {
        #expect(ContactsRelease.invites(platform: .mac, debugBuild: true, arguments: ["Transcribe"], environment: [:]))
        #expect(ContactsRelease.invites(platform: .mac, debugBuild: true, arguments: ["Transcribe", "-uiTesting"],
                                        environment: Self.invitesOn))
        #expect(!ContactsRelease.invites(platform: .mac, debugBuild: true, arguments: ["Transcribe", "-uiTesting"],
                                         environment: Self.fakeBook))
    }

    /// A Debug iPhone build has invites, except a UI-test run that does not ask for them: one with only a fake address
    /// book sees what a Release build shows (Contacts on a person, no invite).
    @Test func debugIPhoneRunsHaveInvitesUnlessAUITestLeavesThemOut() {
        #expect(ContactsRelease.invites(platform: .iPhone, debugBuild: true, arguments: ["Transcribe"], environment: [:]))
        #expect(ContactsRelease.invites(platform: .iPhone, debugBuild: true, arguments: ["Transcribe", "-useFakeEngine"],
                                        environment: [:]))
        let uiTest = ["Transcribe", "-uiTesting"]
        #expect(!ContactsRelease.invites(platform: .iPhone, debugBuild: true, arguments: uiTest, environment: [:]))
        #expect(!ContactsRelease.invites(platform: .iPhone, debugBuild: true, arguments: uiTest, environment: Self.fakeBook),
                "a fake address book alone is the Release shape")
        #expect(ContactsRelease.invites(platform: .iPhone, debugBuild: true, arguments: uiTest, environment: Self.invitesOn))
        #expect(!ContactsRelease.invites(platform: .iPhone, debugBuild: true, arguments: uiTest,
                                         environment: [ContactsRelease.envInvites: "0"]))
    }

    // MARK: The apps read the switches

    private static func source(_ path: String) throws -> String {
        try String(contentsOf: BackgroundInferenceConfigTests.repoRoot.appendingPathComponent(path), encoding: .utf8)
    }

    /// The body of `static func <name>`: up to whichever comes first of the next member-level `static func` or
    /// `#if DEBUG`.
    private static func function(_ name: String, in text: String) throws -> String {
        let start = try #require(text.range(of: "static func \(name)"))
        let rest = text[start.upperBound...]
        let ends = ["\n    static func ", "\n    #if DEBUG"].compactMap { rest.range(of: $0)?.lowerBound }
        return String(rest[..<(ends.min() ?? rest.endIndex)])
    }

    /// Contacts on a person comes from its own switch, with no Release-only `return nil` left in front of it.
    @Test func compositionGatesContactsOnTheirOwnSwitch() throws {
        let body = try Self.function("contactsAccess(config:", in: Self.source("Apps/Shared/Sources/App/Composition.swift"))
        #expect(body.contains("guard ContactsOnPersonRelease.isOn else { return nil }"))
        #expect(body.contains("return SystemContacts()"))
        #expect(!body.contains("ContactInvitesRelease"), "Contacts must not wait for invites")
        // `SystemContacts()` is reached outside `#if DEBUG`: only the fakes are Debug-only.
        let beforeSystem = try #require(body.range(of: "return SystemContacts()")).lowerBound
        let head = body[..<beforeSystem]
        #expect(head.components(separatedBy: "#if DEBUG").count == head.components(separatedBy: "#endif").count,
                "SystemContacts() must not sit inside #if DEBUG")
    }

    @Test func theAppSwitchesUseThePureRules() throws {
        let text = try Self.source("Apps/Shared/Sources/Sharing/InviteContactView.swift")
        #expect(text.contains("ContactsRelease.contactsOnPerson(platform: DevicePlatform.current)"))
        #expect(text.contains("ContactsRelease.invites(platform: DevicePlatform.current, debugBuild: debugBuild,"))
        #expect(text.contains("#if DEBUG\n        let debugBuild = true\n        #else\n        let debugBuild = false"))
    }

    /// Every invite place checks invites itself, so Contacts alone never shows one.
    @Test func everyInvitePlaceChecksTheInviteSwitch() throws {
        let share = try Self.source("Apps/Shared/Sources/Sharing/ShareSheetView.swift")
        #expect(share.contains("env.contacts != nil && ContactInvitesRelease.isOn"),
                "In this recording and Add from Contacts…")
        let person = try Self.source("Apps/Shared/Sources/People/PersonView.swift")
        #expect(person.contains("if ContactInvitesRelease.isOn, let profile = matches.first, let card = env.contacts?.card(for: profile)"),
                "the person page's invite through Messages or Mail")
        let settings = try Self.source("Apps/Shared/Sources/Sharing/SharingSettingsSection.swift")
        #expect(settings.contains("ContactInvitesRelease.isOn ? InviteLink.url(forShare: url) : nil"),
                "Copy Invite Link hands out the w2solutions.ai form only with invites on")
        #expect(!settings.contains("InviteLink.url(forShare: url) ?? url"))
        #expect(settings.contains("env.contacts != nil && ContactInvitesRelease.isOn"),
                "Settings → Sharing's Add from Contacts… and New Contact…")
    }

    /// Both apps ask for Contacts in every configuration, and both say that only a fingerprint syncs (V12); the iPhone's
    /// says it helps invite people (both have invites since 2026-12-18).
    @Test func theContactsUsageStringsSayWhatSyncsAndMentionInvites() throws {
        let yml = try BackgroundInferenceConfigTests.projectYML()
        let lines = yml.split(separator: "\n").filter { $0.contains("NSContactsUsageDescription:") }
        #expect(lines.count == 2, "the iPhone's and the Mac's info properties, which cover every configuration")
        for line in lines {
            #expect(line.contains("contacts you link to voices"))
            #expect(line.contains("never stored"))
            #expect(line.contains("Only a scrambled fingerprint of each linked contact syncs"))
            #expect(!line.contains("never synced"), "V12: the fingerprint syncs")
        }
        for line in lines {
            #expect(line.contains("helps you invite people to recordings you share"), "invites on both apps")
            #expect(line.contains("adding someone new to Contacts when you ask"), "New Contact… writes to Contacts")
        }
    }

    /// The Mac reads Contacts through the sandbox's address book entitlement, in the signed and the local builds alike.
    @Test func bothMacEntitlementsHaveTheAddressBook() throws {
        for file in ["Apps/Mac/TranscribeMac.entitlements", "Apps/Mac/TranscribeMac.local.entitlements"] {
            let plist = try BackgroundInferenceConfigTests.entitlements(file)
            #expect(plist["com.apple.security.personal-information.addressbook"] as? Bool == true, "\(file)")
        }
    }
}
