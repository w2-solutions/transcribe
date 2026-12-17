import Foundation
import Testing
@testable import TranscribeKit

/// What ships when (`ContactsRelease`, `contact-sharing.md` "What ships when"; decided 2026-12-17): Contacts on a
/// person is on in every iPhone build, Release included; contact invites are on in iPhone Release builds too (Liam,
/// 2026-12-17: release 2 ships whole) and never on the Mac. The source checks pin that the apps read the two switches
/// where they should (`InviteLinkTests.theSignedIPhoneAppClaimsTheInviteDomain` pins the universal link).
@Suite("ContactsRelease")
struct ContactsReleaseTests {
    private static let invitesOn = [ContactsRelease.envInvites: "1"]
    private static let fakeBook = ["TRANSCRIBE_CONTACTS": "canvas"]

    @Test func contactsOnAPersonAreOnTheIPhoneOnly() {
        #expect(ContactsRelease.contactsOnPerson(platform: .iPhone))
        #expect(ContactsRelease.contactsOnPerson(platform: .iPad))
        #expect(!ContactsRelease.contactsOnPerson(platform: .mac), "decision 6: the Mac has no Contacts")
    }

    @Test func invitesAreOnInEveryIPhoneReleaseBuild() {
        let environments: [[String: String]] = [[:], Self.invitesOn, Self.fakeBook, Self.invitesOn.merging(Self.fakeBook) { a, _ in a }]
        for platform in DevicePlatform.allCases {
            for environment in environments {
                for arguments in [["Transcribe"], ["Transcribe", "-uiTesting"], ["Transcribe", "-useFakeEngine"]] {
                    #expect(ContactsRelease.invites(platform: platform, debugBuild: false,
                                                    arguments: arguments, environment: environment) == (platform != .mac),
                            "\(platform) \(arguments) \(environment)")
                }
            }
        }
    }

    @Test func invitesAreNeverOnTheMac() {
        #expect(!ContactsRelease.invites(platform: .mac, debugBuild: true, arguments: ["Transcribe"], environment: [:]))
        #expect(!ContactsRelease.invites(platform: .mac, debugBuild: true, arguments: ["Transcribe", "-uiTesting"],
                                         environment: Self.invitesOn))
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
    }

    /// The iPhone asks for Contacts in every configuration and says it helps invite people (release 2 ships whole), and
    /// the Mac never asks.
    @Test func theContactsUsageStringIsTheIPhonesAndMentionsInvites() throws {
        let yml = try BackgroundInferenceConfigTests.projectYML()
        let lines = yml.split(separator: "\n").filter { $0.contains("NSContactsUsageDescription:") }
        #expect(lines.count == 1, "the iPhone target's info properties only, which cover every configuration")
        let line = try #require(lines.first)
        #expect(line.contains("contacts you link to voices"))
        #expect(line.contains("never synced"))
        #expect(line.contains("helps you invite people to recordings you share"), "invites ship with release 2")
    }
}
