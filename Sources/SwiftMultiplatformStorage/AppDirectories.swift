/// Where an app keeps its files. `AppDirectories.standard(app:)` is the platform's; a test makes its own.
public struct AppDirectories: Sendable, Equatable {
    /// Kept until the app is removed.
    public var data: String
    /// The system may empty it.
    public var cache: String
    /// Scratch files.
    public var temp: String
    public var database: String
    /// Kept, but never copied to a backup or a new device: for things tied to this device's keys.
    public var noBackup: String

    public init(data: String, cache: String, temp: String, database: String, noBackup: String) {
        (self.data, self.cache, self.temp, self.database, self.noBackup) = (data, cache, temp, database, noBackup)
    }

    /// Everything under one folder, for tests.
    public init(root: String) {
        self.init(data: root + "/data", cache: root + "/cache", temp: root + "/cache/tmp", database: root + "/data/databases", noBackup: root + "/no_backup")
    }

    public func create() throws {
        for folder in [data, cache, temp, database, noBackup] { try Files.createDirectory(folder) }
    }
}
