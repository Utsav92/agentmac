import CryptoKit
import Foundation
import Security

protocol KeyProvider: Sendable { func key() throws -> SymmetricKey }

/// 256-bit key kept in the login Keychain, created on first use.
struct KeychainKeyProvider: KeyProvider {
    var service = "dev.agentmac.memory-key"
    func key() throws -> SymmetricKey {
        let base: [String: Any] = [kSecClass as String: kSecClassGenericPassword,
                                   kSecAttrService as String: service, kSecAttrAccount as String: "default"]
        var query = base
        query[kSecReturnData as String] = true
        var out: AnyObject?
        let status = SecItemCopyMatching(query as CFDictionary, &out)
        if status == errSecSuccess, let d = out as? Data { return SymmetricKey(data: d) }
        guard status == errSecItemNotFound else { throw AgentError.failed("Keychain read failed (\(status)).") }
        let k = SymmetricKey(size: .bits256)
        var add = base
        add[kSecValueData as String] = k.withUnsafeBytes { Data($0) }
        let s = SecItemAdd(add as CFDictionary, nil)
        guard s == errSecSuccess else { throw AgentError.failed("Keychain write failed (\(s)).") }
        return k
    }
}

struct StaticKeyProvider: KeyProvider {
    let k = SymmetricKey(size: .bits256)
    func key() throws -> SymmetricKey { k }
}

struct SecretBox: Sendable {
    let keys: any KeyProvider
    func seal(_ text: String) throws -> Data {
        guard let d = try AES.GCM.seal(Data(text.utf8), using: keys.key()).combined else { throw AgentError.failed("Encryption failed.") }
        return d
    }
    func open(_ data: Data) throws -> String {
        String(decoding: try AES.GCM.open(AES.GCM.SealedBox(combined: data), using: keys.key()), as: UTF8.self)
    }
}

enum SensitiveText {
    private static let patterns = [
        #"(?i)\b(password|passwd|passcode|pwd|secret|api[_-]?key|access[_-]?token|auth[_-]?token)\b\s*(is|[:=])\s*\S+"#,
        #"\b(sk|pk|ghp|gho|hf|xox[bp])[-_][A-Za-z0-9_\-]{16,}\b"#,
        #"\bAKIA[0-9A-Z]{16}\b"#,
        #"-----BEGIN [A-Z ]*PRIVATE KEY-----"#,
        #"\beyJ[A-Za-z0-9_\-]{10,}\.[A-Za-z0-9_\-]{10,}\.[A-Za-z0-9_\-]{5,}\b"#,
        #"\b(?:\d[ -]?){13,19}\b"#,
    ]
    static func containsSecret(_ s: String) -> Bool {
        patterns.contains { s.range(of: $0, options: .regularExpression) != nil }
    }
    static func redact(_ s: String) -> String {
        patterns.reduce(s) { $0.replacingOccurrences(of: $1, with: "[redacted]", options: .regularExpression) }
    }
}
