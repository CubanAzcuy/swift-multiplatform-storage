import XCTest
@testable import SwiftMultiplatformStorage

/// A folder of its own for one test.
class FolderTestCase: XCTestCase {
    var folder = ""
    override func setUpWithError() throws {
        folder = NSTemporaryDirectory() + "compose-storage-" + String(UInt64.random(in: .min ... .max), radix: 16)
        try Files.createDirectory(folder)
    }
    override func tearDown() { try? FileManager.default.removeItem(atPath: folder) }
}

private let chunk = EncryptedFileStore.chunkSize, sealed = EncryptedFileStore.chunkSize + 16, header = 27

private func bytes(_ count: Int, seed: UInt64 = 1) -> [UInt8] {
    var x = seed
    return (0 ..< count).map { _ in x = x &* 6364136223846793005 &+ 1442695040888963407; return UInt8(truncatingIfNeeded: x >> 56) }
}

final class EncryptedFileStoreTests: FolderTestCase {
    let store = EncryptedFileStore(key: [UInt8](repeating: 7, count: 32))
    var path: String { folder + "/file" }

    func testRoundTripAtChunkEdges() throws {
        for n in [0, 1, 100, chunk - 1, chunk, chunk + 1, 3 * chunk, 3 * chunk + 5] {
            let plain = bytes(n)
            try store.write(plain, to: path)
            XCTAssertEqual(try store.reader(path).size, n)
            XCTAssertEqual(try store.read(path), plain, "\(n) bytes")
            XCTAssertEqual(try Files.size(path), header + n + max(1, (n + chunk - 1) / chunk) * 16)
        }
    }

    func testWrittenInPieces() throws {
        let plain = bytes(5 * chunk + 123)
        let w = try store.writer(to: path)
        var at = 0, step = 1
        while at < plain.count {
            try w.write(plain[at ..< min(plain.count, at + step)])
            at += step
            step = step * 3 + 1
        }
        XCTAssertFalse(Files.exists(path), "nothing until finish")
        try w.finish()
        XCTAssertEqual(try store.read(path), plain)
    }

    func testUnfinishedWriterLeavesNothing() throws {
        do { try store.writer(to: path).write(bytes(2 * chunk)) }
        XCTAssertEqual(try Files.list(folder), [])
    }

    func testSeeking() throws {
        let plain = bytes(4 * chunk + 999)
        try store.write(plain, to: path)
        let r = try store.reader(path)
        var random = SystemRandomNumberGenerator()
        for _ in 0 ..< 300 {
            let at = Int.random(in: 0 ... plain.count + 10, using: &random), n = Int.random(in: 0 ... 2 * chunk, using: &random)
            XCTAssertEqual(try r.read(at: at, count: n), Array(plain.dropFirst(at).prefix(n)), "at \(at) count \(n)")
        }
        XCTAssertEqual(try r.read(at: chunk - 1, count: 2), Array(plain[chunk - 1 ... chunk]))
        XCTAssertEqual(try r.read(at: plain.count - 1, count: .max), [plain.last!])
    }

    private func expectTampered(_ changed: [UInt8], _ message: String, file: StaticString = #filePath, line: UInt = #line) throws {
        try Files.write(changed, to: path)
        XCTAssertThrowsError(try store.read(path), message, file: file, line: line) {
            let e = $0 as? StorageError
            if case .corrupt = e { return }
            XCTAssertEqual(e, .tampered, file: file, line: line)
        }
    }

    func testTampering() throws {
        try store.write(bytes(2 * chunk + 100), to: path)
        let good = try Files.read(path)
        for i in [0, 4, 6, 7, 11, 26, header, header + chunk, header + sealed + 5, good.count - 1] {
            var bad = good
            bad[i] ^= 1
            try expectTampered(bad, "byte \(i)")
        }
        try expectTampered(good + [0], "a byte more")
    }

    func testSwappedChunks() throws {
        try store.write(bytes(3 * chunk + 100), to: path)
        var bad = try Files.read(path)
        let a = header ..< header + sealed, b = header + sealed ..< header + 2 * sealed
        let first = Array(bad[a])
        bad.replaceSubrange(a, with: Array(bad[b]))
        bad.replaceSubrange(b, with: first)
        try expectTampered(bad, "swapped")
    }

    func testChunkFromAnotherFile() throws {
        let other = folder + "/other"
        try store.write(bytes(2 * chunk, seed: 2), to: other)
        try store.write(bytes(2 * chunk), to: path)
        var bad = try Files.read(path)
        bad.replaceSubrange(header ..< header + sealed, with: try Files.read(other)[header ..< header + sealed])
        try expectTampered(bad, "from another file")
    }

    func testTruncation() throws {
        try store.write(bytes(2 * chunk + 100), to: path)
        let good = try Files.read(path)
        for n in [0, 10, header, header + 15, header + sealed, header + 2 * sealed, header + 2 * sealed + 16, good.count - 1] {
            try expectTampered(Array(good.prefix(n)), "cut to \(n)")
        }
    }

    /// A file kept as bytes: what one platform wrote, every platform opens.
    func testAFileWrittenBeforeStillOpens() throws {
        let kept: [UInt8] = [77, 67, 69, 70, 0, 1, 1, 0, 1, 0, 0, 71, 134, 82, 63, 22, 223, 248, 110, 51, 136, 225, 154, 253, 231, 154, 141,
                             255, 28, 232, 191, 86, 52, 243, 115, 184, 135, 1, 48, 155, 117, 104, 157, 45, 217, 193, 93, 152]
        try Files.write(kept, to: path)
        XCTAssertEqual(try store.read(path), Array("hello".utf8))
    }

    func testWrongKey() throws {
        try store.write(bytes(100), to: path)
        XCTAssertThrowsError(try EncryptedFileStore(key: [UInt8](repeating: 8, count: 32)).reader(path))
    }

    /// Both platforms' AES-GCM and HMAC against published values, so a file written on one opens on another.
    func testKnownAnswers() throws {
        let zero = [UInt8](repeating: 0, count: 32), nonce = [UInt8](repeating: 0, count: 12)
        // NIST GCM test case 14: 256-bit zero key, zero IV, one zero block.
        let out = try PlatformCrypto.seal([UInt8](repeating: 0, count: 16), key: zero, nonce: nonce, aad: [])
        XCTAssertEqual(hex(out), "cea7403d4d606b6e074ec5d3baf39d18d0d1c8a799996bf0265b98b5d48ab919")
        // RFC 4231, test case 2.
        XCTAssertEqual(hex(try PlatformCrypto.hmacSHA256(key: Array("Jefe".utf8), Array("what do ya want for nothing?".utf8))),
                       "5bdcc146bf60754e6a042426089575c75a003f089d2739839dec58b964ec3843")
    }
    private func hex(_ b: [UInt8]) -> String { b.map { ($0 < 16 ? "0" : "") + String($0, radix: 16) }.joined() }

    func testLargeFile() throws {
        let part = bytes(1 << 20)
        let w = try store.writer(to: path)
        for _ in 0 ..< 64 { try w.write(part) }
        try w.finish()
        let r = try store.reader(path)
        XCTAssertEqual(r.size, 64 << 20)
        XCTAssertEqual(try r.read(at: (37 << 20) + 5, count: 100), Array(part[5 ..< 105]))
    }

    func testEveryWriteHasItsOwnKeyAndAnUnfinishedRewriteKeepsTheOldFile() throws {
        try store.write(bytes(100), to: path)
        let first = try Files.read(path)
        try store.write(bytes(100), to: path)
        XCTAssertNotEqual(try Files.read(path), first, "the same content again: another salt")
        do { try store.writer(to: path).write(bytes(2 * chunk, seed: 9)) }
        XCTAssertEqual(try store.read(path), bytes(100))
    }
}
