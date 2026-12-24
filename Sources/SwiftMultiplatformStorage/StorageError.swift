public enum StorageError: Error, Equatable, Sendable {
    /// A file call failed: what was tried, and errno.
    case io(String, Int32)
    /// The file is not what this code wrote.
    case corrupt(String)
    /// Encrypted data didn't pass authentication: changed, cut off, or the wrong key.
    case tampered
    /// The key that protected this secret is gone. The unusable data was removed; the next call starts afresh.
    case keyLost(String)
    case platform(String)
}
