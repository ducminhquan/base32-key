#if canImport(CryptoKit)
import CryptoKit
#else
import Crypto
#endif

func hmacSHA256(key: [UInt8], _ parts: [UInt8]...) -> [UInt8] {
    var mac = HMAC<SHA256>(key: SymmetricKey(data: key))
    for part in parts { mac.update(data: part) }
    return Array(mac.finalize())
}

/// Compares in time that depends only on the length.
func constantTimeEqual(_ a: [UInt8], _ b: [UInt8]) -> Bool {
    guard a.count == b.count else { return false }
    var diff: UInt8 = 0
    for i in a.indices { diff |= a[i] ^ b[i] }
    return diff == 0
}
