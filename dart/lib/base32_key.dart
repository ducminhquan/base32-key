/// Human-friendly Base32 keys with a check digit per group.
///
/// A Dart port of the base32-key npm package: hex and bytes encoding,
/// decoding with per-group errors, input normalization, prefixes, input
/// formatting, typo suggestions, random and HMAC-signed keys, and key
/// templates, checked against the same test vectors. Pure Dart, so it runs
/// in Flutter on every platform, including the web.
///
/// ```dart
/// import 'package:base32_key/base32_key.dart';
///
/// fromHex('c0ffee'); // '222ET-3ZZGN'
/// toHex('222ET-3ZZGN'); // 'c0ffee'
/// validate('222ET-3ZZGX').invalidGroups; // [1]
/// ```
library;

export 'src/core.dart'
    hide checkPrefix, paddedHex, secretBytes, hmacSha256, constantTimeEquals;
export 'src/template.dart';
export 'src/version.dart';
