import Foundation

/// Human-friendly Base32 keys with a check digit per group, such as
/// `222ET-3ZZGN`.
///
/// A port of the base32-key npm package (encoding, per-group errors,
/// normalized input, prefixes, random and HMAC-signed keys, key templates),
/// tested against the same test vectors, so keys are interchangeable.
public enum Base32Key {
    /// The uppercase alphabet (the default).
    public static let upperAlphabet = "23456789ABCDEFGHJKLMNPQRSTUVWXYZ"
    /// The lowercase alphabet.
    public static let lowerAlphabet = "abcdefghijkmnpqrstuvwxyz23456789"
    /// The largest byte count a `withLength` key can store.
    public static let maxLengthPrefixedBytes = 0xFFFFF
}

/// The letter case of a key.
public enum LetterCase: String, Sendable, Codable {
    case upper
    case lower
    /// Decoding only: try the uppercase alphabet, then the lowercase one, and
    /// keep the one whose check digits match. Formatting uses uppercase.
    case auto
}

/// Options that control the key format. The defaults are grouped, checked,
/// uppercase keys, as in the npm package.
public struct KeyOptions: Sendable, Equatable {
    /// Split the key into groups of 5 characters (4 without check digits).
    public var grouped: Bool
    /// Add a check digit to every group.
    public var checked: Bool
    /// The alphabet. `.auto` is for decoding only.
    public var letterCase: LetterCase
    /// Letters and digits put in front of the key, as in `LC-222ET-3ZZGN`,
    /// and required when decoding.
    public var prefix: String?
    /// Decoding only: ignore spaces and hyphens and fold the case, so
    /// `"lc 222et 3zzgn"` reads as `LC-222ET-3ZZGN`.
    public var normalize: Bool
    /// Decoding only (grouped keys): the exact number of groups a key must
    /// have. Missing or extra groups give `INVALID_LENGTH`. `formatInput`
    /// keeps at most this many groups.
    public var groups: Int?

    public init(
        grouped: Bool = true,
        checked: Bool = true,
        letterCase: LetterCase = .upper,
        prefix: String? = nil,
        normalize: Bool = false,
        groups: Int? = nil
    ) {
        self.grouped = grouped
        self.checked = checked
        self.letterCase = letterCase
        self.prefix = prefix
        self.normalize = normalize
        self.groups = groups
    }

    /// Grouped, checked, uppercase keys.
    public static let `default` = KeyOptions()

    var lower: Bool { letterCase == .lower }
    var alphabet: [Unicode.Scalar] { Array((lower ? Base32Key.lowerAlphabet : Base32Key.upperAlphabet).unicodeScalars) }
    var groupSize: Int { checked ? 5 : 4 }
    var prefixValue: String { prefix ?? "" }
}

/// An invalid key. `invalidGroups` holds 0-based group indexes.
public struct Base32KeyError: Error, Equatable, CustomStringConvertible, LocalizedError {
    /// Error codes, the same as in the npm package.
    public struct Code: RawRepresentable, Hashable, Sendable, CustomStringConvertible {
        public let rawValue: String
        public init(rawValue: String) { self.rawValue = rawValue }
        public var description: String { rawValue }

        public static let invalidHex = Code(rawValue: "INVALID_HEX")
        public static let invalidCharacter = Code(rawValue: "INVALID_CHARACTER")
        public static let invalidLength = Code(rawValue: "INVALID_LENGTH")
        public static let checksumMismatch = Code(rawValue: "CHECKSUM_MISMATCH")
        public static let invalidPrefix = Code(rawValue: "INVALID_PREFIX")
        public static let invalidSignature = Code(rawValue: "INVALID_SIGNATURE")
        public static let generationFailed = Code(rawValue: "GENERATION_FAILED")
        public static let unknownTemplate = Code(rawValue: "UNKNOWN_TEMPLATE")
        public static let expired = Code(rawValue: "EXPIRED")
    }

    public let code: Code
    public let message: String
    public let invalidGroups: [Int]

    public init(code: Code, message: String, invalidGroups: [Int] = []) {
        self.code = code
        self.message = message
        self.invalidGroups = invalidGroups
    }

    public var description: String { message }
    public var errorDescription: String? { message }
}

/// A call with options or arguments that can never work, such as a prefix
/// with punctuation or a negative length. Unlike `Base32KeyError`, this is a
/// programming error rather than bad input.
public struct Base32KeyArgumentError: Error, Equatable, CustomStringConvertible, LocalizedError {
    public let message: String
    public init(_ message: String) { self.message = message }
    public var description: String { message }
    public var errorDescription: String? { message }
}

/// The outcome of `Base32Key.validate`.
public struct ValidationResult: Sendable, Equatable {
    public let valid: Bool
    /// 0-based indexes of the groups that are wrong.
    public let invalidGroups: [Int]
    /// The first error code, or nil for a valid key.
    public let code: Base32KeyError.Code?
}

// MARK: - Internals

private let crc5Table: [Int] = [
    0, 5, 10, 15, 20, 17, 30, 27, 13, 8, 7, 2, 25, 28, 19, 22,
    26, 31, 16, 21, 14, 11, 4, 1, 23, 18, 29, 24, 3, 6, 9, 12,
]

func crc5<S: Sequence>(_ digits: S) -> Int where S.Element == Int {
    var crc = 0
    for d in digits { crc = crc5Table[d ^ crc] }
    return crc
}

private let hexDigits = Array("0123456789abcdef".unicodeScalars)

func isSeparator(_ c: Unicode.Scalar) -> Bool {
    c == "-" || c.properties.isWhitespace
}

func removeSeparators(_ s: String) -> String {
    var out = String.UnicodeScalarView()
    for c in s.unicodeScalars where !isSeparator(c) { out.append(c) }
    return String(out)
}

private func isAlphanumericASCII(_ s: String) -> Bool {
    s.unicodeScalars.allSatisfy { ("0"..."9").contains($0) || ("A"..."Z").contains($0) || ("a"..."z").contains($0) }
}

extension KeyOptions {
    func checkPrefix() throws {
        if let p = prefix, !isAlphanumericASCII(p) {
            throw Base32KeyArgumentError("prefix must contain only letters and digits, got \"\(p)\"")
        }
    }

    func checkGroups() throws {
        guard let g = groups else { return }
        if g < 1 { throw Base32KeyArgumentError("groups must be a positive integer, got \(g)") }
        if !grouped { throw Base32KeyArgumentError("the groups option requires grouped keys") }
    }

    func checkEncodeCase() throws {
        if letterCase == .auto {
            throw Base32KeyArgumentError("letterCase .auto is only for decoding")
        }
    }

    var expectedGroups: Int? {
        guard grouped, let g = groups, g > 0 else { return nil }
        return g
    }
}

func addPrefix(_ key: String, _ prefix: String) -> String {
    prefix.isEmpty ? key : prefix + "-" + key
}

/// Removes the prefix from the front of the key, or returns nil when the
/// key does not start with it.
func stripPrefix(_ key: String, _ o: KeyOptions) -> String? {
    let p = o.prefixValue
    if p.isEmpty { return key }
    if !o.normalize {
        let head = p + "-"
        return key.hasPrefix(head) ? String(key.dropFirst(head.count)) : nil
    }
    var scalars = Substring(key).unicodeScalars
    while let first = scalars.first, isSeparator(first) { scalars.removeFirst() }
    let n = p.unicodeScalars.count
    guard scalars.count >= n else { return nil }
    let head = String(String.UnicodeScalarView(scalars.prefix(n)))
    guard head.lowercased() == p.lowercased() else { return nil }
    return String(String.UnicodeScalarView(scalars.dropFirst(n)))
}

func splitKey(_ key: String, _ o: KeyOptions) -> [String] {
    if !o.normalize {
        return key.split(separator: "-", omittingEmptySubsequences: false).map(String.init)
    }
    var folded = removeSeparators(key)
    folded = o.lower ? folded.lowercased() : folded.uppercased()
    if !o.grouped { return [folded] }
    let scalars = Array(folded.unicodeScalars)
    var groups: [String] = []
    var i = 0
    while i < scalars.count {
        let end = min(i + o.groupSize, scalars.count)
        var view = String.UnicodeScalarView()
        view.append(contentsOf: scalars[i..<end])
        groups.append(String(view))
        i = end
    }
    return groups.isEmpty ? [""] : groups
}

func encodeDigits(_ digits: [Int], _ alphabet: [Unicode.Scalar]) -> String {
    var view = String.UnicodeScalarView()
    for d in digits { view.append(alphabet[d]) }
    return String(view)
}

func encodeKey(_ digits: [Int], _ o: KeyOptions, keepLeadingZeros: Bool) -> String {
    let alphabet = o.alphabet
    if o.grouped {
        var groups: [String] = []
        var i = 0
        while i < digits.count {
            var group = Array(digits[i..<i + 4])
            if o.checked { group.append(crc5(group)) }
            groups.append(encodeDigits(group, alphabet))
            i += 4
        }
        return addPrefix(groups.joined(separator: "-"), o.prefixValue)
    }
    var all = digits
    if o.checked { all.append(crc5(all)) }
    var start = 0
    while !keepLeadingZeros && start + 1 < all.count && all[start] == 0 { start += 1 }
    return addPrefix(encodeDigits(Array(all[start...]), alphabet), o.prefixValue)
}

private func hexValue(_ c: Unicode.Scalar) -> Int? {
    switch c {
    case "0"..."9": return Int(c.value - 48)
    case "a"..."f": return Int(c.value - 97 + 10)
    case "A"..."F": return Int(c.value - 65 + 10)
    default: return nil
    }
}

func bytesToHex<D: Sequence>(_ data: D) -> String where D.Element == UInt8 {
    var view = String.UnicodeScalarView()
    for b in data {
        view.append(hexDigits[Int(b >> 4)])
        view.append(hexDigits[Int(b & 15)])
    }
    return String(view)
}

/// Hex digits (lowercase, even length) to bytes.
func hexToBytes(_ hex: String) -> [UInt8] {
    let values = hex.unicodeScalars.map { hexValue($0)! }
    var out: [UInt8] = []
    out.reserveCapacity(values.count / 2)
    var i = 0
    while i + 1 < values.count {
        out.append(UInt8(values[i] << 4 | values[i + 1]))
        i += 2
    }
    return out
}

private func decodeGroup(_ group: String, _ o: KeyOptions) -> (hex: String, code: Base32KeyError.Code?) {
    let alphabet = o.alphabet
    var digits: [Int] = []
    for c in group.unicodeScalars {
        guard let d = alphabet.firstIndex(of: c) else { return ("", .invalidCharacter) }
        digits.append(d)
    }
    if digits.isEmpty || (o.grouped && digits.count != o.groupSize) {
        return ("", .invalidLength)
    }
    if o.checked {
        let check = digits.removeLast()
        if crc5(digits) != check { return ("", .checksumMismatch) }
    }
    while digits.count % 4 != 0 { digits.insert(0, at: 0) }
    var view = String.UnicodeScalarView()
    var i = 0
    while i < digits.count {
        let word = digits[i] << 15 | digits[i + 1] << 10 | digits[i + 2] << 5 | digits[i + 3]
        for shift in stride(from: 16, through: 0, by: -4) {
            view.append(hexDigits[(word >> shift) & 15])
        }
        i += 4
    }
    return (String(view), nil)
}

struct Analysis {
    var hex: String
    var result: ValidationResult
    /// (expected, actual) when the group count is wrong.
    var count: (Int, Int)?
}

private func analyzeWith(_ key: String, _ o: KeyOptions) -> Analysis {
    guard let body = stripPrefix(key, o) else {
        return Analysis(hex: "", result: ValidationResult(valid: false, invalidGroups: [], code: .invalidPrefix))
    }
    let groups = splitKey(body, o)
    var hex = ""
    var invalid: [Int] = []
    var code: Base32KeyError.Code?
    for (i, group) in groups.enumerated() {
        let (h, c) = decodeGroup(group, o)
        if let c = c {
            invalid.append(i)
            if code == nil { code = c }
            continue
        }
        hex += h
    }
    var count: (Int, Int)?
    if let want = o.expectedGroups, groups.count != want {
        // Flag the missing groups, or the extra ones.
        invalid.append(contentsOf: min(groups.count, want)..<max(groups.count, want))
        invalid.sort()
        if code == nil { code = .invalidLength }
        count = (want, groups.count)
    }
    return Analysis(hex: hex, result: ValidationResult(valid: code == nil, invalidGroups: invalid, code: code), count: count)
}

func analyze(_ key: String, _ o: KeyOptions) -> Analysis {
    guard o.letterCase == .auto else { return analyzeWith(key, o) }
    var upper = o
    upper.letterCase = .upper
    let first = analyzeWith(key, upper)
    if first.result.valid { return first }
    var lower = o
    lower.letterCase = .lower
    let second = analyzeWith(key, lower)
    if second.result.valid || second.result.invalidGroups.count < first.result.invalidGroups.count {
        return second
    }
    return first
}

private let messages: [Base32KeyError.Code: String] = [
    .invalidCharacter: "a character outside the alphabet",
    .invalidLength: "the wrong length",
    .checksumMismatch: "a check digit that does not match",
]

func paddedHex(_ key: String, _ o: KeyOptions) throws -> String {
    try o.checkPrefix()
    try o.checkGroups()
    let a = analyze(key, o)
    let res = a.result
    guard let code = res.code else { return a.hex }
    if code == .invalidPrefix {
        throw Base32KeyError(code: code, message: "Invalid key: expected the prefix \"\(o.prefixValue)\"")
    }
    if let (want, got) = a.count {
        throw Base32KeyError(code: .invalidLength, message: "Invalid key: expected \(want) groups, got \(got)", invalidGroups: res.invalidGroups)
    }
    let numbers = res.invalidGroups.map { String($0 + 1) }
    let place = numbers.count == 1 ? "group \(numbers[0]) has" : "groups \(numbers.joined(separator: ", ")) have"
    throw Base32KeyError(code: code, message: "Invalid key: \(place) \(messages[code] ?? "an error")", invalidGroups: res.invalidGroups)
}

// MARK: - Public API

extension Base32Key {
    /// Encodes a hex string (an optional `0x` prefix is allowed).
    ///
    ///     try Base32Key.fromHex("c0ffee")  // "222ET-3ZZGN"
    public static func fromHex(_ hex: String, options: KeyOptions = .default) throws -> String {
        try options.checkPrefix()
        try options.checkEncodeCase()
        var h = Substring(hex)
        if h.hasPrefix("0x") || h.hasPrefix("0X") { h = h.dropFirst(2) }
        let values = h.unicodeScalars.map(hexValue)
        if values.isEmpty || values.contains(where: { $0 == nil }) {
            throw Base32KeyError(code: .invalidHex, message: "Invalid hex string: \"\(hex)\"")
        }
        var nibbles = values.map { $0! }
        let r = nibbles.count % 5
        if r != 0 { nibbles.insert(contentsOf: repeatElement(0, count: 5 - r), at: 0) }
        var digits: [Int] = []
        digits.reserveCapacity(nibbles.count / 5 * 4)
        var i = 0
        while i < nibbles.count {
            var word = 0
            for k in 0..<5 { word = word << 4 | nibbles[i + k] }
            digits.append(contentsOf: [(word >> 15) & 31, (word >> 10) & 31, (word >> 5) & 31, word & 31])
            i += 5
        }
        return encodeKey(digits, options, keepLeadingZeros: false)
    }

    /// Decodes a key to a lowercase hex string without leading zeros.
    ///
    ///     try Base32Key.toHex("222ET-3ZZGN")  // "c0ffee"
    public static func toHex(_ key: String, options: KeyOptions = .default) throws -> String {
        let h = try paddedHex(key, options).drop(while: { $0 == "0" })
        return h.isEmpty ? "0" : String(h)
    }

    /// Checks a key without throwing. The `groups` option is ignored when it
    /// is not positive or the key is not grouped (`toHex` reports those as
    /// errors).
    public static func validate(_ key: String, options: KeyOptions = .default) -> ValidationResult {
        analyze(key, options).result
    }

    /// Encodes bytes. With `withLength`, the first group stores the byte
    /// count, so leading zero bytes survive and cut keys are detected.
    public static func fromBytes<D: Collection>(_ data: D, withLength: Bool = false, options: KeyOptions = .default) throws -> String where D.Element == UInt8 {
        var h = bytesToHex(data)
        if !withLength {
            if data.isEmpty {
                throw Base32KeyArgumentError("cannot encode empty bytes without withLength")
            }
            return try fromHex(h, options: options)
        }
        if !options.grouped { throw Base32KeyArgumentError("withLength requires grouped keys") }
        if data.count > maxLengthPrefixedBytes {
            throw Base32KeyArgumentError("withLength supports at most \(maxLengthPrefixedBytes) bytes")
        }
        let r = h.count % 5
        if r != 0 { h = String(repeating: "0", count: 5 - r) + h }
        let length = String(data.count, radix: 16)
        return try fromHex(String(repeating: "0", count: 5 - length.count) + length + h, options: options)
    }

    /// Decodes a key made by `fromBytes`. Without `withLength`, `length`
    /// left-pads the result with zero bytes to that size, and a value that
    /// needs more bytes gives `INVALID_LENGTH`.
    public static func toBytes(_ key: String, withLength: Bool = false, length: Int? = nil, options: KeyOptions = .default) throws -> Data {
        if !withLength {
            if let n = length, n < 0 { throw Base32KeyArgumentError("length must not be negative, got \(n)") }
            var h = try toHex(key, options: options)
            if h.count % 2 == 1 { h = "0" + h }
            var data = hexToBytes(h)
            guard let n = length else { return Data(data) }
            if data == [0] { data = [] }
            if data.count > n {
                throw Base32KeyError(code: .invalidLength, message: "Invalid key: the value needs \(data.count) bytes, more than \(n)")
            }
            return Data(repeatElement(0, count: n - data.count)) + Data(data)
        }
        if length != nil { throw Base32KeyArgumentError("length cannot be combined with withLength") }
        if !options.grouped { throw Base32KeyArgumentError("withLength requires grouped keys") }
        let h = Array(try paddedHex(key, options).unicodeScalars)
        let n = h[0..<5].reduce(0) { $0 << 4 | hexValue($1)! }
        let data = h[5...]
        let expected = (n * 2 + 4) / 5 * 5
        if data.count != expected || data.prefix(expected - n * 2).contains(where: { $0 != "0" }) {
            throw Base32KeyError(code: .invalidLength, message: "Invalid key: a \(n)-byte value needs \(expected / 5 + 1) groups, got \(h.count / 5)")
        }
        return Data(hexToBytes(String(String.UnicodeScalarView(data.dropFirst(expected - n * 2)))))
    }
}
