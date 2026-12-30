import SwiftMultiplatformKeyValue
import XCTest

final class RecordStoreTests: XCTestCase {
    func testAChangeSeesWhatIsThereAndNilRemoves() async throws {
        let store = InMemoryRecordStore()
        try await store.update("a") { old in (old ?? "") + "1" }
        try await store.update("a") { old in (old ?? "") + "2" }
        let kept = try await store.value(forKey: "a")
        XCTAssertEqual(kept, "12")
        try await store.update("a") { _ in nil }
        let gone = try await store.value(forKey: "a")
        XCTAssertNil(gone)
    }

    func testRemovingByPrefixLeavesTheRest() async throws {
        let store = InMemoryRecordStore()
        for key in ["a\u{1}one", "a\u{1}two", "ab", "b"] { try await store.update(key) { _ in "x" } }
        try await store.remove(prefix: "a\u{1}")
        XCTAssertEqual(store.keys, ["ab", "b"])
        try await store.removeAll()
        XCTAssertEqual(store.keys, [])
    }

    func testARefusedWriteThrowsAndKeepsWhatWasThere() async throws {
        let store = InMemoryRecordStore()
        try await store.update("a") { _ in "old" }
        store.refusesWrites = true
        do {
            try await store.update("a") { _ in "new" }
            XCTFail("it was kept")
        } catch {}
        let kept = try await store.value(forKey: "a")
        XCTAssertEqual(kept, "old")
    }

    /// Many at once lose nothing.
    func testChangesAtOnceAllCount() async throws {
        let store = InMemoryRecordStore()
        await withTaskGroup(of: Void.self) { group in
            for _ in 0 ..< 200 { group.addTask { try? await store.update("n") { old in String((old.flatMap { Int($0) } ?? 0) + 1) } } }
        }
        let count = try await store.value(forKey: "n")
        XCTAssertEqual(count, "200")
    }

    func testATransactionMakesAllOfItsChangesOrNone() async throws {
        let store = InMemoryRecordStore()
        try await store.update("kept/1") { _ in "one" }
        let changes: [RecordChange] = [.update("new") { _ in "two" }, .remove(prefix: "kept/")]

        store.refusesWrites = true
        do {
            try await store.transact(changes)
            XCTFail("the store refused")
        } catch {}
        XCTAssertEqual(store.keys, ["kept/1"])

        store.refusesWrites = false
        try await store.transact(changes)
        XCTAssertEqual(store.keys, ["new"])
    }
}
