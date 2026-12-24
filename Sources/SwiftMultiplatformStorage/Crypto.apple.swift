#if canImport(Darwin)
import CryptoKit
import Foundation

/// AES-256-GCM and HMAC-SHA256, from the platform. `seal` returns the ciphertext followed by the 16-byte tag.
enum PlatformCrypto {
    static func seal(_ plain: [UInt8], key: [UInt8], nonce: [UInt8], aad: [UInt8]) throws -> [UInt8] {
        let box = try AES.GCM.seal(plain, using: SymmetricKey(data: key), nonce: AES.GCM.Nonce(data: nonce), authenticating: aad)
        return [UInt8](box.ciphertext) + [UInt8](box.tag)
    }
    static func open(_ sealed: [UInt8], key: [UInt8], nonce: [UInt8], aad: [UInt8]) throws -> [UInt8] {
        guard sealed.count >= 16 else { throw StorageError.tampered }
        do {
            let box = try AES.GCM.SealedBox(nonce: AES.GCM.Nonce(data: nonce), ciphertext: sealed.dropLast(16), tag: sealed.suffix(16))
            return [UInt8](try AES.GCM.open(box, using: SymmetricKey(data: key), authenticating: aad))
        } catch { throw StorageError.tampered }
    }
    static func hmacSHA256(key: [UInt8], _ data: [UInt8]) throws -> [UInt8] {
        [UInt8](HMAC<SHA256>.authenticationCode(for: data, using: SymmetricKey(data: key)))
    }
}
#endif
