extension Base32Key {
    /// Returns a random key, for example a product key or a voucher code.
    ///
    /// - Parameters:
    ///   - groups: groups of 20 random bits each (default 4, 80 bits).
    ///   - options: the key format; `groups`, `normalize` are not used.
    ///   - maxAttempts: how many candidates to try before giving up.
    ///   - generator: the source of randomness. Use a cryptographically secure
    ///     one (the default) for keys that must not be guessed.
    ///   - filter: rejects a candidate when it returns false, for example a
    ///     key that is already in use.
    /// - Throws: `Base32KeyError` with `GENERATION_FAILED` when the filter
    ///   rejects `maxAttempts` candidates in a row.
    public static func generateKey<G: RandomNumberGenerator>(
        groups: Int = 4,
        options: KeyOptions = .default,
        maxAttempts: Int = 100,
        using generator: inout G,
        filter: ((String) throws -> Bool)? = nil
    ) throws -> String {
        if groups < 1 || maxAttempts < 1 {
            throw Base32KeyArgumentError("groups and maxAttempts must be positive, got \(groups) and \(maxAttempts)")
        }
        try options.checkPrefix()
        try options.checkEncodeCase()
        for _ in 0..<maxAttempts {
            // Each digit takes 5 bits of a random byte; 256 is a multiple of
            // 32, so the digits stay uniform.
            var digits: [Int] = []
            digits.reserveCapacity(groups * 4)
            while digits.count < groups * 4 {
                var word = generator.next() as UInt64
                for _ in 0..<min(8, groups * 4 - digits.count) {
                    digits.append(Int(word & 31))
                    word >>= 8
                }
            }
            let key = encodeKey(digits, options, keepLeadingZeros: true)
            if try filter?(key) ?? true { return key }
        }
        throw Base32KeyError(code: .generationFailed, message: "No key accepted by filter after \(maxAttempts) attempts")
    }

    /// Returns a random key from the system's secure random generator. See
    /// `generateKey(groups:options:maxAttempts:using:filter:)`.
    public static func generateKey(
        groups: Int = 4,
        options: KeyOptions = .default,
        maxAttempts: Int = 100,
        filter: ((String) throws -> Bool)? = nil
    ) throws -> String {
        var generator = SystemRandomNumberGenerator()
        return try generateKey(groups: groups, options: options, maxAttempts: maxAttempts, using: &generator, filter: filter)
    }
}
