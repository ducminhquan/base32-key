# Changelog

## v3.3.1 (2027-01-01)

- Update dependencies: `hmac` 0.13, `sha2` 0.11 and `getrandom` 0.4. No API change.

## v3.3.0 (2026-12-06)

- Version jumps from 1.0.0 to 3.3.0. From this version on, the npm package and every port (Python, Go, Rust, Dart, Kotlin, .NET and Swift) share one version number, so the same version means the same features and keys everywhere. No API change: update the dependency to `base32-key = "3"`.

## v1.0.0 (2026-12-06)

First release of the Rust port, with the same features as the Python and Go ports 1.3.0:

- `from_hex`, `to_hex`, `validate`, `from_bytes` / `to_bytes` (with `with_length`) and `to_bytes_length`, with per-group errors and the same error codes as the npm package.
- `Options`: `grouped`, `checked`, `case` (`Upper`, `Lower`, `Auto` when decoding), `prefix`, `normalize` and `groups`.
- `format_input` and `suggest` for input fields.
- `generate_key` with `groups`, `filter` and `max_attempts`.
- `sign_key` / `verify_key`: HMAC-SHA256 signed keys.
- Key templates (`template` module): `KeyTemplate` with `uint`, `date`, `enum` and `bool` fields, signed and optionally encrypted (Feistel), `verify_key_templates`, and the `voucher`, `activation` and `member` presets. Definitions read and write the shared JSON with the `serde` feature.
- The `base32-key` command line tool (`cli` feature): `encode`, `decode`, `validate`, `generate`, `sign` and `verify`, with the secret read from `BASE32_KEY_SECRET`.
- Tested against the shared `test-vectors.json`, with property tests (proptest).
