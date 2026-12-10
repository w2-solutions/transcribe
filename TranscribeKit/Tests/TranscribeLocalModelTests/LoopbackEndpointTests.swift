import Foundation
import Testing
@testable import TranscribeLocalModel

/// The address of a model server can only be this Mac's loopback (`model-providers.md` "Local servers are Mac only").
@Suite("Loopback endpoint")
struct LoopbackEndpointTests {
    @Test func acceptsTheLoopbackAddressesAsTyped() throws {
        let cases: [(String, LoopbackEndpoint.Host, Int)] = [
            ("http://localhost:11434", .localhost, 11_434),
            ("127.0.0.1:1234", .ipv4, 1_234),
            ("http://[::1]:8080/v1/", .ipv6, 8_080),
            ("http://127.0.0.1:8080/v1", .ipv4, 8_080),
            ("HTTP://LOCALHOST:11434", .localhost, 11_434),
            ("  http://127.0.0.1:11434/  \n", .ipv4, 11_434),
            ("http://localhost", .localhost, 80),
        ]
        for (typed, host, port) in cases {
            let endpoint = try #require(LoopbackEndpoint(typed), "\(typed)")
            #expect(endpoint.host == host, "\(typed)")
            #expect(endpoint.port == port, "\(typed)")
        }
        #expect(LoopbackEndpoint("http://localhost:11434")?.display == "http://localhost:11434")
        #expect(LoopbackEndpoint("[::1]:8080")?.display == "http://[::1]:8080")
    }

    @Test func rejectsEverythingThatIsNotPlainHTTPOnLoopback() {
        let rejected = [
            "https://127.0.0.1:11434", "https://localhost:1234",
            "http://192.168.1.5:11434", "http://10.0.0.1:11434", "http://0.0.0.0:11434",
            "http://example.com", "http://example.com:11434",
            "http://localhost.evil.com", "http://localhost.evil.com:11434", "http://127.0.0.1.nip.io:11434",
            "http://127.0.0.1@evil.com", "http://127.0.0.1:11434@evil.com",
            "http://user:pw@localhost:1", "http://user@localhost:1",
            "http://localhost:11434/v1?x=1", "http://localhost:11434/#top", "http://localhost:11434/v1#x",
            "http://localhost:11434/api", "http://localhost:11434/v1/chat/completions", "http://localhost:11434/v2",
            "http://localhost:0", "http://localhost:70000", "http://localhost:-1",
            "", "   ", "\n\t",
            "ftp://localhost:21", "file:///etc/hosts",
            "http://local host:1", "http://localhost:11434/v1 extra",
        ]
        for typed in rejected {
            #expect(LoopbackEndpoint(typed) == nil, "\(typed)")
        }
    }

    /// `localhost` is a name a resolver could point anywhere, so a request never uses it.
    @Test func aRequestURLNeverNamesLocalhost() throws {
        for typed in ["http://localhost:11434", "http://127.0.0.1:11434", "http://[::1]:11434"] {
            let endpoint = try #require(LoopbackEndpoint(typed))
            let url = endpoint.url(path: "/v1/models")
            #expect(!url.absoluteString.lowercased().contains("localhost"), "\(typed)")
            #expect(url.scheme == "http")
            #expect(url.port == 11_434)
            #expect(url.path == "/v1/models")
        }
        #expect(LoopbackEndpoint("http://localhost:11434")?.url(path: "/v1/models").absoluteString
                == "http://127.0.0.1:11434/v1/models")
        #expect(LoopbackEndpoint("http://[::1]:8080")?.url(path: "/v1/models").absoluteString
                == "http://[::1]:8080/v1/models")
    }

    @Test func knowsWhichConnectedAddressesAreLoopback() {
        for address in ["127.0.0.1", "127.5.5.5", "127.255.255.254", "::1", "0:0:0:0:0:0:0:1", "::ffff:127.0.0.1",
                        "::FFFF:127.0.0.1", "::ffff:7f00:1", "::ffff:7f05:505", "::1%lo0", "0000::0001"] {
            #expect(LoopbackEndpoint.isLoopback(remoteAddress: address), "\(address)")
        }
        for address in ["10.0.0.1", "192.168.0.2", "fe80::1", "", "128.0.0.1", "::ffff:10.0.0.1", "127.0.0",
                        "127.0.0.1.5", "127.0.0.256", "localhost", "::2", "::ffff:c0a8:1", "::ffff:192.168.0.1",
                        "fe80::1%en0", "::", "0.0.0.0", "%lo0", "::1:0", "1::1"] {
            #expect(!LoopbackEndpoint.isLoopback(remoteAddress: address), "\(address)")
        }
    }
}
