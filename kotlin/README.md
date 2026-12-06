# base32-key for Kotlin and Java

[![Maven Central](https://img.shields.io/maven-central/v/io.github.ducminhquan/base32-key.svg)](https://central.sonatype.com/artifact/io.github.ducminhquan/base32-key)

A Kotlin/JVM port of [base32-key](https://github.com/ducminhquan/base32-key): the same alphabets, the same check digit per group and the same keys, tested against the shared [test-vectors.json](https://github.com/ducminhquan/base32-key/blob/master/test-vectors.json). It has no dependencies besides the Kotlin standard library, runs on Java 8 or later, and works from Java and Android.

```kotlin
// build.gradle.kts
dependencies {
    implementation("io.github.ducminhquan:base32-key:3.3.0")
}
```

```xml
<!-- Maven -->
<dependency>
  <groupId>io.github.ducminhquan</groupId>
  <artifactId>base32-key</artifactId>
  <version>3.3.0</version>
</dependency>
```

## Encode and decode

```kotlin
import io.github.ducminhquan.base32key.*

Base32Key.fromHex("c0ffee")                      // "222ET-3ZZGN"
Base32Key.toHex("222ET-3ZZGN")                   // "c0ffee"

try {
    Base32Key.toHex("222ET-3ZZGX")
} catch (e: Base32KeyException) {
    println("${e.code} ${e.invalidGroups}")      // CHECKSUM_MISMATCH [1]
}

Base32Key.validate("222ET-3ZZGX")                // ValidationResult(valid=false, invalidGroups=[1], code=CHECKSUM_MISMATCH)
```

Options are a `KeyOptions` value: `grouped`, `checked`, `case` (`UPPER`, `LOWER`, or `AUTO` when decoding), `prefix`, `normalize` and `groups` (the exact group count a key must have).

```kotlin
val options = KeyOptions(prefix = "LC", normalize = true, case = KeyCase.AUTO, groups = 2)
Base32Key.toHex("lc 222et 3zzgn", options)       // "c0ffee"
```

Bytes, with an optional length group so leading zero bytes survive and cut keys are detected:

```kotlin
val key = Base32Key.fromBytes(byteArrayOf(0, 0xff.toByte()), withLength = true) // "2224C-229ZN"
Base32Key.toBytes(key, withLength = true)        // [0, -1]
```

## Input fields

```kotlin
Base32Key.formatInput("222et3zz")                // "222ET-3ZZ", as the user types
Base32Key.suggest("222TE-3ZZGN")                 // ["222ET-3ZZGN"], for a "Did you mean" hint
```

## Random and signed keys

```kotlin
Base32Key.generateKey()                          // e.g. "K7RQX-2HMTD-9WCJA-PNE4F" (80 random bits)
Base32Key.generateKey(groups = 5, filter = { it !in usedKeys })

val secret = "s3cret".toByteArray()
val signed = Base32Key.signKey(byteArrayOf(0, 0, 1, 42), secret)
// "222BA-22222-22BCC-8255N-DK73S", the same key signKey makes in Node.js
Base32Key.verifyKey(signed, secret)              // [0, 0, 1, 42]; a wrong secret throws INVALID_SIGNATURE
```

Keep the secret out of source code: read it from the environment or a secret store.

## Key templates

A template turns typed fields into a signed (and optionally encrypted) key. The definition is the same JSON as in the npm package and the other ports (see [SPEC.md](https://github.com/ducminhquan/base32-key/blob/master/SPEC.md#key-templates)), so they all make the same keys.

```kotlin
val voucher = KeyTemplate.define(Presets.voucher().withPrefix("LC"))
val key = voucher.sign(
    mapOf("campaign" to 12, "expires" to LocalDate.of(2026, 12, 31), "amount" to 50_000, "serial" to 1),
    secret,
)                                                // "LC-262EC-39Y2M-2EJ2F-22A2W-Q352U-DURHQ"

voucher.verify(key, secret)
// {campaign=12, expires=2026-12-31, amount=50000, serial=1}
// UNKNOWN_TEMPLATE, INVALID_SIGNATURE or EXPIRED when it does not fit

val orders = KeyTemplate.define(Presets.member().withEncrypt(true).withTagBytes(0)) // short, not guessable ids
val custom = KeyTemplate.parse(File("voucher.json").readText())
KeyTemplate.verifyAny(listOf(voucher, custom), key, secret) // which template fits, and the values
```

Values are a `Long` for `uint`, a `LocalDate` for `date` (a `"YYYY-MM-DD"` string is accepted when signing), a `String` for `enum` and a `Boolean` for `bool`. `verify` checks the expiry against the current UTC date; pass `today` to use the local date where the key is redeemed.

## From Java

Every function is a static method, and options have `with` methods:

```java
import io.github.ducminhquan.base32key.*;

String key = Base32Key.fromHex("c0ffee");
String hex = Base32Key.toHex("lc 222et 3zzgn", KeyOptions.DEFAULT.withPrefix("LC").withNormalize(true));
try {
    Base32Key.toHex("222ET-3ZZGX");
} catch (Base32KeyException e) {
    System.out.println(e.getCode() + " " + e.getInvalidGroups());
}
KeyTemplate voucher = KeyTemplate.define(Presets.voucher().withPrefix("LC"));
Map<String, Object> values = voucher.verify(voucherKey, secret, LocalDate.now());
```

## Android

The library targets Java 8 bytecode and uses only `javax.crypto` and `java.security`. Key templates use `java.time.LocalDate`, which needs Android API 26, or [core library desugaring](https://developer.android.com/studio/write/java8-support#library-desugaring) on older versions.

## Versioning

This port has its own version, separate from the npm package. Releases are tagged `kotlin/vX.Y.Z`. See [CHANGELOG.md](CHANGELOG.md).
