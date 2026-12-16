import Foundation

/// The invite link a contact gets by Messages or Mail (release 2, `contact-sharing.md` "Release 2: the link, the invite
/// page and accepting"): `https://w2solutions.ai/transcribe/invite#<token>`, the token being the person's `CKShare`
/// link (`https://www.icloud.com/share/…`) base64url encoded, without padding. The fragment never reaches the website,
/// so it never learns which share a link is for. With Transcribe installed the link opens the app (a universal link
/// for `/transcribe/invite*`); otherwise the page helps install it and offers "Open in Transcribe".
///
/// Only an iCloud share link is ever encoded, and only one is ever decoded: anything else is nil. The link works only
/// for the people the share lists (decision 5), so holding it is not enough to read anything. Never logged.
public enum InviteLink {
    /// Where the invite page lives.
    public static let base = "https://w2solutions.ai/transcribe/invite"
    static let host = "w2solutions.ai"
    static let path = "/transcribe/invite"
    /// The query item some links may carry instead of a fragment (`?t=<token>`); decoded too, never made.
    static let queryItem = "t"

    /// The invite link for a share link; nil unless `shareURL` is an iCloud share link.
    public static func make(shareURL: URL) -> URL? {
        guard let token = token(shareURL: shareURL) else { return nil }
        return URL(string: base + "#" + token)
    }

    /// The token for a share link: its absolute string, base64url encoded without padding; nil unless it is an iCloud
    /// share link.
    public static func token(shareURL: URL) -> String? {
        guard isShareURL(shareURL) else { return nil }
        return Data(shareURL.absoluteString.utf8).base64EncodedString()
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
    }

    /// The share link a token holds; nil unless it decodes to an iCloud share link. Padding is optional.
    public static func shareURL(token: String) -> URL? {
        let trimmed = token.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, trimmed.count <= 4096 else { return nil }
        var body = trimmed
        while body.hasSuffix("=") { body.removeLast() }
        let alphabet = Set("ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-_")
        guard !body.isEmpty, body.allSatisfy({ alphabet.contains($0) }), body.count % 4 != 1 else { return nil }
        var base64 = body.replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
        base64 += String(repeating: "=", count: (4 - base64.count % 4) % 4)
        guard let data = Data(base64Encoded: base64), let text = String(data: data, encoding: .utf8),
              let url = URL(string: text), isShareURL(url) else { return nil }
        return url
    }

    /// The share link an invite link holds (`#<token>`, or `?t=<token>`); nil for any other link.
    public static func shareURL(inviteLink url: URL) -> URL? {
        guard url.scheme?.lowercased() == "https", url.host?.lowercased() == host,
              url.user == nil, url.password == nil, url.port == nil else { return nil }
        var path = url.path.lowercased()
        while path.count > 1, path.hasSuffix("/") { path.removeLast() }
        guard path == Self.path else { return nil }
        if let fragment = url.fragment, !fragment.isEmpty { return shareURL(token: fragment) }
        let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
        guard let token = items.first(where: { $0.name == queryItem })?.value else { return nil }
        return shareURL(token: token)
    }

    /// Whether `url` is an iCloud share link: `https://www.icloud.com/share/<something>`, with no user, password or
    /// port (the form `ShareInvitation.link(in:)` accepts).
    public static func isShareURL(_ url: URL) -> Bool {
        guard url.scheme?.lowercased() == "https", url.host?.lowercased() == "www.icloud.com",
              url.user == nil, url.password == nil, url.port == nil else { return false }
        let path = url.path.lowercased()
        return path.hasPrefix("/share/") && path.count > "/share/".count
    }
}
