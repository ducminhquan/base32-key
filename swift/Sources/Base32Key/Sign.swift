import Foundation

extension Base32Key {
    /// The signature length used by default, in bytes.
    public static let defaultTagBytes = 5

    static func checkTagBytes(_ tagBytes: Int) throws {
        if tagBytes < 4 || tagBytes > 32 {
            throw Base32KeyArgumentError("tagBytes must be from 4 to 32, got \(tagBytes)")
        }
    }

    static func secretBytes<S: Collection>(_ secret: S) throws -> [UInt8] where S.Element == UInt8 {
        if secret.isEmpty { throw Base32KeyArgumentError("the signing secret must not be empty") }
        return Array(secret)
    }

    /// Makes a key that carries `payload` and an HMAC-SHA256 tag of
    /// `tagBytes` bytes, so only someone with `secret` can create valid
    /// keys. The keys are the same as `signKey` in the npm package.
    /// `options.grouped` is ignored: signed keys are always grouped.
    public static func signKey<P: Collection, S: Collection>(
        _ payload: P, secret: S, tagBytes: Int = defaultTagBytes, options: KeyOptions = .default
    ) throws -> String where P.Element == UInt8, S.Element == UInt8 {
        try checkTagBytes(tagBytes)
        let body = Array(payload)
        let tag = hmacSHA256(key: try secretBytes(secret), body).prefix(tagBytes)
        var o = options
        o.grouped = true
        return try fromBytes(body + tag, withLength: true, options: o)
    }

    /// `signKey` with a UTF-8 secret.
    public static func signKey<P: Collection>(
        _ payload: P, secret: String, tagBytes: Int = defaultTagBytes, options: KeyOptions = .default
    ) throws -> String where P.Element == UInt8 {
        try signKey(payload, secret: Array(secret.utf8), tagBytes: tagBytes, options: options)
    }

    /// Checks a key made by `signKey` and returns its payload. A mistyped
    /// key throws the usual `Base32KeyError`; a well-formed key that was not
    /// signed with `secret` throws `INVALID_SIGNATURE`.
    public static func verifyKey<S: Collection>(
        _ key: String, secret: S, tagBytes: Int = defaultTagBytes, options: KeyOptions = .default
    ) throws -> Data where S.Element == UInt8 {
        try checkTagBytes(tagBytes)
        let secret = try secretBytes(secret)
        var o = options
        o.grouped = true
        let signed = Array(try toBytes(key, withLength: true, options: o))
        if signed.count < tagBytes {
            throw Base32KeyError(code: .invalidSignature, message: "Invalid key: too short to carry a signature")
        }
        let payload = Array(signed.dropLast(tagBytes))
        let want = Array(hmacSHA256(key: secret, payload).prefix(tagBytes))
        if !constantTimeEqual(Array(signed.suffix(tagBytes)), want) {
            throw Base32KeyError(code: .invalidSignature, message: "Invalid key: the signature does not match")
        }
        return Data(payload)
    }

    /// `verifyKey` with a UTF-8 secret.
    public static func verifyKey(
        _ key: String, secret: String, tagBytes: Int = defaultTagBytes, options: KeyOptions = .default
    ) throws -> Data {
        try verifyKey(key, secret: Array(secret.utf8), tagBytes: tagBytes, options: options)
    }
}
