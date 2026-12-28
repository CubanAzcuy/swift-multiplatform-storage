#if canImport(Darwin)
import Foundation
import Security

public enum PlatformStorage {
    /// The Keychain, on this device only, readable after the first unlock. An AppKit app needs a keychain access group or an app
    /// identifier in its signature for that, as an app from Xcode with a team has; without one its items go to the Mac's file
    /// keychain, which has no such classes. What an earlier version left in the file keychain moves over when it is read.
    public static func secrets(app: String) throws -> SecureStorage {
        #if os(macOS)
        MovingSecureStorage(new: KeychainSecureStorage(service: app, dataProtection: true), old: KeychainSecureStorage(service: app))
        #else
        KeychainSecureStorage(service: app)
        #endif
    }
}

/// The app's signature doesn't allow the data protection keychain.
struct KeychainNotAllowed: Error {}

/// `new` where it may be used, else `old`. A value found only in `old` moves to `new`.
struct MovingSecureStorage<New: SerialSecureStorage, Old: SerialSecureStorage>: SerialSecureStorage {
    let new: New, old: Old
    func read(_ key: String) throws -> [UInt8]? {
        do { if let value = try new.read(key) { return value } } catch is KeychainNotAllowed { return try old.read(key) }
        guard let value = try old.read(key) else { return nil }
        // It leaves the old place only when the new one gives it back.
        if (try? new.write(value, for: key)) != nil, (try? new.read(key)) == value { try? old.write(nil, for: key) }
        return value
    }
    func write(_ value: [UInt8]?, for key: String) throws {
        do { try new.write(value, for: key) } catch is KeychainNotAllowed { return try old.write(value, for: key) }
        try old.write(nil, for: key)       // else a deleted value would come back from there
    }
}

struct KeychainSecureStorage: SerialSecureStorage {
    let service: String
    /// macOS: the keychain iOS has, instead of the file one. Always so elsewhere.
    var dataProtection = false
    private func query(_ key: String) -> [CFString: Any] {
        var q: [CFString: Any] = [kSecClass: kSecClassGenericPassword, kSecAttrService: service, kSecAttrAccount: key]
        if dataProtection { q[kSecUseDataProtectionKeychain] = true }
        return q
    }
    private func check(_ status: OSStatus) throws {
        if status == errSecMissingEntitlement, dataProtection { throw KeychainNotAllowed() }
        guard status == errSecSuccess else { throw StorageError.platform("Keychain error \(status)") }
    }

    func read(_ key: String) throws -> [UInt8]? {
        var q = query(key), out: CFTypeRef?
        q[kSecReturnData] = true
        let status = SecItemCopyMatching(q as CFDictionary, &out)
        if status == errSecItemNotFound { return nil }
        try check(status)
        return [UInt8](out as! Data)
    }

    func write(_ value: [UInt8]?, for key: String) throws {
        guard let value else {
            let status = SecItemDelete(query(key) as CFDictionary)
            if status != errSecItemNotFound { try check(status) }
            return
        }
        let new: [CFString: Any] = [kSecValueData: Data(value), kSecAttrAccessible: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly]
        var status = SecItemUpdate(query(key) as CFDictionary, new as CFDictionary)
        if status == errSecItemNotFound { status = SecItemAdd(query(key).merging(new) { $1 } as CFDictionary, nil) }
        try check(status)
    }
}
#endif
