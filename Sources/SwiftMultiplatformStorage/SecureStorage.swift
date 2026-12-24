// Small secrets. The platform's vault is `PlatformStorage.secrets(app:)`; tests use `InMemorySecureStorage`.

#if canImport(Darwin)
import Foundation
#else
import SwiftMultiplatformFoundation
#endif

public protocol SecureStorage: Sendable {
    func set(_ value: [UInt8], for key: String) async throws
    func get(_ key: String) async throws -> [UInt8]?
    func delete(_ key: String) async throws
    /// A random key under `alias`, made the first time and the same from then on: for a database or files.
    func getOrCreateWrappedKey(alias: String, byteCount: Int) async throws -> [UInt8]
}

/// Implementations are synchronous; this runs them one at a time, so get-or-create can't make two keys.
protocol SerialSecureStorage: SecureStorage {
    func read(_ key: String) throws -> [UInt8]?
    func write(_ value: [UInt8]?, for key: String) throws
}

private let secretsQueue = DispatchQueue(label: "compose.secrets")

extension SerialSecureStorage {
    private func serial<T: Sendable>(_ body: @escaping @Sendable () throws -> T) async throws -> T {
        try await withCheckedThrowingContinuation { done in secretsQueue.async { done.resume(with: Result(catching: body)) } }
    }
    public func set(_ value: [UInt8], for key: String) async throws { try await serial { try write(value, for: key) } }
    public func get(_ key: String) async throws -> [UInt8]? { try await serial { try read(key) } }
    public func delete(_ key: String) async throws { try await serial { try write(nil, for: key) } }
    public func getOrCreateWrappedKey(alias: String, byteCount: Int) async throws -> [UInt8] {
        try await serial {
            let name = "wrapped-key." + alias
            if let key = try read(name) {
                guard key.count == byteCount else { throw StorageError.corrupt("key \(alias) has \(key.count) bytes, not \(byteCount)") }
                return key
            }
            var random = SystemRandomNumberGenerator()
            let key = (0 ..< byteCount).map { _ in UInt8.random(in: .min ... .max, using: &random) }
            try write(key, for: name)
            return key
        }
    }
}

/// Nothing is kept: for tests and previews.
public final class InMemorySecureStorage: SerialSecureStorage, @unchecked Sendable {
    private var values: [String: [UInt8]] = [:]
    public init() {}
    func read(_ key: String) throws -> [UInt8]? { values[key] }
    func write(_ value: [UInt8]?, for key: String) throws { values[key] = value }
}

enum Unsealed { case value([UInt8]), keyLost, damaged }

/// What protects each value in a `FileSecureStorage`. The name is bound to the value, so two can't be swapped.
protocol SecretSealer: Sendable {
    func seal(_ value: [UInt8], name: String) throws -> [UInt8]
    func open(_ sealed: [UInt8], name: String) throws -> Unsealed
    func reset() throws
}

/// Sealed values in one file.
final class FileSecureStorage: SerialSecureStorage {
    private let path: String
    private let sealer: SecretSealer
    init(path: String, sealer: SecretSealer) { (self.path, self.sealer) = (path, sealer) }

    private func load() throws -> [String: [UInt8]] {
        guard Files.exists(path) else { return [:] }
        var r = ByteReader(try Files.read(path)), values: [String: [UInt8]] = [:]
        while !r.isAtEnd { let name = try r.string(); values[name] = try r.blob() }
        return values
    }

    private func save(_ values: [String: [UInt8]]) throws {
        var w = ByteWriter()
        for (name, value) in values.sorted(by: { $0.key < $1.key }) { w.string(name); w.blob(value) }
        try Files.createDirectory(Files.folder(of: path))
        try Files.write(w.bytes, to: path)
    }

    func read(_ key: String) throws -> [UInt8]? {
        var values = try load()
        guard let sealed = values[key] else { return nil }
        switch try sealer.open(sealed, name: key) {
        case .value(let v): return v
        case .keyLost:     // nothing sealed with it can be read again
            try sealer.reset()
            try Files.delete(path)
        case .damaged:
            values[key] = nil
            try save(values)
        }
        throw StorageError.keyLost(key)
    }

    func write(_ value: [UInt8]?, for key: String) throws {
        var values = try load()
        values[key] = try value.map { try sealer.seal($0, name: key) }
        try save(values)
    }
}
