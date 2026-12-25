@testable import SwiftMultiplatformRuntime
import XCTest
@testable import SwiftMultiplatformStorage

private let launches = intPreferencesKey("launches"), userName = stringPreferencesKey("name"), dark = booleanPreferencesKey("dark")
private let scale = doublePreferencesKey("scale"), tags = stringSetPreferencesKey("tags"), blob = byteArrayPreferencesKey("blob")

final class PreferencesTests: FolderTestCase {
    var path: String { folder + "/settings/a" }

    func testRoundTripOfEveryType() async throws {
        let s = try PreferencesStore(path: path)
        try await s.edit { p in
            p[launches] = -3; p[userName] = "Åsa 👋"; p[dark] = true; p[scale] = 1.25; p[tags] = ["b", "a"]; p[blob] = [0, 255]
        }
        let again = try PreferencesStore(path: path).data
        XCTAssertEqual(again, s.data)
        XCTAssertEqual(again[launches], -3)
        XCTAssertEqual(again[userName], "Åsa 👋")
        XCTAssertEqual(again[dark], true)
        XCTAssertEqual(again[scale], 1.25)
        XCTAssertEqual(again[tags], ["a", "b"])
        XCTAssertEqual(again[blob], [0, 255])
        XCTAssertNil(again[intPreferencesKey("name")], "another type")
        try await s.edit { $0[userName] = nil }
        XCTAssertNil(try PreferencesStore(path: path).data[userName])
    }

    func testConcurrentEditsAllCount() async throws {
        let s = try PreferencesStore(path: path)
        try await withThrowingTaskGroup(of: Void.self) { group in
            for _ in 0 ..< 200 { group.addTask { try await s.edit { $0[launches] = ($0[launches] ?? 0) + 1 } } }
            try await group.waitForAll()
        }
        XCTAssertEqual(s.data[launches], 200)
        XCTAssertEqual(try PreferencesStore(path: path).data[launches], 200)
    }

    func testFailedEditChangesNothing() async throws {
        let s = try PreferencesStore(path: path)
        try await s.edit { $0[launches] = 1 }
        struct No: Error {}
        do { try await s.edit { $0[launches] = 2; throw No() }; XCTFail() } catch is No {}
        XCTAssertEqual(s.data[launches], 1)
    }

    func testReadsAreObserved() async throws {
        let s = try PreferencesStore(path: path)
        var read: [AnyObject] = []
        _ = Snapshot.observe(readObserver: { read.append($0 as AnyObject) }) { s.data }
        XCTAssertEqual(read.count, 1)
    }

    @MainActor func testAnEditIsAnnouncedToWhoRead() async throws {     // notifications are delivered on the main thread
        let s = try PreferencesStore(path: path)
        var read: [AnyObject] = [], changed: Set<ObjectIdentifier> = []
        _ = Snapshot.observe(readObserver: { read.append($0 as AnyObject) }) { s.data }
        let watch = Snapshot.registerApplyObserver { (set: Set<ObjectIdentifier>) in changed.formUnion(set) }
        defer { watch.dispose() }
        try await s.edit { $0[launches] = 1 }
        Snapshot.sendApplyNotifications()
        XCTAssertTrue(read.contains { changed.contains(ObjectIdentifier($0)) })
    }

    func testOneStorePerFile() throws {
        XCTAssertTrue(try PreferencesStore.open(path) === PreferencesStore.open(path))
    }

    func testDamagedFileIsNotSilentlyEmptied() throws {
        try Files.createDirectory(folder + "/settings")
        try Files.write(Array("junk".utf8), to: path)
        XCTAssertThrowsError(try PreferencesStore(path: path))
        XCTAssertEqual(try Files.read(path), Array("junk".utf8))
    }

    func testAFailedWriteAndACutOffFile() async throws {
        let s = try PreferencesStore(path: path)
        try await s.edit { $0[launches] = 1 }
        let good = try Files.read(path)
        for bad in [Array(good.dropLast()), good + [0]] {
            try Files.write(bad, to: folder + "/cut")
            XCTAssertThrowsError(try PreferencesStore(path: folder + "/cut"), "\(bad.count) bytes of \(good.count)")
        }
        // A folder where the file was: the write fails, and memory keeps the old value.
        try FileManager.default.removeItem(atPath: path)
        try FileManager.default.createDirectory(atPath: path + "/in-the-way", withIntermediateDirectories: true)
        do { try await s.edit { $0[launches] = 2 }; XCTFail("written over a folder") } catch {}
        XCTAssertEqual(s.data[launches], 1)
    }
}
