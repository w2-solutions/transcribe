import Foundation

/// What a tag (the `Folder` model) is (schema V11, `schema-v11.md`): an ordinary tag, or a space. A recording is in at
/// most one space (`Recording.spaceID`) and carries any number of ordinary tags (`Recording.tagIDs`). Stored raw in
/// `Folder.kindRaw`, where nil (every tag from before V11) reads as `.tag`; a value this build does not know (a newer
/// build's) reads as `.tag` too and is kept as it came.
public enum TagKind: String, Codable, Sendable, CaseIterable {
    case tag, space
}

/// A space's rules (schema V11, `schema-v11.md`), stored as JSON in `Folder.spaceRulesData` (nil = these defaults).
///
/// - `filingDeviceIDs`: the `LibraryDevice` ids (uuidString) whose new recordings land in this space when nobody
///   recognised decides it (the device rule). Default none.
/// - `claudeCanRead`: whether Claude access may read the space's recordings. Default true (today's behaviour).
///
/// Decoding is tolerant: a missing key, a key of the wrong type, unreadable bytes or nil read as the default, and keys
/// this build does not know are ignored (and dropped when the rules are written again). `encoded()` is the stored form.
public struct SpaceRules: Codable, Equatable, Sendable {
    public var filingDeviceIDs: [String]
    public var claudeCanRead: Bool

    public init(filingDeviceIDs: [String] = [], claudeCanRead: Bool = true) {
        self.filingDeviceIDs = filingDeviceIDs
        self.claudeCanRead = claudeCanRead
    }

    private enum CodingKeys: String, CodingKey {
        case filingDeviceIDs, claudeCanRead
    }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        filingDeviceIDs = (try? c.decodeIfPresent([String].self, forKey: .filingDeviceIDs)) ?? []
        claudeCanRead = (try? c.decodeIfPresent(Bool.self, forKey: .claudeCanRead)) ?? true
    }

    public func encode(to encoder: any Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(filingDeviceIDs, forKey: .filingDeviceIDs)
        try c.encode(claudeCanRead, forKey: .claudeCanRead)
    }

    /// The rules stored in `data`: the defaults for nil, empty or unreadable bytes (anything but a JSON object).
    public static func decode(_ data: Data?) -> SpaceRules {
        guard let data, !data.isEmpty, let rules = try? JSONDecoder().decode(SpaceRules.self, from: data) else {
            return SpaceRules()
        }
        return rules
    }

    /// The stored form: JSON with sorted keys and the device ids sorted and unique, so equal rules are always equal
    /// bytes (one sync hash on every device). Write it whole, even for the defaults: once a space's rules were written,
    /// nil is never sent, so a change back to the defaults has to be a value.
    public func encoded() -> Data {
        var normal = self
        normal.filingDeviceIDs = Array(Set(filingDeviceIDs)).sorted()
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        return (try? encoder.encode(normal)) ?? Data("{}".utf8)
    }

    /// Whether new recordings made on `deviceID` (a `LibraryDevice` id) land in this space by the device rule.
    public func files(deviceID: String) -> Bool { filingDeviceIDs.contains(deviceID) }
}
