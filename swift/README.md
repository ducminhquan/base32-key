# base32-key for Swift

[![Swift versions](https://img.shields.io/endpoint?url=https%3A%2F%2Fswiftpackageindex.com%2Fapi%2Fpackages%2Fducminhquan%2Fbase32-key%2Fbadge%3Ftype%3Dswift-versions)](https://swiftpackageindex.com/ducminhquan/base32-key)
[![Swift platforms](https://img.shields.io/endpoint?url=https%3A%2F%2Fswiftpackageindex.com%2Fapi%2Fpackages%2Fducminhquan%2Fbase32-key%2Fbadge%3Ftype%3Dplatforms)](https://swiftpackageindex.com/ducminhquan/base32-key)

A native Swift port of [base32-key](https://github.com/ducminhquan/base32-key): the same alphabets, the same check digit per group and the same keys. It is tested against the shared [test-vectors.json](https://github.com/ducminhquan/base32-key/blob/master/test-vectors.json), so keys made in JavaScript, Python or Go decode here and the other way round.

Add the package with Swift Package Manager. The manifest is at the root of the repository, and Swift versions use the same tags as the npm package (3.3.0 and later):

```swift
dependencies: [
    .package(url: "https://github.com/ducminhquan/base32-key.git", from: "3.3.0"),
],
targets: [
    .target(name: "App", dependencies: [.product(name: "Base32Key", package: "base32-key")]),
]
```

In Xcode: _File → Add Package Dependencies…_ and enter `https://github.com/ducminhquan/base32-key`. The package page and its documentation are on the [Swift Package Index](https://swiftpackageindex.com/ducminhquan/base32-key).

Swift 5.9 or later on macOS 10.15, iOS 13, tvOS 13, watchOS 6, visionOS 1 and Linux. HMAC-SHA256 comes from CryptoKit on Apple platforms and from [swift-crypto](https://github.com/apple/swift-crypto) on Linux, so Apple apps get no extra dependency.

```swift
import Base32Key

try Base32Key.fromHex("c0ffee")                         // "222ET-3ZZGN"
try Base32Key.toHex("222ET-3ZZGN")                      // "c0ffee"
try Base32Key.fromHex("c0ffee", options: KeyOptions(grouped: false, letterCase: .lower))  // "nb99qj"
try Base32Key.fromBytes([0x00, 0xff], withLength: true) // "2224C-229ZN"
Base32Key.validate("222ET-3ZZGX")                       // valid: false, invalidGroups: [1], code: CHECKSUM_MISMATCH

do {
    _ = try Base32Key.toHex("222ET-3ZZGX")
} catch let error as Base32KeyError {
    print(error.code, error.invalidGroups)              // CHECKSUM_MISMATCH [1]
}
```

### Random and signed keys

```swift
try Base32Key.generateKey()                             // e.g. "K7RQX-2HMTD-9WCJA-PNE4F" (80 random bits)
try Base32Key.generateKey(groups: 3, options: KeyOptions(prefix: "LC")) { !used.contains($0) }

let key = try Base32Key.signKey([0x00, 0x00, 0x01, 0x2a], secret: "s3cret")  // "222BA-22222-22BCC-8255N-DK73S"
try Base32Key.verifyKey(key, secret: "s3cret")          // Data([0x00, 0x00, 0x01, 0x2a])
try Base32Key.verifyKey(key, secret: "wrong")           // throws Base32KeyError, code INVALID_SIGNATURE
```

Signed keys are the same as `signKey` in the npm package. `tagBytes` (4 to 32, default 5) sets the tag length. Secrets are strings (UTF-8) or bytes.

### Key templates: vouchers, activation codes, order numbers

A key template packs typed fields into a signed key, so a voucher carries its campaign, expiry date and amount and a shop can check it offline. The definitions, layout and keys are the same as in the other languages (see [SPEC.md](https://github.com/ducminhquan/base32-key/blob/master/SPEC.md#key-templates)).

```swift
var definition = TemplateDefinition.voucher
definition.prefix = "LC"
let voucher = try KeyTemplate(definition)
let key = try voucher.sign(["campaign": 12, "expires": "2026-12-31", "amount": 50000, "serial": 1], secret: "s3cret")
// "LC-262EC-39Y2M-2EJ2F-22A2W-Q352U-DURHQ"
try voucher.verify(key, secret: "s3cret")
// ["campaign": 12, "expires": "2026-12-31", "amount": 50000, "serial": 1]

// Order numbers that do not reveal how many orders there are: encrypted, no tag.
let order = try KeyTemplate(json: Data(#"{"id": 9, "fields": [{"name": "order", "type": "uint", "bits": 40}], "encrypt": true, "tagBytes": 0, "prefix": "DH"}"#.utf8))
try order.sign(["order": 12345], secret: "s3cret")      // "DH-TPV5H-CLKPF-GL6QP"
```

Fields are `uint` (`bits`, optional `unit`), `date` (`"YYYY-MM-DD"`, or `.date(someDate)`), `enum` (`values`) and `bool`. Values are `TemplateValue`s, written as literals. `verify` throws `INVALID_SIGNATURE` for a forged key, `UNKNOWN_TEMPLATE` for a key of another template and `EXPIRED` after the `expires` field's date. Pass `TemplateVerifyOptions(today: Date(), timeZone: .current)` to check the expiry by the local date where the key is redeemed. `KeyTemplate.verify(_:templates:secret:)` checks a key against several templates and returns the one that fits with its values. The presets are `.voucher`, `.activation` and `.member`.

### Options

`KeyOptions` has the same defaults as the npm package:

- `grouped`, `checked`, `letterCase` (`.upper` or `.lower`; decoding also takes `.auto`, which tries both): the key format.
- `prefix`: letters and digits put in front, e.g. `fromHex("c0ffee", options: KeyOptions(prefix: "LC"))` gives `"LC-222ET-3ZZGN"`. Decoding requires it and throws `INVALID_PREFIX` otherwise.
- `normalize` (decoding): ignore spaces and hyphens and fold the case, so `"lc 222et 3zzgn"` with prefix `LC` decodes to `"c0ffee"`.
- `groups` (decoding): the key must have exactly that many groups, e.g. `validate("222ET", options: KeyOptions(groups: 4))` gives `invalidGroups: [1, 2, 3]`, `INVALID_LENGTH`.

`toBytes(_:length:)` left-pads the result with zero bytes to that size. Options that can never work, such as a prefix with punctuation, throw `Base32KeyArgumentError` instead of `Base32KeyError`.

### Input fields

```swift
Base32Key.formatInput("222et3zz")                       // "222ET-3ZZ", while the user types
Base32Key.formatInput("222et3zzgn22", options: KeyOptions(groups: 2))  // "222ET-3ZZGN"
Base32Key.suggest("222TE-3ZZGN")                        // ["222ET-3ZZGN"], for a "Did you mean" hint
```

## Development

```sh
swift test   # from the repository root
```

The tests read `test-vectors.json` from the repository root, so they share the vectors with the npm package and the other ports.
