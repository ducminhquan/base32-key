# Changelog

## 3.3.1 (2027-01-01)

- Released together with the npm package and the other ports, which all share this version. See the [release notes](https://github.com/ducminhquan/base32-key/releases/tag/v3.3.1).

## 3.3.0 (2026-12-06)

- Version jumps from 1.0.0 to 3.3.0 (versions 1.0.1 to 3.2.0 were never published for Dart). From this version on, the npm package and every port (Python, Go, Rust, Dart, Kotlin, .NET and Swift) share one version number, so the same version means the same features and keys everywhere. No API change: update the dependency to `base32_key: ^3.3.0`.

## 1.0.0

- First release of the Dart port, with the same features and keys as the npm package 3.2, the Python port 1.3 and the Go port 1.3: hex and bytes encoding, per-group errors, `normalize`, `LetterCase.auto`, `groups`, prefixes, `formatInput`, `suggest`, `generateKey`, `signKey`/`verifyKey`, and key templates (`KeyTemplate`, `verifyKeyTemplates`, presets `voucher`, `activation` and `member`, Feistel encryption).
- Pure Dart: runs in Flutter on Android, iOS, macOS, Windows, Linux and the web (JavaScript and WebAssembly). Tested against the shared `test-vectors.json` on the Dart VM and in Chrome.
