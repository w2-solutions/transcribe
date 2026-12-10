import Foundation

/// The address of a model server on this Mac (`model-providers.md` "Local servers are Mac only"). It can only be
/// made from an address whose host is this Mac's loopback: `127.0.0.1`, `[::1]` or `localhost`. Every request the
/// module sends is built from one of these, so no request can name another host.
///
/// `localhost` is a name, and a name can be made to point anywhere (the hosts file, a resolver). The connection
/// therefore never uses it: `localhost` is kept for display and connected to as `127.0.0.1`.
public struct LoopbackEndpoint: Sendable, Equatable {
    public enum Host: String, Sendable, Equatable, CaseIterable {
        case ipv4 = "127.0.0.1"
        case ipv6 = "::1"
        case localhost
    }

    public let host: Host
    public let port: Int

    public init(host: Host = .ipv4, port: Int) {
        self.host = host
        self.port = port
    }

    /// Reads what the user typed: `http://localhost:11434`, `127.0.0.1:1234`, `http://[::1]:8080/v1/`. The scheme may
    /// be left out. Only plain `http`, only a loopback host, a port from 1 to 65535 (80 when left out), and no user
    /// name, password, query or fragment. A trailing `/v1` is accepted and dropped, since the client adds it.
    /// Anything else is nil: an address on another machine is never accepted.
    public init?(_ typed: String) {
        var text = typed.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, text.unicodeScalars.allSatisfy({ $0.isASCII && $0.value > 0x20 && $0.value != 0x7F }) else {
            return nil
        }
        if !text.contains("://") { text = "http://" + text }
        guard let parts = URLComponents(string: text), parts.scheme?.lowercased() == "http",
              parts.user == nil, parts.password == nil, parts.query == nil, parts.fragment == nil,
              let rawHost = parts.host?.lowercased() else { return nil }
        // URLComponents keeps the brackets of an IPv6 literal on some systems and drops them on others.
        let bare = rawHost.hasPrefix("[") && rawHost.hasSuffix("]") ? String(rawHost.dropFirst().dropLast()) : rawHost
        guard let host = Host(rawValue: bare) else { return nil }
        let path = parts.path.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        guard path.isEmpty || path.lowercased() == "v1" else { return nil }
        let port = parts.port ?? 80
        guard (1...65_535).contains(port) else { return nil }
        self.host = host
        self.port = port
    }

    /// As shown to the user, with the host as they wrote it: `http://localhost:11434`.
    public var display: String {
        switch host {
        case .ipv4, .localhost: "http://\(host.rawValue):\(port)"
        case .ipv6: "http://[::1]:\(port)"
        }
    }

    /// The URL a request goes to. The host is always an address literal, never a name.
    func url(path: String) -> URL {
        let literal = host == .ipv6 ? "[::1]" : "127.0.0.1"
        // The parts are fixed strings and a checked port, so this always parses.
        return URL(string: "http://\(literal):\(port)\(path)")!
    }

    /// Whether an address a connection reached is this Mac's loopback: `127.0.0.0/8`, `::1`, or `::1` written as an
    /// IPv4-mapped address. The client checks every finished request against this (`LoopbackHTTPClient`).
    static func isLoopback(remoteAddress: String) -> Bool {
        // Without an interface scope (`::1%lo0`), and read as the system reads an address, so every spelling of
        // one address gives the same answer (`::ffff:7f00:1` is `::ffff:127.0.0.1`).
        let address = String(remoteAddress.prefix { $0 != "%" })
        var v4 = in_addr()
        if inet_pton(AF_INET, address, &v4) == 1 {
            return UInt32(bigEndian: v4.s_addr) >> 24 == 127
        }
        var v6 = in6_addr()
        guard inet_pton(AF_INET6, address, &v6) == 1 else { return false }
        let bytes = withUnsafeBytes(of: &v6) { Array($0) }
        if bytes.dropLast().allSatisfy({ $0 == 0 }), bytes[15] == 1 { return true }
        // An IPv4 address carried in IPv6: ten zero bytes, two of 0xff, then the address.
        return bytes[..<10].allSatisfy { $0 == 0 } && bytes[10] == 0xff && bytes[11] == 0xff && bytes[12] == 127
    }
}
