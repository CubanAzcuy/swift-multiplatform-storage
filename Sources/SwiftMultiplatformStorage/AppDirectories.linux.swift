#if os(Linux)
import Glibc

extension AppDirectories {
    /// The XDG folders. `app` names the app's own folder in each, such as "com.example.notes".
    public static func standard(app: String) throws -> AppDirectories {
        let d = xdg(app: app) { getenv($0).map { String(cString: $0) } }
        try d.create()
        return d
    }

    static func xdg(app: String, _ variable: (String) -> String?) -> AppDirectories {
        let home = variable("HOME") ?? "/"
        // A relative value counts as not set, as the XDG rules say.
        func base(_ name: String, _ usual: String) -> String { variable(name).flatMap { $0.hasPrefix("/") ? $0 : nil } ?? home + usual }
        let data = base("XDG_DATA_HOME", "/.local/share") + "/" + app, cache = base("XDG_CACHE_HOME", "/.cache") + "/" + app
        return AppDirectories(data: data, cache: cache, temp: cache + "/tmp", database: data + "/databases", noBackup: data)
    }
}
#endif
