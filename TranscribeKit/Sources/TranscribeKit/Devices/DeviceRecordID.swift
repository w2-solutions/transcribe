import CryptoKit
import Foundation

/// The id of this device's `LibraryDevice` row and of a summary's `by.device` (`summaries.md` "Device records"): a
/// UUID derived from the install id with SHA-256, so the raw install id never leaves the device.
public enum DeviceRecordID {
    /// Prefixed to the install id before hashing, so these ids never collide with another derived id.
    static let idNamespace = "ai.w2solutions.transcribe.device:"

    /// The first 16 bytes of SHA-256 over `idNamespace` and the install id's UTF-8, marked as an RFC 9562 version 8
    /// UUID (as `DictationWordRules.id(forKey:)`). nil for an empty install id: such a device writes no row and
    /// stamps no summary.
    public static func id(installID: String) -> UUID? {
        guard !installID.isEmpty else { return nil }
        var bytes = Array(SHA256.hash(data: Data((idNamespace + installID).utf8)).prefix(16))
        bytes[6] = (bytes[6] & 0x0F) | 0x80   // version 8
        bytes[8] = (bytes[8] & 0x3F) | 0x80   // RFC 9562 variant
        return UUID(uuid: (bytes[0], bytes[1], bytes[2], bytes[3], bytes[4], bytes[5], bytes[6], bytes[7],
                           bytes[8], bytes[9], bytes[10], bytes[11], bytes[12], bytes[13], bytes[14], bytes[15]))
    }

    /// This device's id, from its identity.
    public static func id(of identity: any DeviceIdentity) -> UUID? { id(installID: identity.installID()) }
}
