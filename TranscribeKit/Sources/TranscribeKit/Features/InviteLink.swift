import Foundation

/// The invite link (`contact-sharing.md` "Release 2: the link, the invite page and accepting"):
/// `https://w2solutions.ai/transcribe/invite#<token>`, where the token is a person's `CKShare` URL
/// (`https://www.icloud.com/share/…`), base64url encoded without padding. The token is in the fragment, which never
/// reaches the website, so the site never learns which share a link is for (decided 2026-12-16; the invite page reads
/// `location.hash`). The website's invite page helps install
/// Transcribe when it is missing; with Transcribe installed, the same URL is a universal link (the apps claim
/// `applinks:w2solutions.ai` for `/transcribe/invite*`) and opens it at Accept.
///
/// Pure: it only builds and reads URLs. Whether the share is a Transcribe share is known only once its metadata is
/// fetched (`SharedWithMeCoordinator.invitation(forLink:)`), and the link opens nothing for anyone the owner did not
/// invite (`publicPermission` stays none). Never logged: the share link is personal.
///
/// Reading also accepts `#t=<token>` and the query form `?t=<token>`, so a link made either way opens.
public enum InviteLink {
    /// The website that serves the invite page and the apple-app-site-association file.
    public static let host = "w2solutions.ai"
    /// The invite page's path (the universal link's component is `/transcribe/invite*`).
    public static let path = "/transcribe/invite"
    /// The query item that carries the token.
    public static let tokenName = "t"
    /// Longer tokens are refused unread (a share URL is well under 200 characters).
    static let maxTokenLength = 2048

    /// The invite link for a share URL; nil unless `shareURL` is an `https://www.icloud.com/share/…` URL.
    public static func url(forShare shareURL: URL) -> URL? {
        guard let token = token(shareURL: shareURL) else { return nil }
        return URL(string: base + "#" + token)
    }

    /// The invite page's address, without a token.
    public static let base = "https://" + host + path

    /// The same as `url(forShare:)` (the name the invite screen uses).
    public static func make(shareURL: URL) -> URL? { url(forShare: shareURL) }

    /// The token for a share link (base64url of its text, no padding); nil unless it is an iCloud share link.
    public static func token(shareURL: URL) -> String? {
        isShareURL(shareURL) ? encode(shareURL.absoluteString) : nil
    }

    /// The share link a bare token holds; nil unless it decodes to exactly an iCloud share link.
    public static func shareURL(token: String) -> URL? {
        let trimmed = token.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let decoded = decode(trimmed), let share = URL(string: decoded), share.absoluteString == decoded,
              isShareURL(share) else { return nil }
        return share
    }

    /// The same as `shareURL(from:)` (the name the invite screen uses).
    public static func shareURL(inviteLink url: URL) -> URL? { shareURL(from: url) }

    /// The share URL an invite link carries; nil for any other URL, a link with no token, or a token that does not
    /// decode to an `https://www.icloud.com/share/…` URL.
    public static func shareURL(from url: URL) -> URL? {
        guard isInvitePage(url), let token = token(in: url), let decoded = decode(token),
              let share = URL(string: decoded), share.absoluteString == decoded, isShareURL(share) else { return nil }
        return share
    }

    /// The URL is the invite page (`https://w2solutions.ai/transcribe/invite`, with or without a trailing slash),
    /// whatever its token: the apps treat it as theirs, and a bad token reads "That isn't a Transcribe invitation
    /// link." rather than nothing.
    public static func isInvitePage(_ url: URL) -> Bool {
        guard url.scheme?.lowercased() == "https", url.host?.lowercased() == host,
              url.user == nil, url.password == nil, url.port == nil else { return false }
        let p = url.path
        return p == path || p == path + "/"
    }

    /// The first invite link in pasted text (`ShareInvitation.link(in:)` reads it first): from
    /// `https://w2solutions.ai/transcribe/invite` to the first space, line break, angle bracket or straight double
    /// quote, with a sentence's closing punctuation dropped. nil when there is none.
    public static func link(in text: String) -> URL? {
        let prefix = "https://" + host + path
        guard let start = text.range(of: prefix, options: .caseInsensitive) else { return nil }
        let rest = text[start.lowerBound...]
        let end = rest.firstIndex { $0.isWhitespace || $0 == "<" || $0 == ">" || $0 == "\"" } ?? rest.endIndex
        var candidate = String(rest[..<end])
        while let last = candidate.last, ShareInvitation.trailingPunctuation.contains(last) { candidate.removeLast() }
        return URL(string: candidate)
    }

    // MARK: - Pieces

    /// An iCloud share link: `https://www.icloud.com/share/<something>`, nothing else (no other host, scheme, user,
    /// password or port).
    public static func isShareURL(_ url: URL) -> Bool {
        guard url.scheme?.lowercased() == "https", url.host?.lowercased() == "www.icloud.com",
              url.user == nil, url.password == nil, url.port == nil else { return false }
        let p = url.path.lowercased()
        return p.hasPrefix("/share/") && p.count > "/share/".count
    }

    /// The token: the `t` query item, else the fragment (`t=<token>` or the whole fragment).
    static func token(in url: URL) -> String? {
        let components = URLComponents(url: url, resolvingAgainstBaseURL: false)
        if let value = components?.queryItems?.first(where: { $0.name == tokenName })?.value, !value.isEmpty {
            return value
        }
        guard var fragment = components?.fragment, !fragment.isEmpty else { return nil }
        if fragment.hasPrefix(tokenName + "=") { fragment.removeFirst(tokenName.count + 1) }
        return fragment.isEmpty ? nil : fragment
    }

    /// base64url without padding (RFC 4648 §5).
    static func encode(_ text: String) -> String {
        Data(text.utf8).base64EncodedString()
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
    }

    /// base64url, padding optional; nil for any character outside the alphabet or bytes that are not UTF-8.
    static func decode(_ token: String) -> String? {
        guard !token.isEmpty, token.count <= maxTokenLength else { return nil }
        var body = token
        while body.hasSuffix("=") { body.removeLast() }
        let alphabet = Set("ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-_")
        guard !body.isEmpty, body.allSatisfy({ alphabet.contains($0) }), body.count % 4 != 1 else { return nil }
        var base64 = body.replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
        while base64.count % 4 != 0 { base64.append("=") }
        guard let data = Data(base64Encoded: base64) else { return nil }
        return String(data: data, encoding: .utf8)
    }
}
