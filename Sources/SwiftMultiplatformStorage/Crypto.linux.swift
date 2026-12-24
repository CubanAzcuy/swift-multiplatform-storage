#if os(Linux)
import CSwiftMultiplatformCrypto

/// AES-256-GCM and HMAC-SHA256, from OpenSSL. `seal` returns the ciphertext followed by the 16-byte tag.
enum PlatformCrypto {
    static func seal(_ plain: [UInt8], key: [UInt8], nonce: [UInt8], aad: [UInt8]) throws -> [UInt8] {
        try run(encrypt: true, plain, key: key, nonce: nonce, aad: aad, tag: nil)
    }
    static func open(_ sealed: [UInt8], key: [UInt8], nonce: [UInt8], aad: [UInt8]) throws -> [UInt8] {
        guard sealed.count >= 16 else { throw StorageError.tampered }
        return try run(encrypt: false, [UInt8](sealed.dropLast(16)), key: key, nonce: nonce, aad: aad, tag: [UInt8](sealed.suffix(16)))
    }
    private static func run(encrypt: Bool, _ input: [UInt8], key: [UInt8], nonce: [UInt8], aad: [UInt8], tag: [UInt8]?) throws -> [UInt8] {
        precondition(key.count == 32 && nonce.count == 12)
        guard let c = EVP_CIPHER_CTX_new() else { throw StorageError.platform("OpenSSL") }
        defer { EVP_CIPHER_CTX_free(c) }
        var out = [UInt8](repeating: 0, count: input.count + 16), n: Int32 = 0, last: Int32 = 0
        var ok = EVP_CipherInit_ex(c, EVP_aes_256_gcm(), nil, key, nonce, encrypt ? 1 : 0) == 1
        if !aad.isEmpty { ok = ok && EVP_CipherUpdate(c, nil, &n, aad, Int32(aad.count)) == 1 }
        n = 0
        if !input.isEmpty { ok = ok && EVP_CipherUpdate(c, &out, &n, input, Int32(input.count)) == 1 }
        if var tag { ok = ok && EVP_CIPHER_CTX_ctrl(c, EVP_CTRL_GCM_SET_TAG, 16, &tag) == 1 }
        ok = ok && out.withUnsafeMutableBufferPointer { EVP_CipherFinal_ex(c, $0.baseAddress! + Int(n), &last) } == 1
        guard ok else { throw encrypt ? StorageError.platform("OpenSSL") : StorageError.tampered }
        if encrypt {
            guard out.withUnsafeMutableBytes({ EVP_CIPHER_CTX_ctrl(c, EVP_CTRL_GCM_GET_TAG, 16, $0.baseAddress! + input.count) }) == 1 else { throw StorageError.platform("OpenSSL") }
        } else {
            out.removeLast(16)
        }
        return out
    }
    static func hmacSHA256(key: [UInt8], _ data: [UInt8]) throws -> [UInt8] {
        var out = [UInt8](repeating: 0, count: 32), n: UInt32 = 0
        guard HMAC(EVP_sha256(), key, Int32(key.count), data, data.count, &out, &n) != nil, n == 32 else { throw StorageError.platform("OpenSSL") }
        return out
    }
}
#endif
