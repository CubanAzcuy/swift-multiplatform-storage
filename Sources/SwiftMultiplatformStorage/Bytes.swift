/// Big-endian numbers and length-prefixed strings for this module's small files.
struct ByteWriter {
    var bytes: [UInt8] = []
    mutating func number<T: FixedWidthInteger>(_ v: T) { withUnsafeBytes(of: v.bigEndian) { bytes.append(contentsOf: $0) } }
    mutating func blob<C: Collection>(_ b: C) where C.Element == UInt8 { number(UInt32(b.count)); bytes.append(contentsOf: b) }
    mutating func string(_ s: String) { blob(Array(s.utf8)) }
}
struct ByteReader {
    let bytes: [UInt8]
    var at = 0
    init(_ bytes: [UInt8]) { self.bytes = bytes }
    var isAtEnd: Bool { at == bytes.count }
    mutating func take(_ n: Int) throws -> ArraySlice<UInt8> {
        guard n >= 0, n <= bytes.count - at else { throw StorageError.corrupt("cut off") }
        defer { at += n }
        return bytes[at ..< at + n]
    }
    mutating func number<T: FixedWidthInteger>(_: T.Type = T.self) throws -> T {
        try take(MemoryLayout<T>.size).reduce(0) { $0 << 8 | T(truncatingIfNeeded: $1) }
    }
    mutating func blob() throws -> [UInt8] { let n: UInt32 = try number(); return [UInt8](try take(Int(n))) }
    mutating func string() throws -> String { String(decoding: try blob(), as: UTF8.self) }
}
