import Foundation
import Testing
@testable import TranscribeKit

/// The invite link (`InviteLink`, `contact-sharing-invite.md`): `https://w2solutions.ai/transcribe/invite#<token>`, the
/// token the share's iCloud link in base64url with no padding. Only iCloud share links are ever encoded or decoded.
@Suite("InviteLink")
struct InviteLinkTests {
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
