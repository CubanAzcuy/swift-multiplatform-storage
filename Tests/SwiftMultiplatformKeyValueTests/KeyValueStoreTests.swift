import SwiftMultiplatformKeyValue
import XCTest

final class KeyValueStoreTests: XCTestCase {
    private final class Count: @unchecked Sendable { var value = 0 }

    func testWhatIsSetIsThere_andNilTakesItAway() {
        let store = InMemoryKeyValueStore()
        XCTAssertNil(store.string(forKey: "a"))
        XCTAssertTrue(store.set("1", forKey: "a"))
        XCTAssertEqual(store.string(forKey: "a"), "1")
        XCTAssertTrue(store.set(nil, forKey: "a"))
        XCTAssertNil(store.string(forKey: "a"))
    }

    func testARefusedWrite_leavesWhatWasThere() {
        let store = InMemoryKeyValueStore()
        store.set("1", forKey: "a")
        store.refusesWrites = true
        XCTAssertFalse(store.set("2", forKey: "a"))
        XCTAssertEqual(store.string(forKey: "a"), "1")
    }

    func testAnotherTabIsTold_thisOneIsNot() {
        let here = InMemoryKeyValueStore(), there = here.anotherTab(), heard = Count(), own = Count()
        var watching: KeyValueObservation? = here.observe("a") { heard.value += 1 }
        let mine = there.observe("a") { own.value += 1 }
        there.set("1", forKey: "a")
        there.set("1", forKey: "b")
        XCTAssertEqual([heard.value, own.value], [1, 0])
        XCTAssertEqual(here.string(forKey: "a"), "1")
        watching?.cancel()
        watching = nil
        there.set("2", forKey: "a")
        XCTAssertEqual(heard.value, 1)
        mine.cancel()
    }
}
