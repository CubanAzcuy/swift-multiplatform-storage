#if os(Android)
import Android
import SwiftMultiplatformFoundation

// The calls between storage/Vault.kt and Swift.

private typealias Env = UnsafeMutablePointer<JNIEnv?>
nonisolated(unsafe) private var vm: UnsafeMutablePointer<JavaVM?>?
nonisolated(unsafe) private var vault: jclass?

@_cdecl("Java_dev_swiftmultiplatform_storage_Vault_start")
public func storageStart(_ e: UnsafeMutablePointer<JNIEnv?>, _ cls: jclass, _ data: jstring, _ cache: jstring, _ noBackup: jstring, _ database: jstring) {
    let f = e.pointee!.pointee
    _ = f.GetJavaVM!(e, &vm)
    vault = f.NewGlobalRef!(e, cls)
    let cache = string(e, cache)
    androidDirectories = AppDirectories(data: string(e, data), cache: cache, temp: cache + "/tmp", database: string(e, database), noBackup: string(e, noBackup))
}

private func string(_ e: Env, _ s: jstring) -> String {
    let f = e.pointee!.pointee, n = f.GetStringLength!(e, s)
    return String(decoding: [UInt16](unsafeUninitializedCapacity: Int(n)) { b, c in f.GetStringRegion!(e, s, 0, n, b.baseAddress!); c = Int(n) }, as: UTF16.self)
}

/// Arguments for one call into Kotlin, on whatever thread; local references are let go of together.
private struct Call {
    let e: Env, f: JNINativeInterface
    func text(_ s: String) -> jvalue { let u = Array(s.utf16); return jvalue(l: u.withUnsafeBufferPointer { f.NewString!(e, $0.baseAddress, jsize($0.count)) }) }
    func bytes(_ b: [UInt8]) -> jvalue {
        let a = f.NewByteArray!(e, jsize(b.count))
        b.withUnsafeBytes { f.SetByteArrayRegion!(e, a, 0, jsize(b.count), $0.bindMemory(to: jbyte.self).baseAddress) }
        return jvalue(l: a)
    }
    func array(_ a: jobject) -> [UInt8] {
        let n = f.GetArrayLength!(e, a)
        return [UInt8](unsafeUninitializedCapacity: Int(n)) { b, c in
            b.withMemoryRebound(to: jbyte.self) { f.GetByteArrayRegion!(e, a, 0, n, $0.baseAddress) }; c = Int(n)
        }
    }
}

/// A static function of Vault that returns a ByteArray or nothing.
private func callVault(_ name: String, _ signature: String, _ arguments: (Call) -> [jvalue]) throws -> [UInt8]? {
    guard let vm, let vault else { throw StorageError.platform("StorageStart did not run: is it in the merged manifest?") }
    var p: UnsafeMutableRawPointer?, attached: Env?
    if vm.pointee!.pointee.GetEnv!(vm, &p, jint(JNI_VERSION_1_6)) != JNI_OK { _ = vm.pointee!.pointee.AttachCurrentThread!(vm, &attached, nil) }
    defer { if attached != nil { _ = vm.pointee!.pointee.DetachCurrentThread!(vm) } }
    let e = attached ?? p!.assumingMemoryBound(to: JNIEnv?.self), f = e.pointee!.pointee
    _ = f.PushLocalFrame!(e, 16)
    defer { _ = f.PopLocalFrame!(e, nil) }
    let call = Call(e: e, f: f)
    guard let id = f.GetStaticMethodID!(e, vault, name, signature) else { f.ExceptionClear!(e); throw StorageError.platform("no Vault.\(name)") }
    let args = arguments(call)
    var result: jobject?
    if signature.hasSuffix("V") { f.CallStaticVoidMethodA!(e, vault, id, args) } else { result = f.CallStaticObjectMethodA!(e, vault, id, args) }
    if f.ExceptionCheck!(e) != 0 {
        let x = f.ExceptionOccurred!(e)
        f.ExceptionClear!(e)
        let toString = f.GetMethodID!(e, f.GetObjectClass!(e, x), "toString", "()Ljava/lang/String;")
        let text = f.CallObjectMethodA!(e, x, toString, nil)
        throw StorageError.platform(text.map { string(e, $0) } ?? "Java exception")
    }
    return result.map(call.array)
}

/// The platform's `Cipher` and `Mac`.
enum PlatformCrypto {
    static func seal(_ plain: [UInt8], key: [UInt8], nonce: [UInt8], aad: [UInt8]) throws -> [UInt8] {
        guard let out = try gcm(true, plain, key, nonce, aad) else { throw StorageError.platform("AES-GCM failed") }
        return out
    }
    static func open(_ sealed: [UInt8], key: [UInt8], nonce: [UInt8], aad: [UInt8]) throws -> [UInt8] {
        guard let out = try gcm(false, sealed, key, nonce, aad) else { throw StorageError.tampered }
        return out
    }
    private static func gcm(_ encrypt: Bool, _ input: [UInt8], _ key: [UInt8], _ nonce: [UInt8], _ aad: [UInt8]) throws -> [UInt8]? {
        try callVault("gcm", "(Z[B[B[B[B)[B") { [jvalue(z: encrypt ? 1 : 0), $0.bytes(key), $0.bytes(nonce), $0.bytes(aad), $0.bytes(input)] }
    }
    static func hmacSHA256(key: [UInt8], _ data: [UInt8]) throws -> [UInt8] {
        try callVault("hmac", "([B[B)[B") { [$0.bytes(key), $0.bytes(data)] } ?? []
    }
}

/// Values sealed by an AES-256-GCM key that never leaves the Android Keystore.
struct KeystoreSealer: SecretSealer {
    let alias: String
    func seal(_ value: [UInt8], name: String) throws -> [UInt8] {
        try callVault("seal", "(Ljava/lang/String;Ljava/lang/String;[B)[B") { [$0.text(alias), $0.text(name), $0.bytes(value)] } ?? []
    }
    func open(_ sealed: [UInt8], name: String) throws -> Unsealed {
        let out = try callVault("open", "(Ljava/lang/String;Ljava/lang/String;[B)[B") { [$0.text(alias), $0.text(name), $0.bytes(sealed)] } ?? []
        switch out.first {
        case 0: return .value([UInt8](out.dropFirst()))
        case 1: return .keyLost
        default: return .damaged
        }
    }
    func reset() throws { _ = try callVault("reset", "(Ljava/lang/String;)V") { [$0.text(alias)] } }
}

public enum PlatformStorage {
    /// Android Keystore (StrongBox when the phone has it) and a file outside backups.
    public static func secrets(app: String) throws -> SecureStorage {
        FileSecureStorage(path: try AppDirectories.standard(app: app).noBackup + "/secrets." + app, sealer: KeystoreSealer(alias: "compose.storage." + app))
    }
}
#endif
