#if os(Linux)
/// WEAKER than the other platforms: secrets are NOT encrypted. They are in a file that only this user can read (mode 0600),
/// so any program of the same user, or anyone with the disk, can read them. The Secret Service (GNOME Keyring, KWallet)
/// is not used yet.
struct PlainSealer: SecretSealer {
    func seal(_ value: [UInt8], name: String) throws -> [UInt8] { value }
    func open(_ sealed: [UInt8], name: String) throws -> Unsealed { .value(sealed) }
    func reset() throws {}
}

public enum PlatformStorage {
    /// See `PlainSealer`: protected by file permissions only.
    public static func secrets(app: String) throws -> SecureStorage {
        FileSecureStorage(path: try AppDirectories.standard(app: app).noBackup + "/secrets", sealer: PlainSealer())
    }
}
#endif
