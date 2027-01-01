# Changelog

## 3.3.1 (2027-01-01)

- Released together with the npm package and the other ports, which all share this version. See the [release notes](https://github.com/ducminhquan/base32-key/releases/tag/v3.3.1).

## 3.3.0 (2026-12-06)

- First release of the Kotlin/JVM port, at version 3.3.0 like the npm package and every other port (they all share one version number from now on). Same features as the other ports: hex and bytes encoding (`withLength`), per-group errors, `normalize`, `KeyCase.AUTO`, `groups`, prefixes, `formatInput`, `suggest`, `generateKey`, `signKey`/`verifyKey`, and key templates (`KeyTemplate`, `Presets.voucher/activation/member`, encryption, `verifyAny`).
- Tested against the shared `test-vectors.json`, so keys are the same as in the npm package and the other ports.
- Java 8 bytecode with `@JvmStatic`/`@JvmOverloads`, usable from Java and Android (key templates need `java.time`: Android API 26, or core library desugaring).
