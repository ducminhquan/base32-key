import Base32Key
import Foundation
import XCTest

/// A seeded generator, so random tests repeat.
struct SplitMix64: RandomNumberGenerator {
    var state: UInt64
    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }
}

struct ZeroGenerator: RandomNumberGenerator {
    mutating func next() -> UInt64 { 0 }
}

func assertArgumentError(file: StaticString = #filePath, line: UInt = #line, _ body: () throws -> Void) {
    XCTAssertThrowsError(try body(), file: file, line: line) { error in
        XCTAssertTrue(error is Base32KeyArgumentError, "expected Base32KeyArgumentError, got \(error)", file: file, line: line)
    }
}

final class ExtraTests: XCTestCase {
    func testErrors() throws {
        XCTAssertEqual(try Base32Key.fromHex("0xC0FFEE"), "222ET-3ZZGN")
        for bad in ["", "0x", "xyz"] {
            assertCode("INVALID_HEX") { _ = try Base32Key.fromHex(bad) }
        }
        assertArgumentError { _ = try Base32Key.fromBytes([UInt8]()) }
        assertArgumentError { _ = try Base32Key.fromBytes([1], withLength: true, options: KeyOptions(grouped: false)) }
        assertArgumentError { _ = try Base32Key.toBytes("22222", withLength: true, options: KeyOptions(grouped: false)) }
        assertArgumentError { _ = try Base32Key.toBytes("22222", withLength: true, length: 2) }
        assertArgumentError { _ = try Base32Key.fromHex("ab", options: KeyOptions(letterCase: .auto)) }
        assertCode("CHECKSUM_MISMATCH") { _ = try Base32Key.toBytes("222ET-3ZZGX", withLength: true) }
        assertCode("CHECKSUM_MISMATCH") { _ = try Base32Key.toBytes("222ET-3ZZGX") }
        let key = try Base32Key.fromBytes([0, 1, 2], withLength: true)
        assertCode("INVALID_LENGTH") { _ = try Base32Key.toBytes(String(key.dropLast(6)), withLength: true) }
        XCTAssertEqual(Array(try Base32Key.toBytes("222ET-3ZZGN")), [0xC0, 0xFF, 0xEE])
        XCTAssertEqual(Array(try Base32Key.toBytes("2222", options: KeyOptions(checked: false))), [0])
        XCTAssertThrowsError(try Base32Key.toHex("222EX-3ZZGN-2222")) { error in
            XCTAssertEqual((error as! Base32KeyError).message, "Invalid key: groups 1, 3 have a check digit that does not match")
        }
        XCTAssertThrowsError(try Base32Key.toHex("222ET-3ZZGX")) { error in
            XCTAssertEqual((error as! Base32KeyError).message, "Invalid key: group 2 has a check digit that does not match")
        }
        assertArgumentError { _ = try Base32Key.fromHex("ab", options: KeyOptions(prefix: "L-C")) }
        assertArgumentError { _ = try Base32Key.toHex("ab", options: KeyOptions(prefix: "L-C")) }
    }

    func testSignErrors() throws {
        for n in [3, 33] {
            assertArgumentError { _ = try Base32Key.signKey([UInt8](), secret: "s", tagBytes: n) }
            assertArgumentError { _ = try Base32Key.verifyKey("22222", secret: "s", tagBytes: n) }
        }
        assertArgumentError { _ = try Base32Key.signKey([UInt8](), secret: "") }
        let key = try Base32Key.signKey([1, 2], secret: "s")
        assertArgumentError { _ = try Base32Key.verifyKey(key, secret: "") }
        assertCode("CHECKSUM_MISMATCH") { _ = try Base32Key.verifyKey("222ET-3ZZGX", secret: "s") }
        let short = try Base32Key.fromBytes([1], withLength: true)
        assertCode("INVALID_SIGNATURE") { _ = try Base32Key.verifyKey(short, secret: "s") }
        // Byte secrets and UTF-8 string secrets agree.
        XCTAssertEqual(try Base32Key.signKey([7], secret: Array("k".utf8)), try Base32Key.signKey([7], secret: "k"))
    }

    func testGenerateKey() throws {
        let key = try Base32Key.generateKey()
        XCTAssertEqual(key.count, 23)
        XCTAssertTrue(Base32Key.validate(key).valid)
        var zero = ZeroGenerator()
        XCTAssertEqual(try Base32Key.generateKey(groups: 1, options: KeyOptions(letterCase: .lower, prefix: "LC"), using: &zero), "LC-aaaaa")
        XCTAssertEqual(try Base32Key.generateKey(groups: 1, options: KeyOptions(grouped: false), using: &zero), "22222")
        var calls = 0
        _ = try Base32Key.generateKey { _ in
            calls += 1
            return calls > 2
        }
        XCTAssertEqual(calls, 3)
        assertCode("GENERATION_FAILED") { _ = try Base32Key.generateKey(maxAttempts: 2) { _ in false } }
        assertArgumentError { _ = try Base32Key.generateKey(groups: -1) }
        assertArgumentError { _ = try Base32Key.generateKey(options: KeyOptions(prefix: "a b")) }
        // Digits are uniform: every character shows up in many keys.
        var rng = SplitMix64(state: 1)
        var seen: [Character: Int] = [:]
        for _ in 0..<400 {
            for c in try Base32Key.generateKey(groups: 2, using: &rng) where c != "-" { seen[c, default: 0] += 1 }
        }
        XCTAssertEqual(seen.count, 32)
    }

    func testGroupsErrors() throws {
        let o = KeyOptions(groups: 2)
        XCTAssertThrowsError(try Base32Key.toHex("222ET", options: o)) { error in
            let e = error as! Base32KeyError
            XCTAssertEqual(e.code, .invalidLength)
            XCTAssertEqual(e.message, "Invalid key: expected 2 groups, got 1")
            XCTAssertEqual(e.invalidGroups, [1])
        }
        XCTAssertEqual(try Base32Key.toHex("222ET-3ZZGN", options: o), "c0ffee")
        assertArgumentError { _ = try Base32Key.toHex("222ET", options: KeyOptions(groups: 0)) }
        assertArgumentError { _ = try Base32Key.toHex("222ET", options: KeyOptions(grouped: false, groups: 1)) }
        XCTAssertTrue(Base32Key.validate("2222", options: KeyOptions(grouped: false, checked: false, groups: 3)).valid)
    }

    func testAutoCaseElsewhere() throws {
        let key = try Base32Key.signKey([0, 42], secret: "s3cret", options: KeyOptions(letterCase: .lower))
        XCTAssertEqual(Array(try Base32Key.verifyKey(key, secret: "s3cret", options: KeyOptions(letterCase: .auto))), [0, 42])
    }

    func testToBytesLength() throws {
        XCTAssertEqual(Array(try Base32Key.toBytes("222ET-3ZZGN", length: 5)), [0, 0, 0xC0, 0xFF, 0xEE])
        XCTAssertEqual(try Base32Key.toBytes(try Base32Key.fromHex("0"), length: 0).count, 0)
        assertCode("INVALID_LENGTH") { _ = try Base32Key.toBytes("222ET-3ZZGN", length: 2) }
        assertArgumentError { _ = try Base32Key.toBytes("222ET-3ZZGN", length: -1) }
        assertCode("CHECKSUM_MISMATCH") { _ = try Base32Key.toBytes("222ET-3ZZGX", length: 4) }
    }

    func testSuggestEdges() {
        XCTAssertEqual(Base32Key.suggest("222et-3zzng"), ["222ET-3ZZGN"])
        XCTAssertEqual(Base32Key.suggest("XX-222TE-3ZZGN", options: KeyOptions(prefix: "LC")), [])
        XCTAssertEqual(Base32Key.suggest("222TE", options: KeyOptions(groups: 2)), [])
        XCTAssertEqual(Base32Key.formatInput("lc", options: KeyOptions(prefix: "LC")), "LC")
        XCTAssertEqual(Base32Key.formatInput("x222et", options: KeyOptions(prefix: "LC")), "LC-X222E-T")
    }

    /// The Go port's fuzz targets, run on seeded random input.
    func testRandomRoundTrips() throws {
        var rng = SplitMix64(state: 42)
        for _ in 0..<2000 {
            let data = (0..<Int.random(in: 1...40, using: &rng)).map { _ in UInt8.random(in: 0...255, using: &rng) }
            let flags = UInt8.random(in: 0...255, using: &rng)
            let o = KeyOptions(grouped: flags & 1 != 0, checked: flags & 2 != 0, letterCase: flags & 4 != 0 ? .lower : .upper, normalize: flags & 8 != 0)
            let key = try Base32Key.fromBytes(data, options: o)
            let hex: String = data.map { ($0 < 16 ? "0" : "") + String($0, radix: 16) }.joined()
            var want = String(hex.drop { $0 == "0" })
            if want.isEmpty { want = "0" }
            XCTAssertEqual(try Base32Key.toHex(key, options: o), want)
            XCTAssertTrue(Base32Key.validate(key, options: o).valid)
            XCTAssertEqual(Array(try Base32Key.toBytes(key, length: data.count, options: o)), data)
            if o.grouped {
                let withLength = try Base32Key.fromBytes(data, withLength: true, options: o)
                XCTAssertEqual(Array(try Base32Key.toBytes(withLength, withLength: true, options: o)), data)
            }
        }
    }

    func testRandomDecoding() {
        var rng = SplitMix64(state: 7)
        let pool = Array("23456789ABCDEFGHJKLMNPQRSTUVWXYZabcdefghijkmnpqrstuvwxyz0O1Il- é")
        for _ in 0..<3000 {
            let key = String((0..<Int.random(in: 0...30, using: &rng)).map { _ in pool.randomElement(using: &rng)! })
            let flags = UInt8.random(in: 0...255, using: &rng)
            var o = KeyOptions(
                grouped: flags & 1 != 0, checked: flags & 2 != 0,
                letterCase: flags & 16 != 0 ? .auto : flags & 4 != 0 ? .lower : .upper,
                prefix: flags & 128 != 0 ? "LC" : nil, normalize: flags & 8 != 0)
            if o.grouped && flags & 32 != 0 { o.groups = Int(flags >> 6) + 1 }
            let res = Base32Key.validate(key, options: o)
            let decoded = try? Base32Key.toHex(key, options: o)
            XCTAssertEqual(res.valid, decoded != nil, key)
            XCTAssertEqual(res.valid, res.invalidGroups.isEmpty && res.code == nil, key)
            let formatted = Base32Key.formatInput(key, options: o)
            XCTAssertEqual(Base32Key.formatInput(formatted, options: o), formatted, key)
            let suggestions = Base32Key.suggest(key, options: o)
            XCTAssertLessThanOrEqual(suggestions.count, 5)
            var normalized = o
            normalized.normalize = true
            if Base32Key.validate(key, options: normalized).valid { XCTAssertEqual(suggestions, [], key) }
            for s in suggestions { XCTAssertTrue(Base32Key.validate(s, options: normalized).valid, "\(key) -> \(s)") }
        }
    }
}

/// The examples in swift/README.md.
final class ReadmeTests: XCTestCase {
    func testExamples() throws {
        XCTAssertEqual(try Base32Key.fromHex("c0ffee", options: KeyOptions(grouped: false, letterCase: .lower)), "nb99qj")
        XCTAssertEqual(try Base32Key.fromBytes([0x00, 0xFF], withLength: true), "2224C-229ZN")
        let key = try Base32Key.signKey([0x00, 0x00, 0x01, 0x2A], secret: "s3cret")
        XCTAssertEqual(key, "222BA-22222-22BCC-8255N-DK73S")
        XCTAssertEqual(try Base32Key.verifyKey(key, secret: "s3cret"), Data([0x00, 0x00, 0x01, 0x2A]))
        XCTAssertEqual(try Base32Key.toHex("lc 222et 3zzgn", options: KeyOptions(prefix: "LC", normalize: true)), "c0ffee")
        let res = Base32Key.validate("222ET", options: KeyOptions(groups: 4))
        XCTAssertEqual(res.invalidGroups, [1, 2, 3])
        XCTAssertEqual(res.code, .invalidLength)
        XCTAssertEqual(Base32Key.formatInput("222et3zzgn22", options: KeyOptions(groups: 2)), "222ET-3ZZGN")
        XCTAssertEqual(Base32Key.suggest("222TE-3ZZGN"), ["222ET-3ZZGN"])
        let used: Set<String> = []
        XCTAssertEqual(try Base32Key.generateKey(groups: 3, options: KeyOptions(prefix: "LC")) { !used.contains($0) }.count, 20)
        var definition = TemplateDefinition.voucher
        definition.prefix = "LC"
        let voucher = try KeyTemplate(definition)
        let voucherKey = try voucher.sign(["campaign": 12, "expires": "2026-12-31", "amount": 50000, "serial": 1], secret: "s3cret")
        XCTAssertEqual(voucherKey, "LC-262EC-39Y2M-2EJ2F-22A2W-Q352U-DURHQ")
        XCTAssertNoThrow(try voucher.verify(voucherKey, secret: "s3cret", options: TemplateVerifyOptions(today: Date(timeIntervalSince1970: 1_790_000_000), timeZone: .current)))
    }
}
