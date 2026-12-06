import Foundation
import TranscribeCore

/// What the owner's side of sharing needs from outside `TranscribeKit` (`sharing.md` "Decisions: the owner"): the share
/// transport (`CloudKitShareTransport`, or `FakeShareTransport` in tests), `Sharing.store`, and the device's network,
/// power and storage (for the recipient's audio downloads). Shared audio is the one copy `AudioSync` keeps in the
/// `Audio` zone, so the owner needs no encoder of its own. `SyncCoordinator` builds its `ShareOwnerCoordinator` from it, as it builds `AudioSync` from `AudioSyncDependencies`;
/// without it there is no owner coordinator.
@MainActor
public struct ShareDependencies {
    public var transport: any ShareTransport
    public var store: SharingStore
    public var conditions: any DeviceConditions

    public init(transport: any ShareTransport, store: SharingStore, conditions: any DeviceConditions) {
        self.transport = transport; self.store = store; self.conditions = conditions
    }
}

/// The participants of a zone's share as the owner last read them (`OwnedZone.participantsData`): counts and the link,
/// never names or identities.
public struct OwnedShareParticipants: Codable, Sendable, Equatable {
    /// The share's link; nil until CloudKit gave it one.
    public var url: URL?
    /// Everyone but the owner, pending or accepted.
    public var others: Int
    /// Of those, how many accepted.
    public var accepted: Int
    /// Changed outside Transcribe (a public permission, or more than one person besides the owner): paused.
    public var changedOutside: Bool

    public init(url: URL?, others: Int, accepted: Int, changedOutside: Bool) {
        self.url = url; self.others = others; self.accepted = accepted; self.changedOutside = changedOutside
    }

    public init(_ status: ShareStatus) {
        self.init(url: status.url, others: status.others.count,
                  accepted: status.others.filter { $0.acceptance == .accepted }.count,
                  changedOutside: status.isChangedOutside)
    }

    public var hasOthers: Bool { others > 0 }

    public static func read(_ data: Data?) -> OwnedShareParticipants? {
        guard let data else { return nil }
        return try? JSONDecoder().decode(Self.self, from: data)
    }

    public var encoded: Data? { try? JSONEncoder().encode(self) }
}
