import Foundation

/// Which halves of release 2 a build has (`contact-sharing.md` "What ships when"). Pure, so `swift test` pins both
/// switches; the apps read them through `ContactsOnPersonRelease` and `ContactInvitesRelease`.
///
/// Decided 2026-12-17 by the product owner, on Liam's question whether an existing voice can be linked to a contact and
/// whether naming a new voice offers Apple's Contacts: **Contacts on a person** ships in the next release, on the
/// iPhone only (decision 6: the Mac has no Contacts); **contact invites** (Invite…, the share sheet's "In this
/// recording" and "Add from Contacts…", Messages or Mail, anything that hands out or relies on a w2solutions.ai invite
/// link) were release 2. On 2026-12-17 Liam chose to ship both together ("Include invites too"): invites are on in
/// iPhone Release builds too, with the universal link claimed in the signed entitlements. On 2026-12-18 Liam chose to
/// bring invites to the Mac too ("Add Contacts to Mac sharing"), once the Mac had Contacts (V12).
public enum ContactsRelease {
    /// Contacts on a person: a voice linked to a contact on the person page (the Contact card, read live from
    /// Contacts; Link a Contact…, Use as the name, Unlink Contact), the organisation on People's row, and the Name
    /// sheet's "From Contacts…" (Apple's picker, or iOS's limited access picker; Transcribe's own list on the Mac). On
    /// in every build, Release included, on the iPhone and, from V12 (2026-12-18, Liam: "a way to assign existing voice
    /// profiles to a contact, from mac or iphone"; `contact-sync.md`), the Mac.
    public static func contactsOnPerson(platform: DevicePlatform) -> Bool {
        true
    }

    /// Contact invites (release 2): on in every Release build, on the iPhone (shipped with Contacts, Liam 2026-12-17)
    /// and the Mac (Liam 2026-12-18: the Mac's share sheet offers Add from Contacts… instead of only Apple's iCloud
    /// sharing window). In a Debug build, on except in UI-test runs (`-uiTesting`), which ask for it with
    /// `TRANSCRIBE_CONTACT_INVITES=1`, so the older UI tests that seed only a fake address book keep the shape they
    /// were written for. `platform` is kept so the rule can differ per platform again.
    public static func invites(platform: DevicePlatform, debugBuild: Bool,
                               arguments: [String], environment: [String: String]) -> Bool {
        guard debugBuild else { return true }
        if environment[envInvites] == "1" { return true }
        return !arguments.contains("-uiTesting")
    }

    /// `TRANSCRIBE_CONTACT_INVITES=1`: a Debug UI-test run that tests invites.
    public static let envInvites = "TRANSCRIBE_CONTACT_INVITES"
}
