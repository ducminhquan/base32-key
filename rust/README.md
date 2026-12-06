# base32-key for Rust

A Rust port of [base32-key](https://github.com/ducminhquan/base32-key): human-friendly keys such as `222ET-3ZZGN`, with the same alphabets, the same check digit per group and the same keys as the npm package and the Python and Go ports. It is tested against the shared [test-vectors.json](https://github.com/ducminhquan/base32-key/blob/master/test-vectors.json), so a key made in one language decodes in the others.

[![crates.io](https://img.shields.io/crates/v/base32-key.svg)](https://crates.io/crates/base32-key)
[![docs.rs](https://img.shields.io/docsrs/base32-key)](https://docs.rs/base32-key)
[![CI](https://github.com/ducminhquan/base32-key/actions/workflows/ci.yml/badge.svg)](https://github.com/ducminhquan/base32-key/actions/workflows/ci.yml)

```sh
cargo add base32-key
```

Rust 1.85 or later. No `unsafe` code. The library depends only on the RustCrypto HMAC and SHA-256 crates, `subtle` and `getrandom`.

```rust
use base32_key::{from_hex, to_hex, ErrorCode, Options};

let key = from_hex("c0ffee", &Options::default())?; // "222ET-3ZZGN"
let err = to_hex("222ET-3ZZGX", &Options::default()).unwrap_err();
assert_eq!(err.code(), ErrorCode::ChecksumMismatch);
assert_eq!(err.invalid_groups(), &[1]); // the second group has the typo
```

### Options

Start from `Options::default()` (grouped, checked, uppercase) and change what you need, with the fields or the builder methods:

- `grouped`, `checked`, `case` (`Case::Upper`, `Case::Lower`): the key format.
- `prefix`: letters and digits put in front, e.g. `LC-222ET-3ZZGN`. Decoding requires it and fails with `INVALID_PREFIX` otherwise.
- `normalize` (decoding only): ignore spaces and hyphens and fold the case, so `"lc 222et 3zzgn"` with `.prefix("LC")` decodes.
- `Case::Auto` (decoding only): try both alphabets and keep the one whose check digits match.
- `groups` (decoding only): the key must have exactly that many groups; otherwise `INVALID_LENGTH`, with the missing or extra groups in `invalid_groups()`.

```rust
let options = Options::default().prefix("LC").normalize();
assert_eq!(to_hex(" lc 222et 3zzgn ", &options)?, "c0ffee");
```

`validate` returns a `Validation { valid, invalid_groups, code }` instead of an error. `from_bytes` and `to_bytes` take a `with_length` flag like the npm package (the first group stores the byte count, so leading zero bytes survive and cut keys are detected), and `to_bytes_length` decodes to a fixed number of bytes.

Errors carry a `code()` with the same names as the other languages (`INVALID_CHARACTER`, `INVALID_LENGTH`, `CHECKSUM_MISMATCH`, `INVALID_PREFIX`, `INVALID_SIGNATURE`, ...). A mistake in the calling code rather than in the key, such as a prefix with a hyphen, gives `ErrorCode::InvalidOptions`.

### Random and signed keys

```rust
use base32_key::{generate_key, sign_key, verify_key, GenerateOptions};

let key = generate_key(&GenerateOptions::default())?; // e.g. "K7RQX-2HMTD-9WCJA-PNE4F", 80 random bits
// also groups, filter (reject keys already in use) and max_attempts

let signed = sign_key(&[0, 0, 42], b"s3cret", &Options::default())?;
// "222AF-22222-223CQ-C3JCL-3HCR4", the same key signKey makes in Node.js
let payload = verify_key(&signed, b"s3cret", &Options::default())?; // [0, 0, 42]
// a wrong secret gives INVALID_SIGNATURE
```

`sign_key_with_tag` and `verify_key_with_tag` take a tag length from 4 to 32 bytes (default 5).

### Key templates: vouchers, activation codes, order numbers

A key template packs typed fields into a signed key, so a voucher carries its campaign, expiry date and amount and a shop can check it offline. The definitions, layout and keys are the same as `base32-key/template` in the npm package (see [SPEC.md](https://github.com/ducminhquan/base32-key/blob/master/SPEC.md#key-templates)).

```rust
use base32_key::template::{presets, KeyTemplate, Value, VerifyOptions};

let voucher = KeyTemplate::new(presets::voucher().prefix("LC"))?; // also activation(), member()
let key = voucher.sign(
    [("campaign", Value::from(12)), ("expires", "2026-12-31".into()),
     ("amount", 50_000.into()), ("serial", 1.into())],
    b"s3cret",
)?;
// "LC-262EC-39Y2M-2EJ2F-22A2W-Q352U-DURHQ"
let values = voucher.verify(&key, b"s3cret", &VerifyOptions::default())?;
// values["amount"] == Value::Uint(50_000), values["expires"] is a Value::Date
```

Fields are `uint` (`bits`, optional `unit`), `date` (a `Date` or `"YYYY-MM-DD"`), `enum` (`values`) and `bool`. `verify` fails with `INVALID_SIGNATURE` for a forged key, `UNKNOWN_TEMPLATE` for a key of another template and `EXPIRED` after the `expires` field's date (set `VerifyOptions::today` to the local date where the key is redeemed; the default is the UTC date). `.encrypt(true)` scrambles the fields, and with `.tag_bytes(0)` gives short order numbers that do not reveal how many orders there are. `verify_key_templates` checks a key against several templates.

With the `serde` feature, `TemplateDefinition` and `Value` read and write the same JSON as the other languages:

```rust
use base32_key::template::TemplateDefinition;

let definition: TemplateDefinition = serde_json::from_str(r#"{"id": 9, "fields": [
    {"name": "order", "type": "uint", "bits": 40}], "encrypt": true, "tagBytes": 0, "prefix": "DH"}"#)?;
```

### Input fields

```rust
use base32_key::{format_input, suggest};

format_input("222et3zz", &Options::default())?;   // "222ET-3ZZ", while the user types
suggest("222TE-3ZZGN", &Options::default(), 5)?;  // ["222ET-3ZZGN"]
```

`suggest` repairs only the invalid groups, by swapping two neighbouring characters or replacing a look-alike (2/Z, 5/S, 8/B, U/V/Y, 0/O/D/Q, 1/I/L/J), and gives the same suggestions as the npm package.

### Command line

```sh
cargo install base32-key --features cli
base32-key encode c0ffee                   # 222ET-3ZZGN
base32-key decode --normalize "222et 3zzgn"
base32-key validate --groups 4 --json K7RQX-2HMTD-9WCJA-PNE4F
base32-key generate --count 5
base32-key encode --file logo.png          # one key holding the file's bytes

export BASE32_KEY_SECRET=...               # sign and verify read the secret from here
base32-key sign --preset voucher --set campaign=12 --set expires=2026-12-31 \
  --set amount=50000 --serial-from 1 --count 1000 --csv > vouchers.csv
base32-key verify --preset voucher 262EC-39Y2M-2EJ2F-22A2W-Q352U-DURHQ
```

The commands, flags, output and exit codes (1 for an invalid value, 2 for a usage error) match the npm and Python CLIs. Values are read from standard input, one per line, when none are given. The secret is never taken from the command line, so it does not end up in the shell history.

### Development

From this folder: `cargo test --all-features` runs the unit, shared-vector, CLI and property tests (`PROPTEST_CASES=20000` for a longer run), and `cargo clippy --all-features --all-targets` and `cargo fmt --check` match CI.
