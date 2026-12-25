#if canImport(Darwin)
import Foundation

extension AppDirectories {
    /// Application Support and Caches, in a folder named `app`. Apple TV lets an app write to Caches only, and may empty it while the
    /// app is not running: nothing is kept for sure there.
    public static func standard(app: String) throws -> AppDirectories {
        let f = FileManager.default
        func base(_ d: FileManager.SearchPathDirectory) -> String { f.urls(for: d, in: .userDomainMask)[0].path + "/" + app }
        let cache = base(.cachesDirectory)
        #if os(tvOS)
        let data = cache + "/data"
        #else
        let data = base(.applicationSupportDirectory)
        #endif
        let d = AppDirectories(data: data, cache: cache, temp: NSTemporaryDirectory() + app, database: data + "/databases", noBackup: data + "/NoBackup")
        try d.create()
        var url = URL(fileURLWithPath: d.noBackup), values = URLResourceValues()
        values.isExcludedFromBackup = true
        try url.setResourceValues(values)
        return d
    }
}
#endif
