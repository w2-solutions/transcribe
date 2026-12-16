import Foundation
import Testing
import TranscribeCore
@testable import TranscribeKit

/// The invite link (`InviteLink`, `contact-sharing.md` "Release 2: the link, the invite page and accepting"):
/// `https://w2solutions.ai/transcribe/invite?t=<base64url of the CKShare URL>`, made for a share and read back by the
/// universal link and Paste Invite Link….
@Suite("InviteLink")
struct InviteLinkTests {
    let share = URL(string: "https://www.icloud.com/share/0fake000001")!
    let token = "aHR0cHM6Ly93d3cuaWNsb3VkLmNvbS9zaGFyZS8wZmFrZTAwMDAwMQ"

    @Test func aShareGetsTheInvitePageWithItsTokenInTheQuery() {
        #expect(InviteLink.url(forShare: share)?.absoluteString == "https://w2solutions.ai/transcribe/invite?t=\(token)")
    }

    @Test func onlyICloudShareLinksGetAnInviteLink() {
        for text in ["https://www.icloud.com/photos/0abc", "http://www.icloud.com/share/0abc",
                     "https://icloud.com/share/0abc", "https://www.icloud.com/share/", "https://example.com/share/0abc",
                     "https://user@www.icloud.com/share/0abc", "https://www.icloud.com:8443/share/0abc"] {
            #expect(InviteLink.url(forShare: URL(string: text)!) == nil, "\(text)")
        }
    }

    @Test func theLinkReadsBackToItsShare() {
        for text in ["https://www.icloud.com/share/0fake000001",
                     "https://www.icloud.com/share/0abcDEF#Transcribe_recordings",
                     // base64url's own characters: "-" and "_" (the standard alphabet's "+" and "/").
                     "https://www.icloud.com/share/0Zz~~", "https://www.icloud.com/share/0_~_"] {
            let original = URL(string: text)!
            let link = InviteLink.url(forShare: original)
            #expect(link != nil, "\(text)")
            if let link {
                #expect(!link.absoluteString.contains("+") && !link.absoluteString.contains("/share"), "\(link)")
                #expect(!link.absoluteString.hasSuffix("="), "no padding: \(link)")
                #expect(InviteLink.shareURL(from: link) == original, "\(text)")
            }
        }
    }

    @Test func theTokenMayBeInTheFragmentOrPadded() {
        for text in ["https://w2solutions.ai/transcribe/invite#\(token)",
                     "https://w2solutions.ai/transcribe/invite#t=\(token)",
                     "https://w2solutions.ai/transcribe/invite/?t=\(token)",
                     "https://W2Solutions.ai/transcribe/invite?t=\(token)",
                     "https://w2solutions.ai/transcribe/invite?utm=x&t=\(token)",
                     // Padded to a multiple of four, as a standard encoder would leave it.
                     "https://w2solutions.ai/transcribe/invite?t=\(token)=="] {
            #expect(InviteLink.shareURL(from: URL(string: text)!) == share, "\(text)")
        }
    }

    @Test func otherURLsAndBadTokensReadAsNoShare() {
        let notInvitePages = [
            "http://w2solutions.ai/transcribe/invite?t=\(token)",
            "https://evil.example/transcribe/invite?t=\(token)",
            "https://w2solutions.ai.evil.example/transcribe/invite?t=\(token)",
            "https://www.w2solutions.ai/transcribe/invite?t=\(token)",
            "https://w2solutions.ai/transcribe?t=\(token)",
            "https://w2solutions.ai/transcribe/invites?t=\(token)",
            "https://w2solutions.ai:8443/transcribe/invite?t=\(token)",
        ]
        for text in notInvitePages {
            let url = URL(string: text)!
            #expect(!InviteLink.isInvitePage(url), "\(text)")
            #expect(InviteLink.shareURL(from: url) == nil, "\(text)")
        }
        // The invite page, but no share in it: the apps say "That isn't a Transcribe invitation link."
        let badTokens = [
            "https://w2solutions.ai/transcribe/invite",
            "https://w2solutions.ai/transcribe/invite?t=",
            "https://w2solutions.ai/transcribe/invite?t=bm90LWEtbGluaw",                         // "not-a-link"
            "https://w2solutions.ai/transcribe/invite?t=aHR0cHM6Ly93d3cuaWNsb3VkLmNvbS9waG90b3MvMGFiYw", // a photo link
            "https://w2solutions.ai/transcribe/invite?t=%25%25%25",
            "https://w2solutions.ai/transcribe/invite?t=a",                                     // one char: no byte
            "https://w2solutions.ai/transcribe/invite?t=" + String(repeating: "A", count: 4096),
        ]
        for text in badTokens {
            let url = URL(string: text)!
            #expect(InviteLink.isInvitePage(url), "\(text)")
            #expect(InviteLink.shareURL(from: url) == nil, "\(text)")
        }
    }

    @Test func pastedTextFindsTheInviteLink() {
        let link = "https://w2solutions.ai/transcribe/invite?t=\(token)"
        for text in ["Liam shared “Site handover” with you in Transcribe: \(link)", "\(link).", "(\(link))",
                     "<\(link)>", "\u{201C}\(link)\u{201D}", " \n\(link)\n"] {
            #expect(InviteLink.link(in: text)?.absoluteString == link, "\(text)")
            // Paste Invite Link… and the universal link both read the share out of it.
            #expect(ShareInvitation.link(in: text) == share, "\(text)")
        }
        // The plain iCloud form still works, and an invite link with no share in it is no link.
        #expect(ShareInvitation.link(in: "Join me: https://www.icloud.com/share/0fake000001.") == share)
        #expect(ShareInvitation.link(in: "https://w2solutions.ai/transcribe/invite?t=bm90LWEtbGluaw") == nil)
        #expect(InviteLink.link(in: "see you at 3") == nil)
    }

    /// `TRANSCRIBE_INVITE_LINK` (pending | notAnInvite) is read only in UI-test runs.
    @Test func theUITestHookIsForUITestsOnly() {
        #expect(LaunchConfig.envInviteLink == "TRANSCRIBE_INVITE_LINK")
        for link in FakeInviteLink.allCases {
            let env = [LaunchConfig.envInviteLink: " \(link.rawValue) "]
            #expect(LaunchConfig(arguments: ["-uiTesting"], environment: env).inviteLink == link)
            #expect(LaunchConfig(arguments: ["-useFakeEngine"], environment: env).inviteLink == nil)
            #expect(LaunchConfig(arguments: [], environment: env).inviteLink == nil)
        }
        #expect(LaunchConfig(arguments: ["-uiTesting"], environment: [LaunchConfig.envInviteLink: "yes"]).inviteLink == nil)
    }

    /// Both apps' signed entitlements claim the invite page's domain for universal links; the no-team files never do
    /// (macOS refuses to launch a locally signed app that claims a restricted entitlement, as with iCloud).
    @Test func theSignedAppsClaimTheDomainAndTheLocalBuildsDoNot() throws {
        let key = "com.apple.developer.associated-domains"
        for file in ["Apps/iPhone/Transcribe.entitlements", "Apps/Mac/TranscribeMac.entitlements"] {
            let value = try BackgroundInferenceConfigTests.entitlements(file)[key] as? [String]
            #expect(value == ["applinks:" + InviteLink.host], "\(file)")
        }
        for file in ["Apps/iPhone/Transcribe.local.entitlements", "Apps/Mac/TranscribeMac.local.entitlements"] {
            #expect(try BackgroundInferenceConfigTests.entitlements(file)[key] == nil, "\(file)")
        }
    }
}
