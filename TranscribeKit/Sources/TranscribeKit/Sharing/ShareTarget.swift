import Foundation

/// What a share rule shares (`sharing.md`): one recording, or every recording with a tag. Rules name their target by
/// plain id, never by link, so a target that is missing here leaves the rule inactive and never clears it on the server.
public enum ShareTarget: Hashable, Sendable {
    case recording(UUID)
    case tag(UUID)

    /// The stored kind (`ShareRule.targetKindRaw`, synced as the rule's `targetKind`). The raw values never change.
    public enum Kind: String, CaseIterable, Sendable, Codable {
        case tag, recording
    }

    public var kind: Kind {
        switch self {
        case .recording: .recording
        case .tag: .tag
        }
    }

    public var id: UUID {
        switch self {
        case .recording(let id), .tag(let id): id
        }
    }

    /// The target a stored kind and id name; nil for a kind this build does not know (a newer build's).
    public init?(kindRaw: String, id: UUID) {
        switch Kind(rawValue: kindRaw) {
        case .recording: self = .recording(id)
        case .tag: self = .tag(id)
        case nil: return nil
        }
    }
}
