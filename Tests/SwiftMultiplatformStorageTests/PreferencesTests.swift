import SwiftMultiplatformRuntime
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

    func testOneStorePerFile() throws {
        XCTAssertTrue(try PreferencesStore.open(path) === PreferencesStore.open(path))
    }

    func testDamagedFileIsNotSilentlyEmptied() throws {
        try Files.createDirectory(folder + "/settings")
        try Files.write(Array("junk".utf8), to: path)
        XCTAssertThrowsError(try PreferencesStore(path: path))
        XCTAssertEqual(try Files.read(path), Array("junk".utf8))
    }
}
