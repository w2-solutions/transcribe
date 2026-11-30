import Foundation
import Synchronization
import Testing
@testable import TranscribeMCP

/// Setup tickets: the one-time ticket behind Add to Claude Code and Add to Claude Desktop, which allows that Claude
/// app without the Allow prompt.
@Suite("MCP: setup tickets")
final class SetupTicketTests {
    let now = Date(timeIntervalSince1970: 1_794_972_660)
    let state = StateFolder()

    func registry(_ limits: PairingRegistry.Limits = .init()) throws -> PairingRegistry {
        try #require(PairingRegistry(privateKey: PairingCrypto.newPrivateKey(), allowed: [], limits: limits))
    }

    /// Commit, then reveal with proof of `ticket`.
    func redeem(_ client: TestClient, _ r: PairingRegistry, ticket: String, at time: Date? = nil,
                nonce: String? = nil) throws -> PairingRegistry.RedeemAnswer {
        let time = time ?? now
        guard case .reveal(let appNonce) = r.commit(clientID: client.id, name: "Claude Code", publicKey: client.publicKey,
                                                    commitment: client.commitment, now: time) else {
            Issue.record("commit refused")
            return .unknown
        }
        let pairing = client.pairing(appPublicKey: r.appPublicKey, appNonce: appNonce)
        let proof = try #require(PairingCrypto.ticketProof(ticket: ticket, pairing: pairing))
        return r.redeem(clientID: client.id, publicKey: client.publicKey, clientNonce: nonce ?? client.nonce, proof: proof, now: time)
    }

    // MARK: - The registry

    @Test func ticketAllowsOnceWithoutARequest() throws {
        let r = try registry()
        let changes = Mutex<[PairingRegistry.Change]>([])
        r.setOnChange { c in changes.withLock { $0.append(c) } }
        let ticket = r.mintTicket(now: now)
        #expect(PairingCrypto.isTicket(ticket))

        let client = TestClient()
        guard case .reveal(let appNonce) = r.commit(clientID: client.id, name: "Claude Code", publicKey: client.publicKey,
                                                    commitment: client.commitment, now: now) else {
            Issue.record("commit refused")
            return
        }
        let pairing = client.pairing(appPublicKey: r.appPublicKey, appNonce: appNonce)
        let proof = try #require(PairingCrypto.ticketProof(ticket: ticket, pairing: pairing))
        let answer = r.redeem(clientID: client.id, publicKey: client.publicKey, clientNonce: client.nonce, proof: proof, now: now)
        // Allowed at once, with the app's own proof, and never shown as a request.
        #expect(answer == .allowed(proof: try #require(PairingCrypto.ticketAnswer(ticket: ticket, pairing: pairing))))
        #expect(r.pendingRequests(now: now).isEmpty)
        #expect(r.allowedClients.map(\.id) == [client.id] && r.allowedClients.first?.name == "Claude Code")
        #expect(r.access(clientID: client.id, publicKey: client.publicKey, pairing: pairing, now: now) == .allowed)
        #expect(changes.withLock { $0 } == [.allowedByTicket])

        // Spent: a second client with the same ticket is not allowed, and is not shown either.
        let second = TestClient()
        #expect(try redeem(second, r, ticket: ticket) == .expired)
        #expect(r.allowedClients.count == 1 && r.pendingRequests(now: now).isEmpty)
        #expect(!r.knows(clientID: second.id, now: now))
    }

    @Test func aTicketTranscribeNeverMadeShowsNothing() throws {
        let r = try registry()
        _ = r.mintTicket(now: now)
        let client = TestClient()
        #expect(try redeem(client, r, ticket: PairingCrypto.newTicket()) == .expired)
        #expect(r.allowedClients.isEmpty && r.pendingRequests(now: now).isEmpty)
        // The exchange is gone: the same client asks the ordinary way and is shown, with its code.
        #expect(client.pair(r, now: now)?.answer == .pending)
        #expect(r.pendingRequests(now: now).count == 1)
    }

    @Test func ticketExpiresAndGoesWithTheSwitch() throws {
        var limits = PairingRegistry.Limits()
        limits.ticketLifetime = 600
        let r = try registry(limits)
        let old = r.mintTicket(now: now)
        #expect(try redeem(TestClient(), r, ticket: old, at: now.addingTimeInterval(601)) == .expired)
        let dropped = r.mintTicket(now: now)
        r.dropPending()
        #expect(try redeem(TestClient(), r, ticket: dropped) == .expired)
        #expect(r.allowedClients.isEmpty)
    }

    @Test func onlyTheNewestTicketsAreKept() throws {
        var limits = PairingRegistry.Limits()
        limits.maxTickets = 2
        limits.maxNewRequests = 10
        let r = try registry(limits)
        let first = r.mintTicket(now: now), second = r.mintTicket(now: now), third = r.mintTicket(now: now)
        #expect(try redeem(TestClient(), r, ticket: first) == .expired)
        if case .allowed = try redeem(TestClient(), r, ticket: second) {} else { Issue.record("second ticket refused") }
        if case .allowed = try redeem(TestClient(), r, ticket: third) {} else { Issue.record("third ticket refused") }
    }

    /// The proof is bound to the exchange: a wrong nonce is rejected before the ticket is looked at (and does not spend
    /// it), and a proof made for another exchange matches no ticket.
    @Test func proofIsBoundToTheExchange() throws {
        let r = try registry()
        let ticket = r.mintTicket(now: now)
        #expect(try redeem(TestClient(), r, ticket: ticket, nonce: PairingCrypto.newNonce()) == .rejected)

        let a = TestClient(), b = TestClient()
        guard case .reveal(let nonceA) = r.commit(clientID: a.id, name: "A", publicKey: a.publicKey, commitment: a.commitment, now: now),
              case .reveal = r.commit(clientID: b.id, name: "B", publicKey: b.publicKey, commitment: b.commitment, now: now) else {
            Issue.record("commit refused")
            return
        }
        let proofForA = try #require(PairingCrypto.ticketProof(ticket: ticket, pairing: a.pairing(appPublicKey: r.appPublicKey,
                                                                                                  appNonce: nonceA)))
        #expect(r.redeem(clientID: b.id, publicKey: b.publicKey, clientNonce: b.nonce, proof: proofForA, now: now) == .expired)
        // The ticket is still good for the exchange the proof was made for.
        #expect(r.redeem(clientID: a.id, publicKey: a.publicKey, clientNonce: a.nonce, proof: proofForA, now: now)
            == .allowed(proof: try #require(PairingCrypto.ticketAnswer(ticket: ticket, pairing: a.pairing(appPublicKey: r.appPublicKey,
                                                                                                         appNonce: nonceA)))))
        #expect(r.allowedClients.map(\.name) == ["A"])
    }

    @Test func proofsDifferByTicketDirectionAndTranscript() throws {
        let t1 = PairingCrypto.newTicket(), t2 = PairingCrypto.newTicket()
        let p1 = PairingCrypto.commitment(clientID: PairingCrypto.newClientID(), clientPublicKey: "k", clientNonce: "n")
        let p2 = PairingCrypto.commitment(clientID: PairingCrypto.newClientID(), clientPublicKey: "k", clientNonce: "n")
        let proof = try #require(PairingCrypto.ticketProof(ticket: t1, pairing: p1))
        #expect(PairingCrypto.isDigest(proof))
        #expect(proof == PairingCrypto.ticketProof(ticket: t1, pairing: p1))
        #expect(proof != PairingCrypto.ticketProof(ticket: t2, pairing: p1))
        #expect(proof != PairingCrypto.ticketProof(ticket: t1, pairing: p2))
        #expect(proof != PairingCrypto.ticketAnswer(ticket: t1, pairing: p1))
        #expect(PairingCrypto.ticketProof(ticket: "short", pairing: p1) == nil)
        #expect(PairingCrypto.sameProof(proof, proof) && !PairingCrypto.sameProof(proof, String(proof.dropLast())))
    }

    // MARK: - The helper

    /// Something on an earlier port says "allowed" to any ticket, but cannot prove it holds one: the helper does not
    /// take that pairing and sets up with the app on the next port.
    @Test func allowedWithoutTheAppsProofIsNotBelieved() async throws {
        let mac = FakeMac()
        await mac.set(running: true, sharing: true)
        await mac.set(port: 41_001)
        await mac.set(ticketImpostor: 41_000)
        let ticket = PairingCrypto.newTicket()
        await mac.set(ticket: ticket)
        let bridge = makeBridge(mac, state: state, ports: [41_000, 41_001], clientName: "Claude Code", ticket: ticket)
        #expect(await bridge.setUp().0 == .allowed)
        #expect(await mac.attempts == ["pair 41000", "reveal 41000", "pair 41001", "reveal 41001"])
        let identity = try #require(state.store.load(name: "Claude Code"))
        #expect(identity.appPublicKey == mac.appPublicKey && identity.verified)

        // Only the impostor answers: nothing is saved as a pairing, and the ticket is kept for the real app.
        let alone = StateFolder()
        let lonely = FakeMac()
        await lonely.set(ticketImpostor: 41_000)
        #expect(await makeBridge(lonely, state: alone, ports: [41_000], clientName: "Claude Code", ticket: ticket).setUp().0 == .failed)
        #expect(alone.store.load(name: "Claude Code")?.credentials == nil && !alone.store.isTicketUsed(ticket))
    }

    /// `--client` names the pairing whatever `clientInfo` says, so the app set up by `pair` is the one found later.
    @Test func clientArgumentNamesThePairing() async throws {
        let mac = FakeMac()
        await mac.set(running: true, sharing: true)
        let ticket = PairingCrypto.newTicket()
        await mac.set(ticket: ticket)
        #expect(await makeBridge(mac, state: state, clientName: "Claude Code", ticket: ticket).setUp().0 == .allowed)

        let session = makeBridge(mac, state: state, clientName: "Claude Code")
        _ = await session.handle(line: request(1, "initialize", ["protocolVersion": "2025-11-25", "capabilities": [:],
                                                                 "clientInfo": ["name": "cli", "version": "1"]]))
        let reply = await session.handle(line: listCall)
        #expect(reply.toolText?.text == "from the app" && reply.toolText?.isError == false)
        #expect(await mac.pairRequests.map(\.clientName) == ["Claude Code"])
        #expect(state.store.load(name: "cli") == nil)
    }

    /// A first read through a helper whose ticket is still good pairs and answers in the same call.
    @Test func firstReadWithAGoodTicketAnswersAtOnce() async throws {
        let mac = FakeMac()
        await mac.set(running: true, sharing: true)
        await mac.set(autoAllow: false)
        let ticket = PairingCrypto.newTicket()
        await mac.set(ticket: ticket)
        let reply = await makeBridge(mac, state: state, clientName: "Claude Desktop", ticket: ticket).handle(line: listCall)
        #expect(reply.toolText?.text == "from the app" && reply.toolText?.isError == false)
        #expect(state.store.isTicketUsed(ticket))
    }

    // MARK: - The command line

    @Test func helperArguments() {
        let ticket = PairingCrypto.newTicket()
        #expect(HelperArguments.parse([]) == .serve(client: nil, ticket: nil))
        #expect(HelperArguments.parse(["--client", "claude-code"]) == .serve(client: "Claude Code", ticket: nil))
        #expect(HelperArguments.parse(["--client", "claude-desktop", "--ticket", ticket]) == .serve(client: "Claude Desktop", ticket: ticket))
        #expect(HelperArguments.parse(["pair", "--client", "claude-code", "--ticket", ticket]) == .pair(client: "Claude Code", ticket: ticket))
        // A malformed ticket or client reads as none, so an odd config still serves.
        #expect(HelperArguments.parse(["--client", "My Tool", "--ticket", "nope"]) == .serve(client: "My Tool", ticket: nil))
        #expect(HelperArguments.parse(["--client", "\u{202E}"]) == .serve(client: nil, ticket: nil))
        #expect(HelperArguments.parse(["--version"]) == .version)
        #expect(HelperArguments.parse(["pair", "--help"]) == .help)
        for bad in [["--client"], ["--port", "1"], ["serve"], ["--ticket", ticket, "extra"]] {
            #expect(HelperArguments.parse(bad) == .invalid, "\(bad)")
        }
    }

    @Test func ticketMarkersNeverHoldTheTicket() throws {
        let ticket = PairingCrypto.newTicket()
        #expect(!state.store.isTicketUsed(ticket))
        state.store.markTicketUsed(ticket)
        #expect(state.store.isTicketUsed(ticket) && !state.store.isTicketUsed(PairingCrypto.newTicket()))
        let names = try FileManager.default.contentsOfDirectory(atPath: state.url.path)
        #expect(names.count == 1 && names[0].hasPrefix(".ticket-") && !names[0].contains(ticket))
        #expect(try Data(contentsOf: state.url.appendingPathComponent(names[0])).isEmpty)
    }

    @Test func setupMessagesNameTheApp() {
        #expect(BridgeMessages.setup(.allowed, name: "Claude Code") == "Transcribe: Claude Code can now read your transcripts.")
        for outcome in [StdioBridge.SetupOutcome.expired, .notOpen, .notSharing, .busy, .failed] {
            #expect(BridgeMessages.setup(outcome, name: "Claude Code").contains("Transcribe will ask you to allow Claude Code"))
        }
    }
}
