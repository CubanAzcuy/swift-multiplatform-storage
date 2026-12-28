#if os(Android)
import Android
#endif
import XCTest
@testable import SwiftMultiplatformStorage

/// Binds the name the way the Keystore one does, and can lose its key.
private final class TestSealer: SecretSealer, @unchecked Sendable {
    var generation: UInt8 = 0
    var lost = false
    var resets = 0
    func seal(_ value: [UInt8], name: String) throws -> [UInt8] { head(name) + value.map { $0 ^ 0x5a } }
    func open(_ sealed: [UInt8], name: String) throws -> Unsealed {
        if lost { return .keyLost }
        let head = head(name)
        return sealed.starts(with: head) ? .value(sealed.dropFirst(head.count).map { $0 ^ 0x5a }) : .damaged
    }
    func reset() throws { resets += 1; lost = false }
    private func head(_ name: String) -> [UInt8] { [generation, UInt8(truncatingIfNeeded: name.utf8.count)] + Array(name.utf8) }
}

final class SecureStorageTests: FolderTestCase {
    private func check(_ s: SecureStorage) async throws {
        var got = try await s.get("a")
        XCTAssertNil(got)
        try await s.set([1, 2, 3], for: "a")
        try await s.set([], for: "empty")
        try await s.set([4], for: "a")
        got = try await s.get("a")
        XCTAssertEqual(got, [4])
        got = try await s.get("empty")
        XCTAssertEqual(got, [])
        try await s.delete("a")
        try await s.delete("a")
        got = try await s.get("a")
        XCTAssertNil(got)
        let keys = try await withThrowingTaskGroup(of: [UInt8].self) { group in
            for _ in 0 ..< 20 { group.addTask { try await s.getOrCreateWrappedKey(alias: "db", byteCount: 32) } }
            return try await group.reduce(into: Set<[UInt8]>()) { $0.insert($1) }
        }
        XCTAssertEqual(keys.count, 1, "one key, whoever asks first")
        XCTAssertEqual(keys.first?.count, 32)
        try await s.delete("wrapped-key.db")
        try await s.delete("empty")
    }

    #if canImport(Darwin)
    /// A keychain the app's signature doesn't allow.
    private struct Forbidden: SerialSecureStorage {
        func read(_ key: String) throws -> [UInt8]? { throw KeychainNotAllowed() }
        func write(_ value: [UInt8]?, for key: String) throws { throw KeychainNotAllowed() }
    }
    /// Loses what it is given.
    private struct Forgetful: SerialSecureStorage {
        func read(_ key: String) throws -> [UInt8]? { nil }
        func write(_ value: [UInt8]?, for key: String) throws {}
    }

    func testValuesMoveToTheNewKeychain() async throws {
        let old = InMemorySecureStorage(), new = InMemorySecureStorage(), s = MovingSecureStorage(new: new, old: old)
        try await check(s)
        try await old.set([7], for: "login")
        try await old.set([8], for: "other")
        var got = try await s.get("login")
        XCTAssertEqual(got, [7])
        XCTAssertEqual(try new.read("login"), [7])
        XCTAssertNil(try old.read("login"))
        try await s.delete("other")
        got = try await s.get("other")
        XCTAssertNil(got, "a deleted value doesn't come back from the old place")
        try await old.set([1], for: "both")
        try await s.set([2], for: "both")
        got = try await s.get("both")
        XCTAssertEqual(got, [2])
    }

    func testTheOldKeychainStaysWhereTheNewOneCannotBeUsed() async throws {
        let old = InMemorySecureStorage()
        try await check(MovingSecureStorage(new: Forbidden(), old: old))
        try await old.set([7], for: "login")
        let got = try await MovingSecureStorage(new: Forgetful(), old: old).get("login")
        XCTAssertEqual(got, [7])
        XCTAssertEqual(try old.read("login"), [7], "nothing leaves the old place before the new one has it")
    }
    #endif

    #if os(Linux)
    /// The app's own store as `PlatformStorage` gives it: a file of the user's alone, which a second look reads back.
    func testTheAppsOwnSecrets() async throws {
        setenv("XDG_DATA_HOME", folder, 1)
        defer { unsetenv("XDG_DATA_HOME") }
        let app = "dev.swiftmultiplatform.test"
        let s = try PlatformStorage.secrets(app: app)
        try await check(s)
        try await s.set(Array("hello".utf8), for: "k")
        let again = try await PlatformStorage.secrets(app: app).get("k")
        XCTAssertEqual(again, Array("hello".utf8))
        XCTAssertTrue(FileManager.default.fileExists(atPath: folder + "/" + app), "in the folder XDG names")
        let other = try await PlatformStorage.secrets(app: app + "-other").get("k")
        XCTAssertNil(other, "another app has its own")
        try await s.delete("k")
    }
    #endif

    func testInMemory() async throws { try await check(InMemorySecureStorage()) }

    func testFile() async throws {
        let path = folder + "/sub/secrets"
        try await check(FileSecureStorage(path: path, sealer: TestSealer()))
        let s = FileSecureStorage(path: path, sealer: TestSealer())
        try await s.set(Array("hello".utf8), for: "k")
        let got = try await FileSecureStorage(path: path, sealer: TestSealer()).get("k")
        XCTAssertEqual(got, Array("hello".utf8))
        XCTAssertNil(String(decoding: try Files.read(path), as: UTF8.self).range(of: "hello"), "sealed in the file")
        var mode = stat()
        XCTAssertEqual(stat(path, &mode), 0)
        XCTAssertEqual(Int(mode.st_mode) & 0o777, 0o600)
    }

    private func expectLost(_ s: SecureStorage, _ key: String) async throws {
        do { _ = try await s.get(key); XCTFail("should have thrown") }
        catch { XCTAssertEqual(error as? StorageError, .keyLost(key)) }
    }

    func testInvalidatedKeyRecovers() async throws {
        let sealer = TestSealer()
        let s = FileSecureStorage(path: folder + "/secrets", sealer: sealer)
        try await s.set([1], for: "a")
        try await s.set([2], for: "b")
        sealer.lost = true
        try await expectLost(s, "a")
        XCTAssertEqual(sealer.resets, 1)
        let b = try await s.get("b")
        XCTAssertNil(b, "sealed with the lost key too")
        try await s.set([3], for: "a")
        let a = try await s.get("a")
        XCTAssertEqual(a, [3])
    }

    func testDamagedValueLosesOnlyItself() async throws {
        let sealer = TestSealer()
        let s = FileSecureStorage(path: folder + "/secrets", sealer: sealer)
        try await s.set([1], for: "old")
        sealer.generation = 1
        try await s.set([2], for: "new")
        try await expectLost(s, "old")
        let old = try await s.get("old"), new = try await s.get("new")
        XCTAssertNil(old)
        XCTAssertEqual(new, [2])
    }

    func testAKeyOfAnotherLengthAndACutOffSecretsFile() async throws {
        let path = folder + "/secrets", s = FileSecureStorage(path: path, sealer: TestSealer())
        let key = try await s.getOrCreateWrappedKey(alias: "db", byteCount: 32)
        let again = try await FileSecureStorage(path: path, sealer: TestSealer()).getOrCreateWrappedKey(alias: "db", byteCount: 32)
        XCTAssertEqual(again, key, "kept")
        do { _ = try await s.getOrCreateWrappedKey(alias: "db", byteCount: 16); XCTFail() }
        catch { guard case .corrupt = error as? StorageError else { return XCTFail("\(error)") } }
        let cut = Array(try Files.read(path).dropLast())
        try Files.write(cut, to: path)
        do { try await s.set([1], for: "a"); XCTFail("set over a cut off file") } catch {}
        XCTAssertEqual(try Files.read(path), cut, "not overwritten")
    }

    #if canImport(Darwin)
    func testKeychain() async throws {
        let s = try PlatformStorage.secrets(app: "dev.swiftmultiplatform.test." + String(UInt64.random(in: .min ... .max), radix: 16))
        try await check(s)
    }
    #endif

    #if os(Linux)
    func testXdgFolders() {
        let d = AppDirectories.xdg(app: "x") { ["HOME": "/h", "XDG_CACHE_HOME": "/c", "XDG_DATA_HOME": "relative"][$0] }
        XCTAssertEqual(d.data, "/h/.local/share/x")
        XCTAssertEqual(d.cache, "/c/x")
        XCTAssertEqual(d.temp, "/c/x/tmp")
        XCTAssertEqual(d.database, "/h/.local/share/x/databases")
    }
    #endif
}

final class FilesTests: FolderTestCase {
    func testFiles() throws {
        let d = AppDirectories(root: folder)
        try d.create()
        try d.create()
        let p = d.data + "/a"
        try Files.write([1, 2, 3], to: p)
        try Files.write([4, 5], to: p)
        XCTAssertEqual(try Files.read(p), [4, 5])
        XCTAssertEqual(try Files.size(p), 2)
        XCTAssertEqual(try Files.list(d.data), ["a", "databases"])
        try Files.delete(p)
        try Files.delete(p)
        XCTAssertFalse(Files.exists(p))
        XCTAssertThrowsError(try Files.read(p))
        XCTAssertThrowsError(try Files.write([], to: folder + "/no/such/file"))
    }
}
