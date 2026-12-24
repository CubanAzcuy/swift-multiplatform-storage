#if canImport(Darwin)
import Foundation

extension AppDirectories {
    /// Application Support and Caches, in a folder named `app`.
    public static func standard(app: String) throws -> AppDirectories {
        let f = FileManager.default
        func base(_ d: FileManager.SearchPathDirectory) -> String { f.urls(for: d, in: .userDomainMask)[0].path + "/" + app }
        let data = base(.applicationSupportDirectory), cache = base(.cachesDirectory)
        let d = AppDirectories(data: data, cache: cache, temp: NSTemporaryDirectory() + app, database: data + "/databases", noBackup: data + "/NoBackup")
        try d.create()
        var url = URL(fileURLWithPath: d.noBackup), values = URLResourceValues()
        values.isExcludedFromBackup = true
        try url.setResourceValues(values)
        return d
    }
}
#endif
