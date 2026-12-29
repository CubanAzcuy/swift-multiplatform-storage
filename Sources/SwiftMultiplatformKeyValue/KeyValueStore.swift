/// A few texts by name, kept by the app: in a web page by the browser. It needs no Foundation and no thread.
/// Not for secrets that others on the same device or site must not read, and not for large data.
public protocol KeyValueStore: Sendable {
    /// nil when there is none, or it can't be read.
    func string(forKey key: String) -> String?
    /// nil removes. False when it was not kept, as when the store is full or switched off; what was there stays.
    @discardableResult
    func set(_ value: String?, forKey key: String) -> Bool
    /// Calls `onChange` after someone else changed the value: another tab. Not after this store's own `set`.
    /// Watches until the observation is cancelled or let go of.
    func observe(_ key: String, _ onChange: @escaping @Sendable () -> Void) -> KeyValueObservation
}

public final class KeyValueObservation: @unchecked Sendable {
    private var stop: (() -> Void)?
    public init(_ stop: @escaping () -> Void) { self.stop = stop }
    public func cancel() {
        stop?()
        stop = nil
    }
    deinit { stop?() }
}

/// For tests and previews: kept until it is let go of. `anotherTab()` is a second view of the same values, as a second tab of a page is.
public final class InMemoryKeyValueStore: KeyValueStore, @unchecked Sendable {
    private final class Shared {
        var values: [String: String] = [:]
        var watchers: [(id: Int, tab: Int, key: String, call: @Sendable () -> Void)] = []
        var tabs = 0, watched = 0
    }

    private let shared: Shared
    private let tab: Int
    /// Set it to have `set` fail, as a full or switched-off store does.
    public var refusesWrites = false

    public convenience init() { self.init(Shared()) }

    private init(_ shared: Shared) {
        self.shared = shared
        shared.tabs += 1
        tab = shared.tabs
    }

    public func anotherTab() -> InMemoryKeyValueStore { InMemoryKeyValueStore(shared) }

    public func string(forKey key: String) -> String? { shared.values[key] }

    @discardableResult
    public func set(_ value: String?, forKey key: String) -> Bool {
        if refusesWrites { return false }
        if shared.values[key] == value { return true }
        shared.values[key] = value
        for watcher in shared.watchers where watcher.key == key && watcher.tab != tab { watcher.call() }
        return true
    }

    public func observe(_ key: String, _ onChange: @escaping @Sendable () -> Void) -> KeyValueObservation {
        shared.watched += 1
        let id = shared.watched
        shared.watchers.append((id, tab, key, onChange))
        return KeyValueObservation { [shared] in shared.watchers.removeAll { $0.id == id } }
    }
}
