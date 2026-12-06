# base32_key for Dart and Flutter

[![pub package](https://img.shields.io/pub/v/base32_key.svg)](https://pub.dev/packages/base32_key)
[![CI](https://github.com/ducminhquan/base32-key/actions/workflows/ci.yml/badge.svg)](https://github.com/ducminhquan/base32-key/actions/workflows/ci.yml)

A Dart port of [base32-key](https://github.com/ducminhquan/base32-key): human-friendly keys such as `222ET-3ZZGN` for product keys, vouchers and codes people read and type. The same alphabets, the same check digit per group and the same keys as the npm package and the Python and Go ports, tested against the shared [test-vectors.json](https://github.com/ducminhquan/base32-key/blob/master/test-vectors.json).

Pure Dart with no native code, so it works in Flutter on Android, iOS, macOS, Windows, Linux and the web (JavaScript and WebAssembly). Dart 3.0 or later.

```sh
dart pub add base32_key     # or: flutter pub add base32_key
```

```dart
import 'package:base32_key/base32_key.dart';

fromHex('c0ffee'); // '222ET-3ZZGN'
toHex('222ET-3ZZGN'); // 'c0ffee'

try {
  toHex('222ET-3ZZGX');
} on Base32KeyException catch (e) {
  print(e.code); // CHECKSUM_MISMATCH
  print(e.invalidGroups); // [1]
}
```

## Checking what people type

```dart
validate('222TE-3ZZGN'); // valid: false, invalidGroups: [0], code: CHECKSUM_MISMATCH
suggest('222TE-3ZZGN'); // ['222ET-3ZZGN'], for a "Did you mean" hint
formatInput('222et3zz'); // '222ET-3ZZ', while the user types
toHex('lc 222et 3zzgn', normalize: true, prefix: 'LC'); // 'c0ffee'
toHex('aaan3-b99qw', letterCase: LetterCase.auto); // 'c0ffee'
validate('222ET', groups: 2).invalidGroups; // [1]: a group is missing
```

In a Flutter form, call `formatInput` in the field's `onChanged` (or a `TextInputFormatter`) and `validate` in its `validator`; `invalidGroups` says which group to highlight.

## Random and signed keys

```dart
generateKey(); // e.g. 'K7RQX-2HMTD-9WCJA-PNE4F' (80 random bits from Random.secure())
generateKey(groups: 5, prefix: 'LC', filter: (key) => !used.contains(key));

final key = signKey([0, 0, 1, 42], 's3cret'); // '222BA-22222-22BCC-8255N-DK73S'
verifyKey(key, 's3cret'); // [0, 0, 1, 42]; a wrong secret throws INVALID_SIGNATURE
```

`tagBytes` (4 to 32, default 5) sets the length of the HMAC-SHA256 tag. The secret is a `String` or a `List<int>`. Do not ship the signing secret in an app: verify signed keys on a server, or only check their format in the app.

## Key templates: vouchers, activation codes, order numbers

A key template packs typed fields into a signed key, so a voucher carries its campaign, expiry date and amount. The definition is the same JSON as `base32-key/template` in the npm package (see [SPEC.md](https://github.com/ducminhquan/base32-key/blob/master/SPEC.md#key-templates)), so a key signed in Node.js, Python or Go verifies in Dart and the other way round.

```dart
final voucher = KeyTemplate(KeyTemplatePresets.voucher({'prefix': 'LC'}));
final key = voucher.sign(
  {'campaign': 12, 'expires': '2026-12-31', 'amount': 50000, 'serial': 1},
  's3cret',
); // 'LC-262EC-39Y2M-2EJ2F-22A2W-Q352U-DURHQ'

final values = voucher.verify(key, 's3cret');
// {campaign: 12, expires: 2026-12-31 00:00:00.000Z, amount: 50000, serial: 1}
```

- Fields: `uint` (`bits` 1 to 48, optional `unit`), `date` (a `DateTime` or `'YYYY-MM-DD'`, returned as a UTC `DateTime`), `enum` (`values`) and `bool`.
- `verify` throws `Base32KeyException` with `INVALID_SIGNATURE` for a forged key, `UNKNOWN_TEMPLATE` for a key of another template and `EXPIRED` after the `expires` date. Pass `today:` with the local date where the key is redeemed; it defaults to the current UTC date.
- `'encrypt': true` scrambles the fields. With `'tagBytes': 0` it gives short order numbers that do not reveal how many orders there are.
- `verifyKeyTemplates(templates, key, secret)` checks a key against several templates and returns the one that fits.
- Presets: `KeyTemplatePresets.voucher`, `activation` and `member`, each with overrides.

## Options

All functions take named options with the same defaults as the npm package:

- `grouped` (default `true`), `checked` (default `true`), `letterCase` (`LetterCase.upper`, `lower`, or `auto` when decoding).
- `prefix`: letters and digits put in front, e.g. `LC-222ET-3ZZGN`. Decoding requires it and throws `INVALID_PREFIX` otherwise.
- `normalize` (decoding): ignore spaces and hyphens and fold the case.
- `groups` (decoding): the key must have exactly that many groups.
- `withLength` (`fromBytes`/`toBytes`): store the byte count in the first group, so leading zero bytes survive and cut keys are detected.

Error codes (`Base32KeyException.code.code`) are the same strings as in the other implementations: `INVALID_HEX`, `INVALID_CHARACTER`, `INVALID_LENGTH`, `CHECKSUM_MISMATCH`, `INVALID_PREFIX`, `INVALID_SIGNATURE`, `GENERATION_FAILED`, `UNKNOWN_TEMPLATE` and `EXPIRED`. Invalid arguments throw `ArgumentError`.

## License

MIT. The format is described in [SPEC.md](https://github.com/ducminhquan/base32-key/blob/master/SPEC.md).
