/// Texts by key for what can grow: in a web page IndexedDB (`IndexedDBRecordStore`), in tests memory (`InMemoryRecordStore`).
/// Not for secrets that others on the same device or site must not read.
public protocol RecordStore: Sendable {
    /// nil when there is none.
    func value(forKey key: String) async throws -> String?
    /// Makes all of `changes` or, when it throws, none: also when the program stops half way, and with another tab writing at the same time.
    /// The keys and prefixes of one call must not overlap: in which order overlapping ones apply isn't said.
    func transact(_ changes: [RecordChange]) async throws
}

/// One part of a `transact`.
public enum RecordChange: Sendable {
    /// Reads and writes in one step, so two changes at once don't lose one. The closure gets what is there (nil: nothing) and returns what to
    /// keep (nil: removes it). It must not wait for anything.
    case update(String, @Sendable (String?) -> String?)
    /// Removes every record whose key starts with `prefix`.
    case remove(prefix: String)
}

extension RecordStore {
    public func update(_ key: String, _ change: @escaping @Sendable (String?) -> String?) async throws {
        try await transact([.update(key, change)])
    }

    public func remove(prefix: String) async throws {
        try await transact([.remove(prefix: prefix)])
    }

    public func removeAll() async throws {
        try await transact([.remove(prefix: "")])
    }
}

public struct RecordStoreError: Error, Equatable, Sendable, CustomStringConvertible {
    public let description: String
    public init(_ description: String) { self.description = description }
}

/// For tests and previews: kept until it is let go of.
public final class InMemoryRecordStore: RecordStore, @unchecked Sendable {
    private var records: [String: String] = [:]
    private let lock = RecordLock()
    /// Set it to have writes fail, as a full or switched-off store does.
    public var refusesWrites = false

    public init() {}

    /// Every key there is, in order.
    public var keys: [String] { lock.locked { records.keys.sorted() } }

    public func value(forKey key: String) async throws -> String? { lock.locked { records[key] } }

    public func transact(_ changes: [RecordChange]) async throws {
        try lock.locked {
            var next = records
            for change in changes {
                switch change {
                case .update(let key, let change): next[key] = change(next[key])
                case .remove(let prefix): for key in next.keys where key.utf8.starts(with: prefix.utf8) { next[key] = nil }
                }
            }
            if refusesWrites { throw RecordStoreError("the store refuses writes") }
            records = next
        }
    }
}
