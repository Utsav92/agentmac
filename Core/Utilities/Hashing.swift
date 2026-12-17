import CryptoKit
import Foundation

enum Hashing {
    static func sha256(_ data: Data) -> String { hex(SHA256.hash(data: data)) }
    static func sha256(file url: URL) throws -> String {
        let h = try FileHandle(forReadingFrom: url)
        defer { try? h.close() }
        var hasher = SHA256()
        while true {
            try Task.checkCancellation()
            let done = try autoreleasepool { () throws -> Bool in
                guard let d = try h.read(upToCount: 1 << 20), !d.isEmpty else { return true }
                hasher.update(data: d); return false
            }
            if done { break }
        }
        return hex(hasher.finalize())
    }
    private static func hex(_ d: some Sequence<UInt8>) -> String { d.map { String(format: "%02x", $0) }.joined() }
}
