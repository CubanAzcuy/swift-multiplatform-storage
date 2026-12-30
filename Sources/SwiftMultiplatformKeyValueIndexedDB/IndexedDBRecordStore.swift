#if os(WASI)
import JavaScriptKit
import SwiftMultiplatformKeyValue

/// The browser's IndexedDB: one database of `name`, shared by everything on the same origin, so give each app a name of its own.
/// A browser that keeps nothing for the page fails every call with a `RecordStoreError`, never a stop.
public final class IndexedDBRecordStore: RecordStore, @unchecked Sendable {
    private static let table = "records"
    private let name: String
    private var database: JSObject?
    private var opening: [CheckedContinuation<JSObject, any Error>] = []

    public init(name: String) { self.name = name }

    public func value(forKey key: String) async throws -> String? {
        try await transaction("readonly") { table, events, result in
            let get = table.get!(key).object!
            events.on(get, "success") { result.value = get.result.string }
        }
    }

    /// One IndexedDB transaction: the browser keeps all of it or none, and lets no other tab write in between.
    public func transact(_ changes: [RecordChange]) async throws {
        _ = try await transaction("readwrite") { table, events, _ in
            for change in changes {
                switch change {
                case .update(let key, let change):
                    let get = table.get!(key).object!
                    // Written from inside the answer, while the transaction is still open.
                    events.on(get, "success") {
                        if let next = change(get.result.string) { _ = table.put!(next, key) } else { _ = table.delete!(key) }
                    }
                case .remove(let prefix) where prefix.isEmpty:
                    _ = table.clear!()
                case .remove(let prefix):
                    // Keys compare by UTF-16 unit, so this is past everything that starts with the prefix.
                    _ = table.delete!(JSObject.global.IDBKeyRange.object!.bound!(prefix, prefix + "\u{FFFF}"))
                }
            }
        }
    }

    private final class Answer: @unchecked Sendable { var value: String? }

    /// The listeners of one piece of work, let go of together when it is over.
    private final class Events {
        private var closures: [JSClosure] = []

        func on(_ target: JSObject, _ event: String, _ run: @escaping () -> Void) {
            let closure = JSClosure { _ in
                run()
                return .undefined
            }
            closures.append(closure)
            _ = target.addEventListener!(event, closure)
        }

        func release() {
            for closure in closures { closure.release() }
            closures = []
        }
    }

    /// Runs `work` in one transaction and returns once it is committed.
    private func transaction(_ mode: String, _ work: (JSObject, Events, Answer) -> Void) async throws -> String? {
        let database = try await open()
        let answer = Answer()
        guard let transaction = (try? database.throwing.transaction!(Self.table, mode))?.object else {
            // Closed by the browser, as when the site's data is cleared: opened again next time.
            self.database = nil
            throw RecordStoreError("the browser's database can't be used")
        }
        let table = transaction.objectStore!(Self.table).object!
        let events = Events()
        defer { events.release() }
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, any Error>) in
            events.on(transaction, "complete") { continuation.resume() }
            events.on(transaction, "abort") { continuation.resume(throwing: RecordStoreError("the browser didn't keep it: storage may be full")) }
            work(table, events, answer)
        }
        return answer.value
    }

    private func open() async throws -> JSObject {
        if let database { return database }
        return try await withCheckedThrowingContinuation { continuation in
            opening.append(continuation)
            if opening.count > 1 { return }
            let reflect = JSObject.global.Reflect.object!
            // Reading the property is what throws when storage is switched off.
            guard let factory = (try? reflect.throwing.get!(JSObject.global, "indexedDB"))?.object,
                  let request = (try? factory.throwing.open!(name, 1))?.object else { return opened(nil) }
            let events = Events()
            events.on(request, "upgradeneeded") { _ = request.result.object!.createObjectStore!(Self.table) }
            events.on(request, "success") { [self] in
                opened(request.result.object)
                events.release()
            }
            events.on(request, "error") { [self] in
                opened(nil)
                events.release()
            }
        }
    }

    private func opened(_ made: JSObject?) {
        database = made
        if let made {
            // Another tab is deleting or upgrading it: let go. Kept as long as the connection is.
            Events().on(made, "versionchange") { [self] in
                _ = made.close!()
                database = nil
            }
        }
        let waiting = opening
        opening = []
        for continuation in waiting {
            if let made {
                continuation.resume(returning: made)
            } else {
                continuation.resume(throwing: RecordStoreError("the browser keeps nothing for this page"))
            }
        }
    }
}
#endif
