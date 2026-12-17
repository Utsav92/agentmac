import Compression
import Foundation

/// Read-only ZIP reader for OOXML containers (stored + deflate), with size limits against zip bombs.
struct ZipReader {
    private let data: Data
    private var entries: [String: (offset: Int, method: Int, compressed: Int, size: Int)] = [:]
    static let maxEntryBytes = 100 << 20

    init(url: URL) throws {
        data = try Data(contentsOf: url, options: .mappedIfSafe)
        guard data.count > 22 else { throw AgentError.failed("Not a ZIP container.") }
        var eocd = data.count - 22
        let floor = max(0, data.count - 66_000)
        while eocd >= floor, u32(eocd) != 0x06054b50 { eocd -= 1 }
        guard eocd >= floor else { throw AgentError.failed("Not a ZIP container.") }
        var p = u32(eocd + 16)
        for _ in 0..<u16(eocd + 10) {
            guard p + 46 <= data.count, u32(p) == 0x02014b50 else { throw AgentError.failed("Corrupt ZIP directory.") }
            let nameLen = u16(p + 28)
            guard p + 46 + nameLen <= data.count else { throw AgentError.failed("Corrupt ZIP directory.") }
            let name = String(decoding: data[(p + 46)..<(p + 46 + nameLen)], as: UTF8.self)
            entries[name] = (u32(p + 42), u16(p + 10), u32(p + 20), u32(p + 24))
            p += 46 + nameLen + u16(p + 30) + u16(p + 32)
        }
    }
    var names: [String] { Array(entries.keys) }
    private func u16(_ i: Int) -> Int { Int(data[i]) | Int(data[i + 1]) << 8 }
    private func u32(_ i: Int) -> Int { u16(i) | u16(i + 2) << 16 }

    func read(_ name: String) throws -> Data? {
        guard let e = entries[name] else { return nil }
        guard e.size <= Self.maxEntryBytes, e.offset + 30 <= data.count, u32(e.offset) == 0x04034b50 else { throw AgentError.failed("Unsafe or corrupt ZIP entry \(name).") }
        let start = e.offset + 30 + u16(e.offset + 26) + u16(e.offset + 28)
        guard start + e.compressed <= data.count else { throw AgentError.failed("Truncated ZIP entry \(name).") }
        let raw = data.subdata(in: start..<(start + e.compressed))
        if e.method == 0 { return raw }
        guard e.method == 8 else { throw AgentError.failed("Unsupported ZIP compression.") }
        if e.size == 0 { return Data() }
        var out = Data(count: e.size)
        let n = out.withUnsafeMutableBytes { dst in raw.withUnsafeBytes { src in
            compression_decode_buffer(dst.bindMemory(to: UInt8.self).baseAddress!, e.size, src.bindMemory(to: UInt8.self).baseAddress!, raw.count, nil, COMPRESSION_ZLIB)
        }}
        guard n == e.size else { throw AgentError.failed("Could not decompress \(name).") }
        return out
    }
}
