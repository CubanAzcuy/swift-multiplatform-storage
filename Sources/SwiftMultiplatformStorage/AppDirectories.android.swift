#if os(Android)
import Android

/// Given once by StorageStart.kt, before any activity.
nonisolated(unsafe) var androidDirectories: AppDirectories?

extension AppDirectories {
    /// The Context's folders. `app` is not used: Android gives every app its own.
    public static func standard(app: String) throws -> AppDirectories {
        guard let d = androidDirectories else { throw StorageError.platform("StorageStart did not run: is it in the merged manifest?") }
        try d.create()
        return d
    }
}
#endif
