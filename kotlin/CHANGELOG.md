# Changelog

## 1.0.0 (unreleased)

- First release of the Kotlin/JVM port, at feature parity with the Python and Go ports 1.3: hex and bytes encoding (`withLength`), per-group errors, `normalize`, `KeyCase.AUTO`, `groups`, prefixes, `formatInput`, `suggest`, `generateKey`, `signKey`/`verifyKey`, and key templates (`KeyTemplate`, `Presets.voucher/activation/member`, encryption, `verifyAny`).
- Tested against the shared `test-vectors.json`, so keys are the same as in the npm package and the other ports.
- Java 8 bytecode with `@JvmStatic`/`@JvmOverloads`, usable from Java and Android (key templates need `java.time`: Android API 26, or core library desugaring).
