import Foundation

/// Which halves of release 2 a build has (`contact-sharing.md` "What ships when"). Pure, so `swift test` pins both
/// switches; the apps read them through `ContactsOnPersonRelease` and `ContactInvitesRelease`.
///
/// Decided 2026-12-17 by the product owner, on Liam's question whether an existing voice can be linked to a contact and
/// whether naming a new voice offers Apple's Contacts: **Contacts on a person** ships in the next release, on the
/// iPhone only (decision 6: the Mac has no Contacts); **contact invites** (Invite…, the share sheet's "In this
/// recording" and "Add from Contacts…", Messages or Mail, anything that hands out or relies on a w2solutions.ai invite
/// link) stay release 2, off in every Release build.
public enum ContactsRelease {
    /// Contacts on a person: a voice linked to a contact on the person page (the Contact card, read live from
    /// Contacts; Link a Contact…, Use as the name, Unlink Contact), the organisation on People's row, and the Name
    /// sheet's "From Contacts…" (Apple's picker, or iOS's limited access picker). On in every iPhone build, Release
    /// included; never on the Mac.
    public static func contactsOnPerson(platform: DevicePlatform) -> Bool {
        platform != .mac
    }

    /// Contact invites (release 2): off in every Release build and on the Mac. In a Debug iPhone build, on except in
    /// UI-test runs (`-uiTesting`), which ask for it with `TRANSCRIBE_CONTACT_INVITES=1`; so a UI test with a fake
    /// address book (`TRANSCRIBE_CONTACTS`) and no `TRANSCRIBE_CONTACT_INVITES` sees exactly what a Release build
    /// shows: Contacts on a person, and no invite.
    public static func invites(platform: DevicePlatform, debugBuild: Bool,
                               arguments: [String], environment: [String: String]) -> Bool {
        guard platform != .mac, debugBuild else { return false }
        if environment[envInvites] == "1" { return true }
        return !arguments.contains("-uiTesting")
    }

    /// `TRANSCRIBE_CONTACT_INVITES=1`: a Debug UI-test run that tests invites.
    public static let envInvites = "TRANSCRIBE_CONTACT_INVITES"
}
