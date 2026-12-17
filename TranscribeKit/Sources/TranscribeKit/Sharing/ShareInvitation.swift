import Foundation

/// An invitation to someone else's share, from the system (the iPhone's scene delegate or the Mac's app delegate,
/// handing over `CKShare.Metadata`) or from a pasted link (`ShareTransport.invitation(forLink:)`), so both entry points
/// run the same accept code under test (`sharing.md` "Accept").
///
/// The platform object is opaque here: only `TranscribeCloudKit` creates an invitation from `CKShare.Metadata` and
/// reads it back. Tests and fake runs use `fake(...)`, which `FakeShareTransport` understands. Never logged: the
/// owner's name and the link are personal.
public struct ShareInvitation: Sendable {
    /// The owner's name as the system gives it; often nil since iOS 26 (the sheet then says "Someone invited you…").
    public let ownerName: String?
    /// The share's link, when known.
    public let url: URL?
    /// The share zone the invitation is for, when known (it always is from `CKShare.Metadata`).
    public let zone: SharedZoneID?
    /// The signed-in account is the share's owner: accepting is refused ("This is your own share.").
    public let isOwnShare: Bool
    /// The invitation has ended for this account (the system's metadata says this participant was removed): accepting
    /// is refused ("This invitation has ended, or it's for another Apple Account."). False when it is not known before
    /// accepting; accept then finds out.
    public let isEnded: Bool
    /// The platform object (`CKShare.Metadata`, which is Sendable); nil for a fake.
    public let platformHandle: (any Sendable)?
    /// A fake invitation's owner account (`FakeCloud`); nil for a real one.
    public let fakeOwnerAccount: String?

    /// For `TranscribeCloudKit` (from `CKShare.Metadata`) and fakes only.
    public init(ownerName: String?, url: URL?, zone: SharedZoneID?, isOwnShare: Bool, isEnded: Bool = false,
                platformHandle: (any Sendable)?, fakeOwnerAccount: String? = nil) {
        self.ownerName = ownerName; self.url = url; self.zone = zone; self.isOwnShare = isOwnShare
        self.isEnded = isEnded; self.platformHandle = platformHandle; self.fakeOwnerAccount = fakeOwnerAccount
    }

    /// Why accepting is refused before it is tried: the account's own share, or an invitation known to have ended.
    /// The accept sheet then says so up front with no Accept button, and `SharedWithMeCoordinator.accept` refuses it.
    public var refusal: ShareAcceptError? {
        if isOwnShare { return .ownShare }
        if isEnded { return .unavailable }
        return nil
    }

    /// A fake invitation to `ownerAccount`'s zone `zoneName` in a `FakeCloud` (the fake's owner name is the account
    /// string, as the fake's zone owner name is). Unless `isOwnShare` or `isEnded` says so up front (as the system's
    /// metadata would), the transport that accepts it decides.
    public static func fake(ownerAccount: String, zoneName: String, ownerName: String? = nil, url: URL? = nil,
                            isOwnShare: Bool = false, isEnded: Bool = false) -> ShareInvitation {
        ShareInvitation(ownerName: ownerName, url: url, zone: SharedZoneID(zoneName: zoneName, ownerName: ownerAccount),
                        isOwnShare: isOwnShare, isEnded: isEnded, platformHandle: nil, fakeOwnerAccount: ownerAccount)
    }

    /// The prefix every iCloud share link starts with.
    public static let linkPrefix = "https://www.icloud.com/share/"

    /// The share link in pasted text: the first `https://www.icloud.com/share/…` URL, surrounding spaces and line
    /// breaks ignored, nothing after the link's own characters (a sentence's closing `.`, `,`, `)` or quote is not
    /// part of it); nil when there is none (the paste sheet then says "That isn't a Transcribe invitation link.").
    /// Whether it is a Transcribe share is only known once its metadata is fetched. An invite link
    /// (`https://w2solutions.ai/transcribe/invite#<token>`, `InviteLink`) in the text is read first, so Paste Invite Link…
    /// and a universal link take either form; one whose token is not a share link counts as no link.
    public static func link(in text: String) -> URL? {
        if let invite = InviteLink.link(in: text) { return InviteLink.shareURL(from: invite) }
        guard let start = text.range(of: linkPrefix, options: .caseInsensitive) else { return nil }
        let rest = text[start.lowerBound...]
        let end = rest.firstIndex { $0.isWhitespace || $0 == "<" || $0 == ">" || $0 == "\"" } ?? rest.endIndex
        var candidate = String(rest[..<end])
        while let last = candidate.last, trailingPunctuation.contains(last) { candidate.removeLast() }
        guard candidate.count > linkPrefix.count, let url = URL(string: candidate), url.scheme == "https",
              url.host?.lowercased() == "www.icloud.com", url.path.lowercased().hasPrefix("/share/"),
              url.path.count > "/share/".count else { return nil }
        return url
    }

    /// Characters a pasted share link never ends with: sentence punctuation, closing brackets and quotes.
    static let trailingPunctuation: Set<Character> = [".", ",", ";", ":", "!", "?", ")", "]", "}", "'", "\u{2019}",
                                                      "\u{201D}", "\u{00BB}"]
}
