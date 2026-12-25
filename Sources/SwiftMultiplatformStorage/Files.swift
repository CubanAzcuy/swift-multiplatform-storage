#if canImport(Darwin)
import Darwin
#elseif os(Android)
import Android
#else
import Glibc
#endif

/// Plain POSIX files. Paths are strings, bytes are [UInt8]. These block: call them off the main thread when files are large.
public enum Files {
    public static func exists(_ path: String) -> Bool { access(path, F_OK) == 0 }

    public static func size(_ path: String) throws -> Int {
        var s = stat()
        guard stat(path, &s) == 0 else { throw StorageError.io("stat \(path)", errno) }
        return Int(s.st_size)
    }

    public static func read(_ path: String) throws -> [UInt8] {
        let file = try FileDescriptor(reading: path)
        return try file.read(at: 0, count: file.size())     // of the file that is open: the path may name a newer one by now
    }

    /// Readers see the old bytes or the new ones, never half: temp file, fsync, rename. Only this user can read the file.
    public static func write(_ bytes: [UInt8], to path: String) throws {
        let file = try AtomicFile(path)
        try file.write(bytes)
        try file.commit()
    }

    /// Names in a folder, sorted.
    public static func list(_ folder: String) throws -> [String] {
        guard let d = opendir(folder) else { throw StorageError.io("opendir \(folder)", errno) }
        defer { closedir(d) }
        var names: [String] = []
        while let e = readdir(d) {
            let name = withUnsafeBytes(of: e.pointee.d_name) { String(decoding: $0.prefix { $0 != 0 }, as: UTF8.self) }
            if name != "." && name != ".." { names.append(name) }
        }
        return names.sorted()
    }

    /// A file or an empty folder. Nothing there is fine.
    public static func delete(_ path: String) throws {
        guard remove(path) == 0 || errno == ENOENT else { throw StorageError.io("delete \(path)", errno) }
    }

    /// With the folders above it; new ones are for this user only.
    public static func createDirectory(_ path: String) throws {
        var at = path.hasPrefix("/") ? "" : "."
        for part in path.split(separator: "/") {
            at += "/" + part
            if mkdir(at, 0o700) != 0 && errno != EEXIST { throw StorageError.io("mkdir \(at)", errno) }
        }
    }

    static func folder(of path: String) -> String {
        guard let slash = path.lastIndex(of: "/") else { return "." }
        return slash == path.startIndex ? "/" : String(path[..<slash])
    }
}

final class FileDescriptor {
    let fd: Int32
    init(_ fd: Int32, _ what: String) throws {
        guard fd >= 0 else { throw StorageError.io(what, errno) }
        self.fd = fd
    }
    convenience init(reading path: String) throws { try self.init(open(path, O_RDONLY), "open \(path)") }
    deinit { close(fd) }

    func size() throws -> Int {
        var s = stat()
        guard fstat(fd, &s) == 0 else { throw StorageError.io("fstat", errno) }
        return Int(s.st_size)
    }

    /// Fewer bytes than asked only at the end of the file.
    func read(at offset: Int, count: Int) throws -> [UInt8] {
        try [UInt8](unsafeUninitializedCapacity: count) { b, done in
            done = 0
            while done < count {
                let n = pread(fd, b.baseAddress! + done, count - done, off_t(offset + done))
                if n < 0 && errno == EINTR { continue }
                guard n >= 0 else { throw StorageError.io("read", errno) }
                if n == 0 { break }
                done += n
            }
        }
    }
}

/// A new file that takes its name only when `commit` is called; dropped otherwise.
final class AtomicFile {
    private let path: String, temp: String
    private let file: FileDescriptor
    private var committed = false

    init(_ path: String) throws {
        self.path = path
        temp = path + ".tmp-" + String(UInt64.random(in: .min ... .max), radix: 16)
        file = try FileDescriptor(open(temp, O_WRONLY | O_CREAT | O_EXCL, 0o600), "create \(temp)")
    }
    deinit { if !committed { unlink(temp) } }

    func write(_ bytes: [UInt8]) throws {
        try bytes.withUnsafeBytes { b in
            var done = 0
            while done < b.count {
                #if canImport(Darwin)
                let n = Darwin.write(file.fd, b.baseAddress! + done, b.count - done)
                #elseif os(Android)
                let n = Android.write(file.fd, b.baseAddress! + done, b.count - done)
                #else
                let n = Glibc.write(file.fd, b.baseAddress! + done, b.count - done)
                #endif
                if n < 0 && errno == EINTR { continue }
                guard n >= 0 else { throw StorageError.io("write \(temp)", errno) }
                done += n
            }
        }
    }

    func commit() throws {
        guard fsync(file.fd) == 0 else { throw StorageError.io("fsync \(temp)", errno) }
        guard rename(temp, path) == 0 else { throw StorageError.io("rename \(temp)", errno) }
        committed = true
        // So the new name survives a power cut too. Not every file system allows it.
        if let folder = try? FileDescriptor(reading: Files.folder(of: path)) { _ = fsync(folder.fd) }
    }
}
