import Foundation

/// A value of a key template field: a whole number for a `uint`, a string
/// for an `enum` or a `date` (`"YYYY-MM-DD"`), or a boolean for a `bool`.
/// Literals work: `["campaign": 12, "expires": "2026-12-31", "gift": true]`.
public enum TemplateValue: Hashable, Sendable, Codable, CustomStringConvertible,
    ExpressibleByIntegerLiteral, ExpressibleByStringLiteral, ExpressibleByBooleanLiteral
{
    case uint(UInt64)
    case string(String)
    case bool(Bool)

    public init(integerLiteral value: UInt64) { self = .uint(value) }
    public init(stringLiteral value: String) { self = .string(value) }
    public init(booleanLiteral value: Bool) { self = .bool(value) }

    /// The UTC calendar day of `date` as a date field value.
    public static func date(_ date: Date, timeZone: TimeZone = TimeZone(identifier: "UTC")!) -> TemplateValue {
        .string(TemplateDay(date, timeZone: timeZone).description)
    }

    public var uintValue: UInt64? { if case .uint(let v) = self { return v }; return nil }
    public var stringValue: String? { if case .string(let v) = self { return v }; return nil }
    public var boolValue: Bool? { if case .bool(let v) = self { return v }; return nil }
    /// A date field value as midnight UTC of that day.
    public var dateValue: Date? {
        guard let s = stringValue, let day = TemplateDay(s) else { return nil }
        return Date(timeIntervalSince1970: TimeInterval(day.daysSince1970) * 86_400)
    }

    public var description: String {
        switch self {
        case .uint(let v): return String(v)
        case .string(let v): return v
        case .bool(let v): return String(v)
        }
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.singleValueContainer()
        if let b = try? c.decode(Bool.self) {
            self = .bool(b)
        } else if let n = try? c.decode(UInt64.self) {
            self = .uint(n)
        } else {
            self = .string(try c.decode(String.self))
        }
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.singleValueContainer()
        switch self {
        case .uint(let v): try c.encode(v)
        case .string(let v): try c.encode(v)
        case .bool(let v): try c.encode(v)
        }
    }
}

/// One field of a key template.
public struct TemplateField: Codable, Hashable, Sendable {
    public enum Kind: String, Codable, Hashable, Sendable {
        case uint, date, `enum`, bool
    }

    public var name: String
    public var type: Kind
    /// The width of a `uint` (1 to 48) or a `date` (8 to 24, default 16,
    /// which reaches 2199-06-06).
    public var bits: Int?
    /// `uint` only: values are multiples of `unit`, stored divided by it.
    public var unit: UInt64?
    /// `enum` only: 2 to 256 distinct names.
    public var values: [String]?

    public init(name: String, type: Kind, bits: Int? = nil, unit: UInt64? = nil, values: [String]? = nil) {
        self.name = name
        self.type = type
        self.bits = bits
        self.unit = unit
        self.values = values
    }

    public static func uint(_ name: String, bits: Int, unit: UInt64? = nil) -> TemplateField {
        TemplateField(name: name, type: .uint, bits: bits, unit: unit)
    }

    public static func date(_ name: String, bits: Int? = nil) -> TemplateField {
        TemplateField(name: name, type: .date, bits: bits)
    }

    public static func `enum`(_ name: String, values: [String]) -> TemplateField {
        TemplateField(name: name, type: .enum, values: values)
    }

    public static func bool(_ name: String) -> TemplateField {
        TemplateField(name: name, type: .bool)
    }
}

/// Describes a kind of key, in the same JSON as `defineKeyTemplate` in the
/// npm package (see SPEC.md, "Key templates").
public struct TemplateDefinition: Codable, Hashable, Sendable {
    /// Tells templates apart, 0 to 255.
    public var id: Int
    public var fields: [TemplateField]
    /// Names a date field: `verify` rejects the key after that date.
    public var expires: String?
    /// The signature length, 4 to 32 (nil means 5), or 0 for no signature,
    /// which needs `encrypt`.
    public var tagBytes: Int?
    /// Scrambles the fields with the secret, so serial numbers and amounts
    /// cannot be read or counted from the key.
    public var encrypt: Bool?
    public var prefix: String?
    /// `.upper` (default) or `.lower`.
    public var `case`: LetterCase?

    public init(
        id: Int, fields: [TemplateField], expires: String? = nil, tagBytes: Int? = nil,
        encrypt: Bool? = nil, prefix: String? = nil, case letterCase: LetterCase? = nil
    ) {
        self.id = id
        self.fields = fields
        self.expires = expires
        self.tagBytes = tagBytes
        self.encrypt = encrypt
        self.prefix = prefix
        self.case = letterCase
    }

    /// Template 1: campaign, expires, amount (multiples of 1000) and
    /// serial, in 6 groups. Change the copy, e.g. set `prefix` or `encrypt`.
    public static var voucher: TemplateDefinition {
        TemplateDefinition(id: 1, fields: [
            .uint("campaign", bits: 12), .date("expires"), .uint("amount", bits: 16, unit: 1000), .uint("serial", bits: 20),
        ], expires: "expires")
    }

    /// Template 2: product, expires and serial, in 6 groups.
    public static var activation: TemplateDefinition {
        TemplateDefinition(id: 2, fields: [.uint("product", bits: 16), .date("expires"), .uint("serial", bits: 24)], expires: "expires")
    }

    /// Template 3: member (32 bits) and tier (standard, silver, gold,
    /// platinum), in 5 groups.
    public static var member: TemplateDefinition {
        TemplateDefinition(id: 3, fields: [.uint("member", bits: 32), .enum("tier", values: ["standard", "silver", "gold", "platinum"])])
    }

    /// The ready-made definitions by name.
    public static var presets: [String: TemplateDefinition] {
        ["voucher": voucher, "activation": activation, "member": member]
    }
}

/// A calendar day, counted from 1970-01-01 (proleptic Gregorian).
struct TemplateDay: Comparable, CustomStringConvertible {
    let daysSince1970: Int

    init(daysSince1970: Int) { self.daysSince1970 = daysSince1970 }

    init(_ date: Date, timeZone: TimeZone) {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        let c = calendar.dateComponents([.year, .month, .day], from: date)
        daysSince1970 = TemplateDay.days(year: c.year!, month: c.month!, day: c.day!)
    }

    /// Parses exactly `YYYY-MM-DD`.
    init?(_ s: String) {
        let u = Array(s.utf8)
        guard u.count == 10, u[4] == UInt8(ascii: "-"), u[7] == UInt8(ascii: "-") else { return nil }
        func number(_ r: Range<Int>) -> Int? {
            var n = 0
            for i in r {
                guard (48...57).contains(u[i]) else { return nil }
                n = n * 10 + Int(u[i] - 48)
            }
            return n
        }
        guard let y = number(0..<4), let m = number(5..<7), let d = number(8..<10),
            (1...12).contains(m), d >= 1, d <= TemplateDay.daysIn(year: y, month: m)
        else { return nil }
        daysSince1970 = TemplateDay.days(year: y, month: m, day: d)
    }

    static func daysIn(year: Int, month: Int) -> Int {
        let leap = year % 4 == 0 && (year % 100 != 0 || year % 400 == 0)
        return [31, leap ? 29 : 28, 31, 30, 31, 30, 31, 31, 30, 31, 30, 31][month - 1]
    }

    // Howard Hinnant's days_from_civil and civil_from_days.
    static func days(year: Int, month: Int, day: Int) -> Int {
        let y = month <= 2 ? year - 1 : year
        let era = (y >= 0 ? y : y - 399) / 400
        let yoe = y - era * 400
        let doy = (153 * (month > 2 ? month - 3 : month + 9) + 2) / 5 + day - 1
        let doe = yoe * 365 + yoe / 4 - yoe / 100 + doy
        return era * 146_097 + doe - 719_468
    }

    var description: String {
        let z = daysSince1970 + 719_468
        let era = (z >= 0 ? z : z - 146_096) / 146_097
        let doe = z - era * 146_097
        let yoe = (doe - doe / 1460 + doe / 36524 - doe / 146_096) / 365
        let doy = doe - (365 * yoe + yoe / 4 - yoe / 100)
        let mp = (5 * doy + 2) / 153
        let d = doy - (153 * mp + 2) / 5 + 1
        let m = mp < 10 ? mp + 3 : mp - 9
        let y = yoe + era * 400 + (m <= 2 ? 1 : 0)
        func pad(_ n: Int, _ w: Int) -> String {
            let s = String(n)
            return String(repeating: "0", count: max(0, w - s.count)) + s
        }
        return "\(pad(y, 4))-\(pad(m, 2))-\(pad(d, 2))"
    }

    static func < (a: TemplateDay, b: TemplateDay) -> Bool { a.daysSince1970 < b.daysSince1970 }
}

private let epoch = TemplateDay(daysSince1970: TemplateDay.days(year: 2020, month: 1, day: 1))
private let maxUint: UInt64 = 1 << 53 - 1
private let maxFieldBits = 256
private let feistelRounds = 10
private let feistelLabel: [UInt8] = Array("B32K".utf8)

private func isIdentifier(_ s: String) -> Bool {
    let u = Array(s.unicodeScalars)
    guard let first = u.first else { return false }
    func letter(_ c: Unicode.Scalar) -> Bool { ("A"..."Z").contains(c) || ("a"..."z").contains(c) || c == "_" }
    return letter(first) && u.dropFirst().allSatisfy { letter($0) || ("0"..."9").contains($0) }
}

// MARK: Bits (most significant first, one element per bit)

private typealias Bits = [UInt8]

private func bits(_ value: UInt64, width: Int) -> Bits {
    (0..<width).map { UInt8(truncatingIfNeeded: value >> UInt64(width - 1 - $0)) & 1 }
}

private func number(_ b: ArraySlice<UInt8>) -> UInt64 {
    b.reduce(0) { $0 << 1 | UInt64($1) }
}

private func bytesToBits<C: Collection>(_ bytes: C) -> Bits where C.Element == UInt8 {
    bytes.flatMap { bits(UInt64($0), width: 8) }
}

/// Big-endian bytes, left-padded to whole bytes.
private func bitsToBytes<C: Collection>(_ b: C) -> [UInt8] where C.Element == UInt8 {
    let padded = Bits(repeating: 0, count: (8 - b.count % 8) % 8) + Array(b)
    return stride(from: 0, to: padded.count, by: 8).map { UInt8(number(padded[$0..<$0 + 8])) }
}

private func xor(_ a: inout Bits, _ b: Bits) {
    for i in a.indices { a[i] ^= b[i] }
}

private struct Field: Sendable {
    let spec: TemplateField
    let width: Int
    let unit: UInt64
    let limit: UInt64
    let dateBits: Int

    init(_ spec: TemplateField, index: Int) throws {
        guard isIdentifier(spec.name) else {
            throw Base32KeyArgumentError("fields[\(index)].name must be an identifier, got \"\(spec.name)\"")
        }
        self.spec = spec
        var width = 0, unit: UInt64 = 1, limit: UInt64 = 0, dateBits = 0
        switch spec.type {
        case .uint:
            let b = spec.bits ?? 0
            guard (1...48).contains(b) else {
                throw Base32KeyArgumentError("\(spec.name).bits must be an integer from 1 to 48, got \(b)")
            }
            unit = spec.unit ?? 1
            guard unit >= 1, unit <= maxUint else {
                throw Base32KeyArgumentError("\(spec.name).unit must be an integer from 1 to \(maxUint), got \(unit)")
            }
            width = b
            let (product, overflow) = (UInt64(1) << UInt64(b) - 1).multipliedReportingOverflow(by: unit)
            limit = overflow ? maxUint : min(product, maxUint)
        case .date:
            dateBits = spec.bits ?? 16
            guard (8...24).contains(dateBits) else {
                throw Base32KeyArgumentError("\(spec.name).bits must be an integer from 8 to 24, got \(dateBits)")
            }
            width = dateBits
        case .enum:
            let values = spec.values ?? []
            guard (2...256).contains(values.count), !values.contains(""), Set(values).count == values.count else {
                throw Base32KeyArgumentError("\(spec.name).values must be 2 to 256 distinct non-empty strings")
            }
            width = Int.bitWidth - (values.count - 1).leadingZeroBitCount
        case .bool:
            width = 1
        }
        self.width = width
        self.unit = unit
        self.limit = limit
        self.dateBits = dateBits
    }

    var name: String { spec.name }

    func encode(_ value: TemplateValue) throws -> UInt64 {
        switch (spec.type, value) {
        case (.uint, .uint(let n)):
            guard n <= limit else { throw Base32KeyArgumentError("\(name) must be an integer from 0 to \(limit), got \(n)") }
            guard n % unit == 0 else { throw Base32KeyArgumentError("\(name) must be a multiple of \(unit), got \(n)") }
            return n / unit
        case (.uint, _):
            throw Base32KeyArgumentError("\(name) must be a non-negative integer, got \(value)")
        case (.date, .string(let s)):
            guard let day = TemplateDay(s) else {
                throw Base32KeyArgumentError("\(name) must be a date \"YYYY-MM-DD\", got \"\(s)\"")
            }
            let n = day.daysSince1970 - epoch.daysSince1970
            guard n >= 0, n < 1 << dateBits else {
                let last = TemplateDay(daysSince1970: epoch.daysSince1970 + (1 << dateBits) - 1)
                throw Base32KeyArgumentError("\(name) must be from 2020-01-01 to \(last), got \(s)")
            }
            return UInt64(n)
        case (.date, _):
            throw Base32KeyArgumentError("\(name) must be a date \"YYYY-MM-DD\", got \(value)")
        case (.enum, .string(let s)):
            guard let i = spec.values?.firstIndex(of: s) else {
                throw Base32KeyArgumentError("\(name) must be one of \(spec.values ?? []), got \(s)")
            }
            return UInt64(i)
        case (.enum, _):
            throw Base32KeyArgumentError("\(name) must be one of \(spec.values ?? []), got \(value)")
        case (.bool, .bool(let b)):
            return b ? 1 : 0
        case (.bool, _):
            throw Base32KeyArgumentError("\(name) must be true or false, got \(value)")
        }
    }

    /// nil for an enum index past the list.
    func decode(_ stored: UInt64) -> TemplateValue? {
        switch spec.type {
        case .uint: return .uint(stored * unit)
        case .date: return .string(TemplateDay(daysSince1970: epoch.daysSince1970 + Int(stored)).description)
        case .enum:
            guard let values = spec.values, stored < values.count else { return nil }
            return .string(values[Int(stored)])
        case .bool: return .bool(stored == 1)
        }
    }
}

/// Options of `KeyTemplate.verify`.
public struct TemplateVerifyOptions: Sendable {
    /// The day of the expiry check as `YYYY-MM-DD`; nil means the current
    /// UTC date. Pass the local date where the key is redeemed.
    public var today: String?
    /// Check the key exactly as typed, without ignoring spaces, hyphens and
    /// case.
    public var strict: Bool

    public init(today: String? = nil, strict: Bool = false) {
        self.today = today
        self.strict = strict
    }

    /// The expiry check uses the calendar day of `today` in `timeZone`.
    public init(today: Date, timeZone: TimeZone = .current, strict: Bool = false) {
        self.today = TemplateDay(today, timeZone: timeZone).description
        self.strict = strict
    }
}

/// Signs and verifies keys of one `TemplateDefinition`.
public struct KeyTemplate: Sendable {
    public let definition: TemplateDefinition
    /// The number of groups of every key.
    public let groups: Int

    private let fields: [Field]
    private let tagBytes: Int
    private let bodyBits: Int
    private let pad: Int

    /// Checks a definition and returns its template.
    public init(_ definition: TemplateDefinition) throws {
        guard (0...255).contains(definition.id) else {
            throw Base32KeyArgumentError("id must be an integer from 0 to 255, got \(definition.id)")
        }
        let encrypt = definition.encrypt ?? false
        let tagBytes = definition.tagBytes ?? 5
        if !(tagBytes == 0 && encrypt) && !(4...32).contains(tagBytes) {
            throw Base32KeyArgumentError("tagBytes must be an integer from 4 to 32, got \(tagBytes)")
        }
        if definition.case == .auto {
            throw Base32KeyArgumentError("invalid case option: auto")
        }
        try KeyOptions(prefix: definition.prefix).checkPrefix()
        guard !definition.fields.isEmpty else { throw Base32KeyArgumentError("fields must be a non-empty array") }
        var fields: [Field] = []
        var names: Set<String> = []
        for (i, spec) in definition.fields.enumerated() {
            let f = try Field(spec, index: i)
            guard names.insert(f.name).inserted else { throw Base32KeyArgumentError("field names must be unique") }
            fields.append(f)
        }
        if let expires = definition.expires,
            !fields.contains(where: { $0.name == expires && $0.spec.type == .date })
        {
            throw Base32KeyArgumentError("expires must name a date field, got \(expires)")
        }
        let total = fields.reduce(0) { $0 + $1.width }
        if total > maxFieldBits {
            throw Base32KeyArgumentError("the fields need \(total) bits, more than \(maxFieldBits)")
        }
        self.definition = definition
        self.fields = fields
        self.tagBytes = tagBytes
        groups = (8 + total + 8 * tagBytes + 19) / 20
        bodyBits = 20 * groups - 8 * tagBytes
        pad = bodyBits - 8 - total
    }

    /// Reads a JSON definition, as used by the npm package and the other
    /// ports.
    public init(json: Data) throws {
        try self.init(JSONDecoder().decode(TemplateDefinition.self, from: json))
    }

    private var encrypt: Bool { definition.encrypt ?? false }

    private var keyOptions: KeyOptions {
        KeyOptions(letterCase: definition.case == .lower ? .lower : .upper, prefix: definition.prefix)
    }

    private func tag(_ secret: [UInt8], _ body: Bits) -> Bits {
        bytesToBits(hmacSHA256(key: secret, bitsToBytes(body)).prefix(tagBytes))
    }

    private func roundValue(_ secret: [UInt8], _ r: Int, _ x: Bits, width: Int) -> Bits {
        let out = hmacSHA256(key: secret, feistelLabel, [UInt8(r)], bitsToBytes(x)).prefix((width + 7) / 8)
        return Array(bytesToBits(out).suffix(width))
    }

    private func feistel(_ secret: [UInt8], _ body: Bits, decrypt: Bool) -> Bits {
        let leftBits = bodyBits - bodyBits / 2
        var left = Array(body[0..<leftBits])
        var right = Array(body[leftBits...])
        for step in 0..<feistelRounds {
            let r = decrypt ? feistelRounds - 1 - step : step
            if r % 2 == 0 {
                xor(&left, roundValue(secret, r, right, width: left.count))
            } else {
                xor(&right, roundValue(secret, r, left, width: right.count))
            }
        }
        return left + right
    }

    private func unknownTemplate(_ detail: String) -> Base32KeyError {
        Base32KeyError(code: .unknownTemplate, message: "Invalid key: \(detail)")
    }

    private func unpack(_ body: Bits) throws -> [String: TemplateValue] {
        if number(body[0..<8]) != UInt64(definition.id) || body.suffix(pad).contains(1) {
            throw unknownTemplate("it was not made with template \(definition.id)")
        }
        var out: [String: TemplateValue] = [:]
        var at = 8
        for f in fields {
            guard let value = f.decode(number(body[at..<at + f.width])) else {
                throw unknownTemplate("\(f.name) is out of range")
            }
            out[f.name] = value
            at += f.width
        }
        return out
    }

    /// Makes a key that carries `values`, one per field. The keys are the
    /// same as in the npm package.
    public func sign<S: Collection>(_ values: [String: TemplateValue], secret: S) throws -> String where S.Element == UInt8 {
        let secret = try Base32Key.secretBytes(secret)
        if let unknown = values.keys.sorted().first(where: { name in !fields.contains { $0.name == name } }) {
            throw Base32KeyArgumentError("unknown field \(unknown)")
        }
        var body = bits(UInt64(definition.id), width: 8)
        for f in fields {
            guard let value = values[f.name] else { throw Base32KeyArgumentError("missing field \(f.name)") }
            body += bits(try f.encode(value), width: f.width)
        }
        body += Bits(repeating: 0, count: pad)
        if encrypt { body = feistel(secret, body, decrypt: false) }
        let all = body + tag(secret, body)
        let hex = stride(from: 0, to: all.count, by: 4).map { String(number(all[$0..<$0 + 4]), radix: 16) }.joined()
        return try Base32Key.fromHex(hex, options: keyOptions)
    }

    /// `sign` with a UTF-8 secret.
    public func sign(_ values: [String: TemplateValue], secret: String) throws -> String {
        try sign(values, secret: Array(secret.utf8))
    }

    /// Checks a key and returns its values: `.uint` for a uint, `.string`
    /// (`YYYY-MM-DD`) for a date, `.string` for an enum and `.bool` for a
    /// bool. A mistyped key throws the usual `Base32KeyError`; a key of
    /// another template gives `UNKNOWN_TEMPLATE`, one not signed with
    /// `secret` `INVALID_SIGNATURE` and one past its expires date `EXPIRED`.
    public func verify<S: Collection>(_ key: String, secret: S, options: TemplateVerifyOptions = .init()) throws -> [String: TemplateValue] where S.Element == UInt8 {
        var o = keyOptions
        o.letterCase = .auto
        o.normalize = !options.strict
        o.groups = groups
        let all = try paddedHex(key, o).unicodeScalars.flatMap { bits(UInt64(Int(String($0), radix: 16)!), width: 4) }
        var body = Array(all[0..<bodyBits])
        if !encrypt { _ = try unpack(body) }
        let secret = try Base32Key.secretBytes(secret)
        if tagBytes > 0 && !constantTimeEqual(Array(all[bodyBits...]), tag(secret, body)) {
            throw Base32KeyError(code: .invalidSignature, message: "Invalid key: the signature does not match")
        }
        if encrypt { body = feistel(secret, body, decrypt: true) }
        let values = try unpack(body)
        if let name = definition.expires, case .string(let s)? = values[name], let expires = TemplateDay(s) {
            let today: TemplateDay
            if let t = options.today {
                guard let day = TemplateDay(t) else {
                    throw Base32KeyArgumentError("today must be a date \"YYYY-MM-DD\", got \"\(t)\"")
                }
                today = day
            } else {
                today = TemplateDay(Date(), timeZone: TimeZone(identifier: "UTC")!)
            }
            if today > expires {
                throw Base32KeyError(code: .expired, message: "Invalid key: it expired on \(expires)")
            }
        }
        return values
    }

    /// `verify` with a UTF-8 secret.
    public func verify(_ key: String, secret: String, options: TemplateVerifyOptions = .init()) throws -> [String: TemplateValue] {
        try verify(key, secret: Array(secret.utf8), options: options)
    }

    /// Checks `key` against several templates and returns the one that fits
    /// with the key's values. If none fits, throws the `INVALID_SIGNATURE`
    /// error of a template whose layout fits, or else `UNKNOWN_TEMPLATE`.
    public static func verify(
        _ key: String, templates: [KeyTemplate], secret: String, options: TemplateVerifyOptions = .init()
    ) throws -> (template: KeyTemplate, values: [String: TemplateValue]) {
        var signatureError: Base32KeyError?
        for t in templates {
            do {
                return (t, try t.verify(key, secret: secret, options: options))
            } catch let e as Base32KeyError {
                switch e.code {
                case .invalidSignature:
                    signatureError = e
                case .unknownTemplate, .invalidPrefix:
                    continue
                case .invalidLength where e.message.contains(" groups, got "):
                    continue
                default:
                    throw e
                }
            }
        }
        if let e = signatureError { throw e }
        throw Base32KeyError(code: .unknownTemplate, message: "Invalid key: it matches none of the templates")
    }
}
