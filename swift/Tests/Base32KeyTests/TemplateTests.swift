import Base32Key
import Foundation
import XCTest

final class TemplateTests: XCTestCase {
    let voucherValues: [String: TemplateValue] = ["campaign": 12, "expires": "2026-12-31", "amount": 50000, "serial": 1]

    func lcVoucher() throws -> KeyTemplate {
        var d = TemplateDefinition.voucher
        d.prefix = "LC"
        return try KeyTemplate(d)
    }

    func testRoundTrip() throws {
        let voucher = try lcVoucher()
        XCTAssertEqual(voucher.groups, 6)
        var values = voucherValues
        // A Date counts by its calendar day in the given time zone.
        let lateEvening = Date(timeIntervalSince1970: 1_798_757_999)  // 2026-12-31 22:59:59 UTC
        values["expires"] = .date(lateEvening)
        let key = try voucher.sign(values, secret: "s3cret")
        XCTAssertEqual(key, "LC-262EC-39Y2M-2EJ2F-22A2W-Q352U-DURHQ")
        let typed = key.replacingOccurrences(of: "-", with: " ").lowercased()
        let got = try voucher.verify(typed, secret: "s3cret", options: .init(today: "2026-12-31"))
        XCTAssertEqual(got, voucherValues)
        XCTAssertEqual(got["expires"]?.dateValue, Date(timeIntervalSince1970: 1_798_675_200))
        XCTAssertEqual(got["amount"]?.uintValue, 50000)
        XCTAssertThrowsError(try voucher.verify(typed, secret: "s3cret", options: .init(strict: true)))
        assertCode("EXPIRED") { _ = try voucher.verify(key, secret: "s3cret", options: .init(today: "2027-01-01")) }
        assertArgumentError { _ = try voucher.verify(key, secret: "") }
        assertArgumentError { _ = try voucher.verify(key, secret: "s3cret", options: .init(today: "tomorrow")) }
        let utcMinus = TimeZone(secondsFromGMT: -3600)!
        // 2027-01-01 00:30 UTC is still 2026-12-31 an hour west of UTC.
        let justAfter = Date(timeIntervalSince1970: 1_798_763_400)
        XCTAssertNoThrow(try voucher.verify(key, secret: "s3cret", options: .init(today: justAfter, timeZone: utcMinus)))
        assertCode("EXPIRED") { _ = try voucher.verify(key, secret: "s3cret", options: .init(today: justAfter, timeZone: TimeZone(identifier: "UTC")!)) }

        let activation = try KeyTemplate(.activation)
        let far = try activation.sign(["product": 1, "expires": "2199-01-01", "serial": 2], secret: "k")
        XCTAssertNoThrow(try activation.verify(far, secret: "k"))
        let old = try activation.sign(["product": 1, "expires": "2020-01-02", "serial": 2], secret: "k")
        assertCode("EXPIRED") { _ = try activation.verify(old, secret: "k") }
    }

    func testEncryption() throws {
        let order = try KeyTemplate(TemplateDefinition(id: 9, fields: [.uint("order", bits: 40)], tagBytes: 0, encrypt: true))
        var firsts: Set<Substring> = []
        for n in 0..<200 as Range<UInt64> {
            let key = try order.sign(["order": .uint(n)], secret: "s")
            firsts.insert(key.prefix(5))
            XCTAssertEqual(try order.verify(key, secret: "s")["order"], .uint(n))
        }
        XCTAssertGreaterThan(firsts.count, 150)
        var member = TemplateDefinition.member
        member.tagBytes = 8
        member.encrypt = true
        let tpl = try KeyTemplate(member)
        let key = try tpl.sign(["member": 42, "tier": "platinum"], secret: "s")
        XCTAssertEqual(tpl.groups, 6)
        XCTAssertEqual(try tpl.verify(key, secret: "s")["tier"], "platinum")
    }

    func testVerifyErrors() throws {
        let voucher = try lcVoucher()
        assertCode("INVALID_PREFIX") { _ = try voucher.verify("XX-262EC", secret: "s") }
        assertCode("INVALID_LENGTH") { _ = try voucher.verify("LC-262EC", secret: "s") }
        let enumTemplate = try KeyTemplate(TemplateDefinition(id: 3, fields: [.enum("tier", values: ["a", "b", "c"])]))
        let raw = try KeyTemplate(TemplateDefinition(id: 3, fields: [.uint("tier", bits: 2)]))
        let key = try raw.sign(["tier": 3], secret: "s")
        assertCode("UNKNOWN_TEMPLATE") { _ = try enumTemplate.verify(key, secret: "s") }
    }

    func testVerifySeveral() throws {
        let voucher = try lcVoucher()
        var activation = TemplateDefinition.activation
        activation.prefix = "LC"
        let templates = [try KeyTemplate(.member), try KeyTemplate(activation), voucher]
        let key = try voucher.sign(voucherValues, secret: "s3cret")
        let o = TemplateVerifyOptions(today: "2026-01-01")
        let (tpl, values) = try KeyTemplate.verify(key, templates: templates, secret: "s3cret", options: o)
        XCTAssertEqual(tpl.definition, voucher.definition)
        XCTAssertEqual(values["amount"], 50000)
        assertCode("INVALID_SIGNATURE") { _ = try KeyTemplate.verify(key, templates: templates, secret: "wrong", options: o) }
        assertCode("UNKNOWN_TEMPLATE") { _ = try KeyTemplate.verify(key, templates: Array(templates.prefix(1)), secret: "s3cret", options: o) }
        assertCode("INVALID_CHARACTER") { _ = try KeyTemplate.verify(key.dropLast() + "!", templates: templates, secret: "s3cret", options: o) }
        assertArgumentError { _ = try KeyTemplate.verify(key, templates: templates, secret: "", options: o) }
    }

    func testSignErrors() throws {
        let voucher = try lcVoucher()
        func with(_ name: String, _ value: TemplateValue?) -> [String: TemplateValue] {
            var out = voucherValues
            out[name] = value
            return out
        }
        for values in [
            with("extra", 1), with("serial", nil), with("amount", 50001), with("amount", true),
            with("amount", "1000"), with("amount", 70_000_000), with("expires", "2019-12-31"),
            with("expires", "2026-02-30"), with("expires", "2026-1-01"), with("expires", 5),
        ] {
            assertArgumentError { _ = try voucher.sign(values, secret: "s") }
        }
        assertArgumentError { _ = try voucher.sign(voucherValues, secret: "") }
        let flags = try KeyTemplate(TemplateDefinition(id: 4, fields: [.bool("on"), .enum("color", values: ["red", "blue"])]))
        assertArgumentError { _ = try flags.sign(["on": 1, "color": "red"], secret: "s") }
        assertArgumentError { _ = try flags.sign(["on": true, "color": "green"], secret: "s") }
        for on in [true, false] {
            let key = try flags.sign(["on": .bool(on), "color": "blue"], secret: "s")
            XCTAssertEqual(try flags.verify(key, secret: "s"), ["on": .bool(on), "color": "blue"])
        }
    }

    func testDefinitionErrors() throws {
        let n: [TemplateField] = [.uint("n", bits: 8)]
        let big = (0..<6).map { TemplateField.uint("n\($0)", bits: 48) }
        for d in [
            TemplateDefinition(id: 256, fields: n),
            TemplateDefinition(id: -1, fields: n),
            TemplateDefinition(id: 1, fields: n, tagBytes: 0),
            TemplateDefinition(id: 1, fields: n, tagBytes: 3),
            TemplateDefinition(id: 1, fields: n, tagBytes: 33),
            TemplateDefinition(id: 1, fields: n, case: .auto),
            TemplateDefinition(id: 1, fields: n, prefix: "a-b"),
            TemplateDefinition(id: 1, fields: []),
            TemplateDefinition(id: 1, fields: [.uint("1n", bits: 8)]),
            TemplateDefinition(id: 1, fields: [.uint("n", bits: 49)]),
            TemplateDefinition(id: 1, fields: [TemplateField(name: "n", type: .uint)]),
            TemplateDefinition(id: 1, fields: [.uint("n", bits: 8, unit: 1 << 53)]),
            TemplateDefinition(id: 1, fields: [.uint("n", bits: 8, unit: 0)]),
            TemplateDefinition(id: 1, fields: [.date("n", bits: 7)]),
            TemplateDefinition(id: 1, fields: [.enum("n", values: ["a"])]),
            TemplateDefinition(id: 1, fields: [.enum("n", values: ["a", "a"])]),
            TemplateDefinition(id: 1, fields: [.enum("n", values: ["a", ""])]),
            TemplateDefinition(id: 1, fields: [.bool("n"), .bool("n")]),
            TemplateDefinition(id: 1, fields: n, expires: "n"),
            TemplateDefinition(id: 1, fields: big),
        ] {
            assertArgumentError { _ = try KeyTemplate(d) }
        }
        XCTAssertThrowsError(try KeyTemplate(json: Data("{".utf8)))
        XCTAssertThrowsError(try KeyTemplate(json: Data(#"{"id":1,"fields":[{"name":"n","type":"float"}]}"#.utf8)))
        for (_, preset) in TemplateDefinition.presets { XCTAssertNoThrow(try KeyTemplate(preset)) }
    }

    func testJSONDefinition() throws {
        let json = #"{"id": 9, "fields": [{"name": "order", "type": "uint", "bits": 40}], "encrypt": true, "tagBytes": 0, "prefix": "DH"}"#
        let order = try KeyTemplate(json: Data(json.utf8))
        XCTAssertEqual(try order.sign(["order": 12345], secret: "s3cret"), "DH-TPV5H-CLKPF-GL6QP")
        let encoded = try JSONEncoder().encode(order.definition)
        XCTAssertEqual(try JSONDecoder().decode(TemplateDefinition.self, from: encoded), order.definition)
    }
}
