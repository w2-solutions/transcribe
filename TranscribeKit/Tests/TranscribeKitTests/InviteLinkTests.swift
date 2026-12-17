import Foundation
import Testing
import TranscribeCore
@testable import TranscribeKit

/// The invite link (`InviteLink`, `contact-sharing.md` "Release 2: the link, the invite page and accepting"):
/// `https://w2solutions.ai/transcribe/invite#<base64url of the CKShare URL>`, made for a share and read back by the
/// universal link and Paste Invite Link….
@Suite("InviteLink")
struct InviteLinkTests {
    let share = URL(string: "https://www.icloud.com/share/0fake000001")!
    let token = "aHR0cHM6Ly93d3cuaWNsb3VkLmNvbS9zaGFyZS8wZmFrZTAwMDAwMQ"

    @Test func aShareGetsTheInvitePageWithItsTokenInTheFragment() {
        #expect(InviteLink.url(forShare: share)?.absoluteString == "https://w2solutions.ai/transcribe/invite#\(token)")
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

    /// Release 1 (0.10.0) ships without universal links: the App IDs have no Associated Domains capability yet, and a
    /// signed build that claims it fails provisioning. Release 2 adds `applinks:w2solutions.ai` back to both signed files
    /// (`contact-sharing-invite.md`) and turns this test round; the no-team files never claim it (macOS refuses to
    /// launch a locally signed app that claims a restricted entitlement, as with iCloud).
    /// Release 2 (Liam, 2026-12-17): the signed iPhone app claims exactly `applinks:w2solutions.ai`. The Mac's signed
    /// file does not yet: its Developer ID profile, made by cloud signing, lacks Associated Domains (0.11.0's first
    /// release run failed on it), so the Mac claims the link once that profile is regenerated. The no-team files never
    /// do (a locally signed app that claims it does not launch).
    @Test func theSignedIPhoneAppClaimsTheInviteDomain() throws {
        let key = "com.apple.developer.associated-domains"
        let domains = try BackgroundInferenceConfigTests.entitlements("Apps/iPhone/Transcribe.entitlements")[key] as? [String]
        #expect(domains == ["applinks:w2solutions.ai"])
        for file in ["Apps/Mac/TranscribeMac.entitlements",
                     "Apps/iPhone/Transcribe.local.entitlements", "Apps/Mac/TranscribeMac.local.entitlements"] {
            #expect(try BackgroundInferenceConfigTests.entitlements(file)[key] == nil, "\(file)")
        }
    }
}


/// The invite link (`InviteLink`, `contact-sharing-invite.md`): `https://w2solutions.ai/transcribe/invite#<token>`, the
/// token the share's iCloud link in base64url with no padding. Only iCloud share links are ever encoded or decoded.
@Suite("InviteLink tokens")
struct InviteLinkTokenTests {
    let share = URL(string: "https://www.icloud.com/share/0abcDEF123_-xyz#Transcribe_recordings")!

    @Test func aShareLinkRoundTrips() throws {
        let link = try #require(InviteLink.make(shareURL: share))
        #expect(link.absoluteString.hasPrefix("https://w2solutions.ai/transcribe/invite#"))
        #expect(link.query == nil, "the token is in the fragment, which never reaches the website")
        #expect(InviteLink.shareURL(inviteLink: link) == share)
        let token = try #require(InviteLink.token(shareURL: share))
        #expect(!token.contains("=") && !token.contains("+") && !token.contains("/"))
        #expect(InviteLink.shareURL(token: token) == share)
    }

    @Test func everyLengthRoundTripsWithAndWithoutPadding() throws {
        for n in 1...12 {
            let url = URL(string: "https://www.icloud.com/share/" + String(repeating: "a", count: n))!
            let token = try #require(InviteLink.token(shareURL: url))
            #expect(InviteLink.shareURL(token: token) == url)
            let padded = token + String(repeating: "=", count: (4 - token.count % 4) % 4)
            #expect(InviteLink.shareURL(token: padded) == url)
        }
    }

    @Test func theTokenIsTheWebsitesForm() {
        // What the invite page decodes (w2-website #55): base64url of the link's text.
        let url = URL(string: "https://www.icloud.com/share/0fake1")!
        #expect(InviteLink.token(shareURL: url) == "aHR0cHM6Ly93d3cuaWNsb3VkLmNvbS9zaGFyZS8wZmFrZTE")
    }

    @Test func onlyICloudShareLinksAreEncoded() {
        for text in ["http://www.icloud.com/share/0abc", "https://icloud.com/share/0abc",
                     "https://www.icloud.com.evil.example/share/0abc", "https://www.icloud.com/share/",
                     "https://www.icloud.com/photos/0abc", "https://user@www.icloud.com/share/0abc",
                     "https://www.icloud.com:8443/share/0abc", "https://example.com/share/0abc"] {
            #expect(InviteLink.make(shareURL: URL(string: text)!) == nil, "\(text)")
        }
        #expect(InviteLink.isShareURL(URL(string: "HTTPS://WWW.ICLOUD.COM/share/0abc")!))
    }

    @Test func onlyTokensOfICloudShareLinksDecode() {
        func token(_ text: String) -> String {
            Data(text.utf8).base64EncodedString().replacingOccurrences(of: "+", with: "-")
                .replacingOccurrences(of: "/", with: "_").replacingOccurrences(of: "=", with: "")
        }
        #expect(InviteLink.shareURL(token: token("https://example.com/share/0abc")) == nil)
        #expect(InviteLink.shareURL(token: token("javascript:alert(1)")) == nil)
        #expect(InviteLink.shareURL(token: "") == nil)
        #expect(InviteLink.shareURL(token: "a") == nil, "a length no base64 has")
        #expect(InviteLink.shareURL(token: "abc$def") == nil, "outside the alphabet")
        #expect(InviteLink.shareURL(token: String(repeating: "A", count: 5000)) == nil, "too long")
    }

    @Test func theQueryFormDecodesToo() throws {
        let token = try #require(InviteLink.token(shareURL: share))
        let link = URL(string: "https://w2solutions.ai/transcribe/invite?t=\(token)")!
        #expect(InviteLink.shareURL(inviteLink: link) == share)
        let slash = URL(string: "https://w2solutions.ai/transcribe/invite/#\(token)")!
        #expect(InviteLink.shareURL(inviteLink: slash) == share)
    }

    @Test func onlyTheInvitePageDecodes() throws {
        let token = try #require(InviteLink.token(shareURL: share))
        for text in ["http://w2solutions.ai/transcribe/invite#\(token)", "https://evil.example/transcribe/invite#\(token)",
                     "https://w2solutions.ai/transcribe#\(token)", "https://w2solutions.ai/transcribe/invitex#\(token)",
                     "https://w2solutions.ai:444/transcribe/invite#\(token)", "https://w2solutions.ai/transcribe/invite",
                     "https://w2solutions.ai/transcribe/invite?x=\(token)"] {
            #expect(InviteLink.shareURL(inviteLink: URL(string: text)!) == nil, "\(text)")
        }
    }
}

/// The invite's address (`InviteAddress`): how it is looked up and compared.
@Suite("InviteAddress")
struct InviteAddressTests {
    @Test func lookupValues() {
        #expect(InviteAddress.phone("+61 412 555 018").lookupValue == "+61412555018")
        #expect(InviteAddress.phone("(02) 9555-0101").lookupValue == "0295550101")
        #expect(InviteAddress.email(" Karan@Northside.Build ").lookupValue == "karan@northside.build")
        #expect(InviteAddress.phone(" +61 412 555 018 ").display == "+61 412 555 018")
    }

    @Test func usableAddresses() {
        #expect(InviteAddress.phone("+61 412 555 018").isUsable)
        #expect(!InviteAddress.phone("12").isUsable)
        #expect(!InviteAddress.phone("+").isUsable)
        #expect(InviteAddress.email("karan@northside.build").isUsable)
        for bad in ["karan", "@northside.build", "karan@", "karan@northside", "ka ran@northside.build", "a@b@c.d"] {
            #expect(!InviteAddress.email(bad).isUsable, "\(bad)")
        }
    }

    @Test func spellingsOfOneAddressAreTheSame() {
        #expect(InviteAddress.phone("+61 412 555 018").sameAddress(as: .phone("+61412555018")))
        #expect(!InviteAddress.phone("0412555018").sameAddress(as: .phone("+61412555018")))
        #expect(InviteAddress.email("A@B.co").sameAddress(as: .email("a@b.co")))
        #expect(!InviteAddress.phone("123").sameAddress(as: .email("123")))
    }
}
