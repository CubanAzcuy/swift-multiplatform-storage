#if os(WASI)
import JavaScriptKit

/// The browser's `localStorage`. It is shared by everything on the same origin (scheme, host and port), so give each app a `prefix` of its own.
///
/// A browser that keeps nothing for the page (storage switched off, a sandboxed frame) throws on every access, and a full one on writing;
/// here both are a nil or a false, never a stop.
public final class BrowserKeyValueStore: KeyValueStore, @unchecked Sendable {
    private let prefix: String

    public init(prefix: String) { self.prefix = prefix }

    /// Asked for each time: reading the property is what throws when storage is switched off.
    private var storage: JSObject? {
        let reflect = JSObject.global.Reflect.object!
        return (try? reflect.throwing.get!(JSObject.global, "localStorage"))?.object
    }

    public func string(forKey key: String) -> String? {
        guard let storage else { return nil }
        return (try? storage.throwing.getItem!(prefix + key))?.string
    }

    @discardableResult
    public func set(_ value: String?, forKey key: String) -> Bool {
        guard let storage else { return false }
        do {
            if let value { _ = try storage.throwing.setItem!(prefix + key, value) } else { _ = try storage.throwing.removeItem!(prefix + key) }
            return true
        } catch { return false }
    }

    public func observe(_ key: String, _ onChange: @escaping @Sendable () -> Void) -> KeyValueObservation {
        let name = prefix + key
        // The browser tells every other page of this origin, never the one that wrote. A nil key means all was cleared.
        let changed = JSClosure { arguments in
            let changedKey = arguments.first?.object?.key
            if changedKey == nil || changedKey!.isNull || changedKey!.string == name { onChange() }
            return .undefined
        }
        // A page that comes back from the back button's cache may have missed changes.
        let shown = JSClosure { arguments in
            if arguments.first?.object?.persisted.boolean == true { onChange() }
            return .undefined
        }
        _ = JSObject.global.addEventListener!("storage", changed)
        _ = JSObject.global.addEventListener!("pageshow", shown)
        return KeyValueObservation {
            _ = JSObject.global.removeEventListener!("storage", changed)
            _ = JSObject.global.removeEventListener!("pageshow", shown)
        }
    }
}
#endif
