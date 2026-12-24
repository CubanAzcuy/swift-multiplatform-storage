// Typed settings, shaped like androidx.datastore's Preferences.

#if canImport(Darwin)
import Foundation
#else
import SwiftMultiplatformFoundation
#endif
import SwiftMultiplatformRuntime

public enum PreferenceItem: Equatable, Sendable {
    case bool(Bool), int(Int), double(Double), string(String), stringSet(Set<String>), bytes([UInt8])
}

public protocol PreferenceValue: Sendable {
    init?(_ item: PreferenceItem)
    var item: PreferenceItem { get }
}
extension Bool: PreferenceValue {
    public init?(_ item: PreferenceItem) { guard case .bool(let v) = item else { return nil }; self = v }
    public var item: PreferenceItem { .bool(self) }
}
extension Int: PreferenceValue {
    public init?(_ item: PreferenceItem) { guard case .int(let v) = item else { return nil }; self = v }
    public var item: PreferenceItem { .int(self) }
}
extension Double: PreferenceValue {
    public init?(_ item: PreferenceItem) { guard case .double(let v) = item else { return nil }; self = v }
    public var item: PreferenceItem { .double(self) }
}
extension String: PreferenceValue {
    public init?(_ item: PreferenceItem) { guard case .string(let v) = item else { return nil }; self = v }
    public var item: PreferenceItem { .string(self) }
}
extension Set: PreferenceValue where Element == String {
    public init?(_ item: PreferenceItem) { guard case .stringSet(let v) = item else { return nil }; self = v }
    public var item: PreferenceItem { .stringSet(self) }
}
extension Array: PreferenceValue where Element == UInt8 {
    public init?(_ item: PreferenceItem) { guard case .bytes(let v) = item else { return nil }; self = v }
    public var item: PreferenceItem { .bytes(self) }
}

public struct PreferencesKey<Value: PreferenceValue>: Sendable {
    public let name: String
    public init(_ name: String) { self.name = name }
}
public func booleanPreferencesKey(_ name: String) -> PreferencesKey<Bool> { .init(name) }
public func intPreferencesKey(_ name: String) -> PreferencesKey<Int> { .init(name) }
public func doublePreferencesKey(_ name: String) -> PreferencesKey<Double> { .init(name) }
public func stringPreferencesKey(_ name: String) -> PreferencesKey<String> { .init(name) }
public func stringSetPreferencesKey(_ name: String) -> PreferencesKey<Set<String>> { .init(name) }
public func byteArrayPreferencesKey(_ name: String) -> PreferencesKey<[UInt8]> { .init(name) }

public struct Preferences: Equatable, Sendable {
    public private(set) var items: [String: PreferenceItem] = [:]
    public init() {}
    /// nil when the key is not set, or holds another type. Setting nil removes it.
    public subscript<V>(key: PreferencesKey<V>) -> V? {
        get { items[key.name].flatMap(V.init) }
        set { items[key.name] = newValue?.item }
    }
    public mutating func remove(_ name: String) { items[name] = nil }
    public mutating func clear() { items = [:] }

    func encoded() -> [UInt8] {
        var w = ByteWriter()
        w.bytes = Array("MCPF".utf8)
        w.number(UInt8(1)); w.number(UInt32(items.count))
        for (name, item) in items.sorted(by: { $0.key < $1.key }) {
            w.string(name)
            switch item {
            case .bool(let v): w.number(UInt8(1)); w.number(UInt8(v ? 1 : 0))
            case .int(let v): w.number(UInt8(2)); w.number(Int64(v))
            case .double(let v): w.number(UInt8(3)); w.number(v.bitPattern)
            case .string(let v): w.number(UInt8(4)); w.string(v)
            case .stringSet(let v): w.number(UInt8(5)); w.number(UInt32(v.count)); v.sorted().forEach { w.string($0) }
            case .bytes(let v): w.number(UInt8(6)); w.blob(v)
            }
        }
        return w.bytes
    }

    init(encoded bytes: [UInt8]) throws {
        var r = ByteReader(bytes)
        guard try r.take(4).elementsEqual("MCPF".utf8), try r.number(UInt8.self) == 1 else { throw StorageError.corrupt("not a preferences file") }
        for _ in 0 ..< (try r.number(UInt32.self)) {
            let name = try r.string()
            switch try r.number(UInt8.self) {
            case 1: items[name] = .bool(try r.number(UInt8.self) != 0)
            case 2: items[name] = .int(Int(truncatingIfNeeded: try r.number(Int64.self)))
            case 3: items[name] = .double(Double(bitPattern: try r.number()))
            case 4: items[name] = .string(try r.string())
            case 5:
                var set = Set<String>()
                for _ in 0 ..< (try r.number(UInt32.self)) { set.insert(try r.string()) }
                items[name] = .stringSet(set)
            case 6: items[name] = .bytes(try r.blob())
            default: throw StorageError.corrupt("unknown type of \(name)")
            }
        }
        guard r.isAtEnd else { throw StorageError.corrupt("bytes after the end") }
    }
}

/// Settings in one file. `data` is snapshot state: a composable that reads it recomposes after an edit.
public final class PreferencesStore: @unchecked Sendable {
    private let path: String
    private let queue = DispatchQueue(label: "compose.preferences")
    private var latest: Preferences     // only on `queue`
    private let state: MutableState<Preferences>

    private static let lock = NSLock()
    nonisolated(unsafe) private static var stores: [String: PreferencesStore] = [:]

    /// The one store of this file in the process: two would overwrite each other's edits.
    /// A damaged file throws `StorageError.corrupt`; the app decides whether to delete it.
    public static func open(_ path: String) throws -> PreferencesStore {
        lock.lock(); defer { lock.unlock() }
        if let s = stores[path] { return s }
        let s = try PreferencesStore(path: path)
        stores[path] = s
        return s
    }

    init(path: String) throws {
        self.path = path
        try Files.createDirectory(Files.folder(of: path))
        latest = Files.exists(path) ? try Preferences(encoded: Files.read(path)) : Preferences()
        state = mutableStateOf(latest)
    }

    public var data: Preferences { state.value }

    /// Edits run one at a time, each on the result of the one before. Nothing changes if `transform` or the write throws.
    @discardableResult
    public func edit(_ transform: @escaping @Sendable (inout Preferences) throws -> Void) async throws -> Preferences {
        try await withCheckedThrowingContinuation { done in
            queue.async {
                done.resume(with: Result {
                    var next = self.latest
                    try transform(&next)
                    if next != self.latest {
                        try Files.write(next.encoded(), to: self.path)
                        self.latest = next
                        self.state.value = next
                    }
                    return next
                })
            }
        }
    }
}
