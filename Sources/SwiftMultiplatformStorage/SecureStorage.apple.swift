#if canImport(Darwin)
import Foundation
import Security

public enum PlatformStorage {
    /// The Keychain, on this device only, readable after the first unlock. (An AppKit app's items go to the Mac's file
    /// keychain, which has no such classes.)
    public static func secrets(app: String) throws -> SecureStorage { KeychainSecureStorage(service: app) }
}

struct KeychainSecureStorage: SerialSecureStorage {
    let service: String
    private func query(_ key: String) -> [CFString: Any] { [kSecClass: kSecClassGenericPassword, kSecAttrService: service, kSecAttrAccount: key] }
    private func check(_ status: OSStatus) throws {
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
