import Base32Key
import Foundation
import XCTest

/// The shared test-vectors.json at the repository root, as used by the npm
/// package and the Python and Go ports.
struct Vectors: Decodable {
    struct Format: Decodable {
        let grouped, ungrouped, groupedUnchecked, ungroupedUnchecked: String
    }
    struct Valid: Decodable { let hex: String; let upper, lower: Format }
    struct Invalid: Decodable { let key, code: String; let invalidGroups: [Int] }
    struct Bytes: Decodable { let hex, withLength: String }
    struct Signed: Decodable {
        let payloadHex, secret, key: String
        let tagBytes: Int
        let prefix: String?
        let `case`: LetterCase?
    }
    struct Prefixed: Decodable { let hex, prefix, key: String }
    struct Normalized: Decodable {
        let input, hex: String
        let prefix: String?
        let grouped: Bool?
        let `case`: LetterCase?
    }
    struct InvalidPrefixed: Decodable { let key, prefix, code: String }
    struct InvalidSigned: Decodable { let key, secret, code: String; let tagBytes: Int }
    struct GroupCount: Decodable {
        let key: String
        let groups: Int
        let valid: Bool
        let invalidGroups: [Int]
        let code: String?
    }
    struct AutoCase: Decodable { let key: String; let hex, code: String?; let invalidGroups: [Int]? }
    struct InputOptions: Decodable {
        let groups, limit: Int?
        let prefix: String?
        let grouped, checked: Bool?
        let `case`: LetterCase?

        var keyOptions: KeyOptions {
            KeyOptions(grouped: grouped ?? true, checked: checked ?? true, letterCase: self.case ?? .upper, prefix: prefix, groups: groups)
        }
    }
    struct Formatted: Decodable { let input, output: String; let options: InputOptions }
    struct Suggestion: Decodable { let input: String; let options: InputOptions; let suggestions: [String] }
    struct Template: Decodable {
        let definition: TemplateDefinition
        let secret, key: String
        let values: [String: TemplateValue]
    }
    struct InvalidTemplate: Decodable {
        let definition: TemplateDefinition
        let secret, key, code: String
        let today: String?
    }

    let valid: [Valid]
    let invalid: [Invalid]
    let bytes: [Bytes]
    let signed: [Signed]
    let prefixed: [Prefixed]
    let normalized: [Normalized]
    let invalidPrefixed: [InvalidPrefixed]
    let invalidSigned: [InvalidSigned]
    let groupCount: [GroupCount]
    let autoCase: [AutoCase]
    let formatted: [Formatted]
    let suggestions: [Suggestion]
    let templates: [Template]
    let invalidTemplates: [InvalidTemplate]

    static let shared: Vectors = {
        let url = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("test-vectors.json")
        return try! JSONDecoder().decode(Vectors.self, from: Data(contentsOf: url))
    }()
}

func hexBytes(_ hex: String) -> [UInt8] {
    var out: [UInt8] = []
    var i = hex.startIndex
    while i < hex.endIndex {
        let j = hex.index(i, offsetBy: 2)
        out.append(UInt8(hex[i..<j], radix: 16)!)
        i = j
    }
    return out
}

func assertCode(_ code: String, file: StaticString = #filePath, line: UInt = #line, _ body: () throws -> Void) {
    XCTAssertThrowsError(try body(), file: file, line: line) { error in
        guard let e = error as? Base32KeyError else {
            return XCTFail("expected Base32KeyError, got \(error)", file: file, line: line)
        }
        XCTAssertEqual(e.code.rawValue, code, file: file, line: line)
    }
}

final class VectorTests: XCTestCase {
    let v = Vectors.shared

    func testValid() throws {
        for vec in v.valid {
            for (letterCase, f) in [(LetterCase.upper, vec.upper), (.lower, vec.lower)] {
                let forms: [(Bool, Bool, String)] = [
                    (true, true, f.grouped), (false, true, f.ungrouped),
                    (true, false, f.groupedUnchecked), (false, false, f.ungroupedUnchecked),
                ]
                for (grouped, checked, key) in forms {
                    let o = KeyOptions(grouped: grouped, checked: checked, letterCase: letterCase)
                    XCTAssertEqual(try Base32Key.fromHex(vec.hex, options: o), key)
                    XCTAssertEqual(try Base32Key.toHex(key, options: o), vec.hex)
                    XCTAssertTrue(Base32Key.validate(key, options: o).valid)
                }
            }
        }
    }

    func testInvalid() {
        for vec in v.invalid {
            let res = Base32Key.validate(vec.key)
            XCTAssertFalse(res.valid, vec.key)
            XCTAssertEqual(res.code?.rawValue, vec.code, vec.key)
            XCTAssertEqual(res.invalidGroups, vec.invalidGroups, vec.key)
            XCTAssertThrowsError(try Base32Key.toHex(vec.key)) { error in
                let e = error as! Base32KeyError
                XCTAssertEqual(e.code.rawValue, vec.code)
                XCTAssertEqual(e.invalidGroups, vec.invalidGroups)
            }
        }
    }

    func testBytes() throws {
        for vec in v.bytes {
            let data = hexBytes(vec.hex)
            XCTAssertEqual(try Base32Key.fromBytes(data, withLength: true), vec.withLength)
            XCTAssertEqual(Array(try Base32Key.toBytes(vec.withLength, withLength: true)), data)
        }
    }

    func testSigned() throws {
        for vec in v.signed {
            let o = KeyOptions(letterCase: vec.case ?? .upper, prefix: vec.prefix)
            let payload = hexBytes(vec.payloadHex)
            XCTAssertEqual(try Base32Key.signKey(payload, secret: vec.secret, tagBytes: vec.tagBytes, options: o), vec.key)
            XCTAssertEqual(Array(try Base32Key.verifyKey(vec.key, secret: vec.secret, tagBytes: vec.tagBytes, options: o)), payload)
        }
        for vec in v.invalidSigned {
            assertCode(vec.code) { _ = try Base32Key.verifyKey(vec.key, secret: vec.secret, tagBytes: vec.tagBytes) }
        }
    }

    func testPrefixed() throws {
        for vec in v.prefixed {
            let o = KeyOptions(prefix: vec.prefix)
            XCTAssertEqual(try Base32Key.fromHex(vec.hex, options: o), vec.key)
            XCTAssertEqual(try Base32Key.toHex(vec.key, options: o), vec.hex)
        }
        for vec in v.invalidPrefixed {
            assertCode(vec.code) { _ = try Base32Key.toHex(vec.key, options: KeyOptions(prefix: vec.prefix)) }
            XCTAssertEqual(Base32Key.validate(vec.key, options: KeyOptions(prefix: vec.prefix)).code?.rawValue, vec.code)
        }
    }

    func testNormalized() throws {
        for vec in v.normalized {
            let o = KeyOptions(grouped: vec.grouped ?? true, letterCase: vec.case ?? .upper, prefix: vec.prefix, normalize: true)
            XCTAssertEqual(try Base32Key.toHex(vec.input, options: o), vec.hex, vec.input)
        }
    }

    func testGroupCount() {
        for vec in v.groupCount {
            let res = Base32Key.validate(vec.key, options: KeyOptions(groups: vec.groups))
            XCTAssertEqual(res.valid, vec.valid, vec.key)
            XCTAssertEqual(res.invalidGroups, vec.invalidGroups, vec.key)
            XCTAssertEqual(res.code?.rawValue, vec.code, vec.key)
        }
    }

    func testAutoCase() throws {
        let o = KeyOptions(letterCase: .auto)
        for vec in v.autoCase {
            if let hex = vec.hex {
                XCTAssertEqual(try Base32Key.toHex(vec.key, options: o), hex)
            } else {
                let res = Base32Key.validate(vec.key, options: o)
                XCTAssertEqual(res.code?.rawValue, vec.code, vec.key)
                XCTAssertEqual(res.invalidGroups, vec.invalidGroups, vec.key)
            }
        }
    }

    func testFormatted() {
        for vec in v.formatted {
            XCTAssertEqual(Base32Key.formatInput(vec.input, options: vec.options.keyOptions), vec.output, vec.input)
        }
    }

    func testSuggestions() {
        for vec in v.suggestions {
            let got = Base32Key.suggest(vec.input, options: vec.options.keyOptions, limit: vec.options.limit ?? 5)
            XCTAssertEqual(got, vec.suggestions, vec.input)
        }
    }

    func testTemplates() throws {
        for vec in v.templates {
            let t = try KeyTemplate(vec.definition)
            XCTAssertEqual(try t.sign(vec.values, secret: vec.secret), vec.key)
            XCTAssertEqual(try t.verify(vec.key, secret: vec.secret, options: .init(today: "2020-01-01")), vec.values)
        }
        for vec in v.invalidTemplates {
            let t = try KeyTemplate(vec.definition)
            assertCode(vec.code) { _ = try t.verify(vec.key, secret: vec.secret, options: .init(today: vec.today)) }
        }
    }
}
