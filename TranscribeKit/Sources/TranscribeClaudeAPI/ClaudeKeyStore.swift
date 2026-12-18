import Foundation
import Synchronization
#if canImport(Security)
import Security
#endif

/// Where the user's Claude API key is kept. The real one is the iCloud Keychain (Liam, 2026-12-18: the key syncs to
/// the user's other devices that way, end-to-end encrypted by Apple, never through Transcribe's own iCloud records);
/// tests use `MemoryClaudeKeyStore`.
public protocol ClaudeKeyStore: Sendable {
    func read() -> String?
    /// Throws when the Keychain refused it.
    func save(_ key: String) throws
    func delete()
}

public final class MemoryClaudeKeyStore: ClaudeKeyStore {
    private let value: Mutex<String?>
    public init(_ key: String? = nil) { value = Mutex(key) }
    public func read() -> String? { value.withLock { $0 } }
    public func save(_ key: String) throws { value.withLock { $0 = key } }
    public func delete() { value.withLock { $0 = nil } }
}

#if canImport(Security)
/// A generic password in the data-protection keychain, synchronizable so the iCloud Keychain carries it to the
/// user's other devices signed in to the same Apple Account (when they have iCloud Keychain on). Both apps share it
/// through one keychain access group. Where the build has no such entitlement (local Debug builds, UI tests), the
/// item is kept on this device only. The key is never logged, never written anywhere else, and never synced through
/// Transcribe's own iCloud records.
public final class KeychainClaudeKeyStore: ClaudeKeyStore {
    public static let service = "ai.w2solutions.transcribe.claude-api-key"
    public static let account = "anthropic"

    private let accessGroup: String?

    /// `accessGroup`: "<team>.ai.w2solutions.transcribe.shared", shared by both apps; nil uses the app's default.
    public init(accessGroup: String?) { self.accessGroup = accessGroup }

    private func base(group: Bool, synchronizable: CFTypeRef) -> [String: Any] {
        var q: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: Self.service,
            kSecAttrAccount as String: Self.account,
            kSecAttrSynchronizable as String: synchronizable,
            kSecUseDataProtectionKeychain as String: true,
        ]
        if group, let accessGroup { q[kSecAttrAccessGroup as String] = accessGroup }
        return q
    }

    public func read() -> String? {
        for group in [true, false] {
            var q = base(group: group, synchronizable: kSecAttrSynchronizableAny)
            q[kSecReturnData as String] = true
            q[kSecMatchLimit as String] = kSecMatchLimitOne
            var out: CFTypeRef?
            if SecItemCopyMatching(q as CFDictionary, &out) == errSecSuccess, let data = out as? Data,
               let key = String(data: data, encoding: .utf8), !key.isEmpty {
                return key
            }
            if accessGroup == nil { break }
        }
        return nil
    }

    public func save(_ key: String) throws {
        delete()
        let data = Data(key.utf8)
        // Synced first; then, without the shared group's entitlement, this device only.
        let attempts: [(group: Bool, sync: Bool)] = [(true, true), (false, true), (false, false)]
        var last: OSStatus = errSecParam
        for attempt in attempts {
            if attempt.group && accessGroup == nil { continue }
            var q = base(group: attempt.group, synchronizable: attempt.sync ? kCFBooleanTrue : kCFBooleanFalse)
            q[kSecValueData as String] = data
            q[kSecAttrAccessible as String] = attempt.sync
                ? kSecAttrAccessibleAfterFirstUnlock : kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
            q[kSecAttrLabel as String] = "Transcribe: Claude API key"
            last = SecItemAdd(q as CFDictionary, nil)
            if last == errSecSuccess { return }
            if last != errSecMissingEntitlement && last != errSecNotAvailable && last != errSecParam { break }
        }
        throw NSError(domain: NSOSStatusErrorDomain, code: Int(last))
    }

    /// Deletes it here and, for a synced item, on every device.
    public func delete() {
        for group in [true, false] {
            if group && accessGroup == nil { continue }
            SecItemDelete(base(group: group, synchronizable: kSecAttrSynchronizableAny) as CFDictionary)
        }
    }
}
#endif
