// Large files, encrypted in chunks so any part can be read without the rest.
//
// Header (27 bytes): "MCEF", version u16 = 1, algorithm u8 = 1 (AES-256-GCM), chunk size u32, 16 random bytes.
// Then each chunk of 64 KiB as ciphertext and 16-byte tag; the last may be shorter (empty only in an empty file).
// The file's key is HMAC-SHA256(master key, label and header), so every file has its own and a changed header opens nothing.
// A chunk's nonce is its index; its AAD is the index and whether it is the last, so chunks can't be swapped, dropped or cut off.

private let headerSize = 27

public struct EncryptedFileStore: Sendable {
    public static let chunkSize = 65536
    private let key: [UInt8]

    /// A 32-byte key, such as from `SecureStorage.getOrCreateWrappedKey`.
    public init(key: [UInt8]) {
        precondition(key.count == 32, "the key is 32 bytes")
        self.key = key
    }
    public init(secrets: SecureStorage, alias: String = "files") async throws {
        self.init(key: try await secrets.getOrCreateWrappedKey(alias: alias, byteCount: 32))
    }

    /// The file appears, or is replaced, when `finish` is called.
    public func writer(to path: String) throws -> EncryptedFileWriter {
        var w = ByteWriter()
        w.bytes = Array("MCEF".utf8)
        w.number(UInt16(1)); w.number(UInt8(1)); w.number(UInt32(Self.chunkSize))
        var random = SystemRandomNumberGenerator()
        w.number(random.next() as UInt64); w.number(random.next() as UInt64)
        let file = try AtomicFile(path)
        try file.write(w.bytes)
        return EncryptedFileWriter(file, key: try fileKey(header: w.bytes))
    }

    public func reader(_ path: String) throws -> EncryptedFileReader {
        let file = try FileDescriptor(reading: path), size = try file.size()      // of the file that is open: a writer may rename over the path
        let header = try file.read(at: 0, count: headerSize)
        var r = ByteReader(header)
        guard header.count == headerSize, try r.take(4).elementsEqual("MCEF".utf8), try r.number(UInt16.self) == 1,
              try r.number(UInt8.self) == 1, try r.number(UInt32.self) == UInt32(Self.chunkSize) else { throw StorageError.corrupt("not an encrypted file: \(path)") }
        return try EncryptedFileReader(file, key: fileKey(header: header), fileSize: size)
    }

    public func write(_ bytes: [UInt8], to path: String) throws {
        let w = try writer(to: path)
        try w.write(bytes)
        try w.finish()
    }
    public func read(_ path: String) throws -> [UInt8] {
        let r = try reader(path)
        return try r.read(at: 0, count: r.size)
    }

    private func fileKey(header: [UInt8]) throws -> [UInt8] { try PlatformCrypto.hmacSHA256(key: key, Array("SwiftMultiplatform encrypted file".utf8) + header) }
}

private func nonce(_ index: Int) -> [UInt8] { var w = ByteWriter(); w.number(UInt32(0)); w.number(UInt64(index)); return w.bytes }
private func aad(_ index: Int, last: Bool) -> [UInt8] { var w = ByteWriter(); w.number(UInt64(index)); w.number(UInt8(last ? 1 : 0)); return w.bytes }

public final class EncryptedFileWriter {
    private let file: AtomicFile
    private let key: [UInt8]
    private var waiting: [UInt8] = []     // at most one chunk: the last isn't known before `finish`
    private var index = 0
    private var finished = false

    init(_ file: AtomicFile, key: [UInt8]) { (self.file, self.key) = (file, key) }

    public func write<C: Collection>(_ bytes: C) throws where C.Element == UInt8 {
        precondition(!finished, "written after finish")
        var rest = bytes[...]
        while !rest.isEmpty {
            if waiting.count == EncryptedFileStore.chunkSize { try flush(last: false) }
            let part = rest.prefix(EncryptedFileStore.chunkSize - waiting.count)
            waiting.append(contentsOf: part)
            rest = rest.dropFirst(part.count)
        }
    }

    public func finish() throws {
        precondition(!finished, "finished twice")
        try flush(last: true)
        try file.commit()
        finished = true
    }

    private func flush(last: Bool) throws {
        try file.write(PlatformCrypto.seal(waiting, key: key, nonce: nonce(index), aad: aad(index, last: last)))
        waiting.removeAll(keepingCapacity: true)
        index += 1
    }
}

/// Use from one thread at a time.
public final class EncryptedFileReader {
    /// Bytes of plain content.
    public let size: Int
    private let file: FileDescriptor
    private let key: [UInt8]
    private let chunks: Int, fileSize: Int
    private var cached: (index: Int, bytes: [UInt8]) = (-1, [])

    init(_ file: FileDescriptor, key: [UInt8], fileSize: Int) throws {
        let sealed = EncryptedFileStore.chunkSize + 16, body = fileSize - headerSize
        chunks = (body + sealed - 1) / sealed
        guard chunks > 0, body - (chunks - 1) * sealed >= 16 else { throw StorageError.tampered }
        (self.file, self.key, self.fileSize) = (file, key, fileSize)
        size = body - chunks * 16
        _ = try chunk(chunks - 1)     // proves the end, and so `size`
    }

    /// Any part; shorter than asked at the end. Only the chunks it touches are read and decrypted.
    public func read(at offset: Int, count: Int) throws -> [UInt8] {
        precondition(offset >= 0 && count >= 0)
        var at = offset
        let end = offset >= size ? offset : offset + min(count, size - offset)
        var out: [UInt8] = []
        out.reserveCapacity(end - at)
        while at < end {
            let index = at / EncryptedFileStore.chunkSize, start = at % EncryptedFileStore.chunkSize
            let bytes = try chunk(index)
            let n = min(bytes.count - start, end - at)
            out.append(contentsOf: bytes[start ..< start + n])
            at += n
        }
        return out
    }

    private func chunk(_ index: Int) throws -> [UInt8] {
        if cached.index == index { return cached.bytes }
        let sealed = EncryptedFileStore.chunkSize + 16, offset = headerSize + index * sealed
        let bytes = try file.read(at: offset, count: min(sealed, fileSize - offset))
        let plain = try PlatformCrypto.open(bytes, key: key, nonce: nonce(index), aad: aad(index, last: index == chunks - 1))
        cached = (index, plain)
        return plain
    }
}
