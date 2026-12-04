import CryptoKit
import Foundation

/// The id of a `ReceivedSummary` (`sharing.md`): derived from the owner's key and the shared recording's id, so the
/// summary the recipient makes of one recording on two of their devices is one record, and the first in iCloud is kept.
/// The first 16 bytes of SHA-256 over a namespace, the owner key, a separator and the recording id's `uuidString`,
/// marked as an RFC 9562 version 8 UUID (as `DeviceRecordID` and `DictationWordRules.id(forKey:)`).
public enum ReceivedSummaryID {
    static let idNamespace = "ai.w2solutions.transcribe.received-summary:"

    public static func id(ownerKey: String, recordingID: UUID) -> UUID {
        var bytes = Array(SHA256.hash(data: Data((idNamespace + ownerKey + "|" + recordingID.uuidString).utf8)).prefix(16))
        bytes[6] = (bytes[6] & 0x0F) | 0x80   // version 8
        bytes[8] = (bytes[8] & 0x3F) | 0x80   // RFC 9562 variant
        return UUID(uuid: (bytes[0], bytes[1], bytes[2], bytes[3], bytes[4], bytes[5], bytes[6], bytes[7],
                           bytes[8], bytes[9], bytes[10], bytes[11], bytes[12], bytes[13], bytes[14], bytes[15]))
    }
}
