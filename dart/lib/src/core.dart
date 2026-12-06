import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';

/// The uppercase alphabet (preferred).
const String upperAlphabet = '23456789ABCDEFGHJKLMNPQRSTUVWXYZ';

/// The lowercase alphabet (alternative).
const String lowerAlphabet = 'abcdefghijkmnpqrstuvwxyz23456789';

/// Largest byte length a `withLength` key can store (20 bits).
const int maxLengthPrefixedBytes = 0xFFFFF;

const List<int> _crc5Table = [
  0, 5, 10, 15, 20, 17, 30, 27, 13, 8, 7, 2, 25, 28, 19, 22, //
  26, 31, 16, 21, 14, 11, 4, 1, 23, 18, 29, 24, 3, 6, 9, 12,
];

/// Which alphabet a key uses.
enum LetterCase {
  /// `23456789ABCDEFGHJKLMNPQRSTUVWXYZ`, the default.
  upper,

  /// `abcdefghijkmnpqrstuvwxyz23456789`.
  lower,

  /// Decoding only: try both alphabets and keep the one whose check digits
  /// match.
  auto,
}

/// Why a key was rejected. [code] is the same string as the error codes of
/// the npm package and the other ports.
enum Base32KeyErrorCode {
  /// The hex string to encode is not valid hex.
  invalidHex('INVALID_HEX'),

  /// A group contains a character outside the alphabet.
  invalidCharacter('INVALID_CHARACTER'),

  /// A group, or the whole key, has the wrong length.
  invalidLength('INVALID_LENGTH'),

  /// A check digit does not match its group.
  checksumMismatch('CHECKSUM_MISMATCH'),

  /// The key does not start with the expected prefix.
  invalidPrefix('INVALID_PREFIX'),

  /// The key was not signed with this secret.
  invalidSignature('INVALID_SIGNATURE'),

  /// `generateKey`'s filter rejected every candidate.
  generationFailed('GENERATION_FAILED'),

  /// The key was not made with this key template.
  unknownTemplate('UNKNOWN_TEMPLATE'),

  /// The key template's expiry date has passed.
  expired('EXPIRED');

  const Base32KeyErrorCode(this.code);

  /// The error code, e.g. `CHECKSUM_MISMATCH`.
  final String code;

  @override
  String toString() => code;
}

/// An invalid key or hex string.
class Base32KeyException implements Exception {
  /// Creates an exception with an error [code], a [message] and the
  /// 0-based indexes of the groups that failed.
  Base32KeyException(this.code, this.message, [List<int>? invalidGroups])
      : invalidGroups = List.unmodifiable(invalidGroups ?? const <int>[]);

  /// Why the key was rejected.
  final Base32KeyErrorCode code;

  /// A message in English, e.g. `Invalid key: group 2 has a check digit that
  /// does not match`.
  final String message;

  /// The 0-based indexes of the groups that failed, so a form can point at
  /// the exact group.
  final List<int> invalidGroups;

  @override
  String toString() => 'Base32KeyException(${code.code}): $message';
}

/// The result of [validate].
class ValidationResult {
  /// Creates a result.
  const ValidationResult(this.valid, this.invalidGroups, this.code);

  /// Whether the key is valid.
  final bool valid;

  /// The 0-based indexes of the groups that failed.
  final List<int> invalidGroups;

  /// The first error, or null for a valid key.
  final Base32KeyErrorCode? code;

  @override
  String toString() =>
      'ValidationResult(valid: $valid, invalidGroups: $invalidGroups, '
      'code: ${code?.code})';
}

int _crc5(List<int> digits) {
  var crc = 0;
  for (final d in digits) {
    crc = _crc5Table[d ^ crc];
  }
  return crc;
}

String _alphabet(LetterCase letterCase) {
  switch (letterCase) {
    case LetterCase.upper:
      return upperAlphabet;
    case LetterCase.lower:
      return lowerAlphabet;
    case LetterCase.auto:
      throw ArgumentError.value(
          letterCase, 'letterCase', 'auto is only allowed when decoding');
  }
}

int? _checkGroups(int? groups, bool grouped) {
  if (groups == null) return null;
  if (groups < 1) {
    throw ArgumentError.value(groups, 'groups', 'must be a positive integer');
  }
  if (!grouped) {
    throw ArgumentError('The groups option requires grouped keys');
  }
  return groups;
}

final RegExp _prefixPattern = RegExp(r'^[A-Za-z0-9]+$');
final RegExp _separators = RegExp(r'[\s-]+');
final RegExp _leadingSeparators = RegExp(r'^[\s-]+');

/// Checks a prefix and returns it, or null for no prefix.
String? checkPrefix(String? prefix) {
  if (prefix == null || prefix.isEmpty) return null;
  if (!_prefixPattern.hasMatch(prefix)) {
    throw ArgumentError.value(
        prefix, 'prefix', 'must contain only letters and digits');
  }
  return prefix;
}

String _addPrefix(String key, String? prefix) =>
    prefix != null ? '$prefix-$key' : key;

String? _stripPrefix(String key, String? prefix, bool normalize) {
  if (prefix == null) return key;
  if (!normalize) {
    return key.startsWith('$prefix-') ? key.substring(prefix.length + 1) : null;
  }
  final cleaned = key.replaceFirst(_leadingSeparators, '');
  final head = cleaned.length < prefix.length
      ? cleaned
      : cleaned.substring(0, prefix.length);
  if (head.toUpperCase() == prefix.toUpperCase()) {
    return cleaned.substring(head.length);
  }
  return null;
}

String _encodeDigits(
  List<int> digits,
  String alphabet,
  bool grouped,
  bool checked, {
  bool keepLeadingZeros = false,
}) {
  if (grouped) {
    final groups = <String>[];
    for (var i = 0; i < digits.length; i += 4) {
      final group = digits.sublist(i, min(i + 4, digits.length));
      if (checked) group.add(_crc5(group));
      groups.add(group.map((d) => alphabet[d]).join());
    }
    return groups.join('-');
  }
  final all = [...digits, if (checked) _crc5(digits)];
  var i = 0;
  while (!keepLeadingZeros && i + 1 < all.length && all[i] == 0) {
    i++;
  }
  return all.skip(i).map((d) => alphabet[d]).join();
}

final RegExp _hexPattern = RegExp(r'^[0-9a-f]+$');

String _zfill(String s, int width) => s.padLeft(width, '0');

int _ceilDiv(int a, int b) => (a + b - 1) ~/ b;

/// Encodes a hex string (an optional `0x` prefix is allowed) as a key.
///
/// [prefix] (letters and digits) is put in front, e.g. `LC-222ET-3ZZGN`.
///
/// ```dart
/// fromHex('c0ffee'); // '222ET-3ZZGN'
/// ```
String fromHex(
  String hex, {
  bool grouped = true,
  bool checked = true,
  LetterCase letterCase = LetterCase.upper,
  String? prefix,
}) {
  final checkedPrefix = checkPrefix(prefix);
  final alphabet = _alphabet(letterCase);
  var h = hex.length >= 2 && hex.substring(0, 2).toLowerCase() == '0x'
      ? hex.substring(2)
      : hex;
  h = h.toLowerCase();
  if (h.isEmpty || !_hexPattern.hasMatch(h)) {
    throw Base32KeyException(
        Base32KeyErrorCode.invalidHex, 'Invalid hex string: "$hex"');
  }
  h = _zfill(h, _ceilDiv(h.length, 5) * 5);
  final digits = <int>[];
  for (var i = 0; i < h.length; i += 5) {
    final word = int.parse(h.substring(i, i + 5), radix: 16);
    digits
      ..add((word >> 15) & 31)
      ..add((word >> 10) & 31)
      ..add((word >> 5) & 31)
      ..add(word & 31);
  }
  return _addPrefix(
      _encodeDigits(digits, alphabet, grouped, checked), checkedPrefix);
}

class _Group {
  _Group(this.hex, this.error);
  final String? hex;
  final Base32KeyErrorCode? error;
}

_Group _decodeGroup(String group, String alphabet, bool grouped, bool checked) {
  final digits = <int>[];
  for (final rune in group.runes) {
    final d = alphabet.indexOf(String.fromCharCode(rune));
    if (d < 0) return _Group(null, Base32KeyErrorCode.invalidCharacter);
    digits.add(d);
  }
  if (digits.isEmpty || (grouped && digits.length != (checked ? 5 : 4))) {
    return _Group(null, Base32KeyErrorCode.invalidLength);
  }
  if (checked) {
    final check = digits.removeLast();
    if (_crc5(digits) != check) {
      return _Group(null, Base32KeyErrorCode.checksumMismatch);
    }
  }
  while (digits.length % 4 != 0) {
    digits.insert(0, 0);
  }
  final out = StringBuffer();
  for (var i = 0; i < digits.length; i += 4) {
    final word = (digits[i] << 15) |
        (digits[i + 1] << 10) |
        (digits[i + 2] << 5) |
        digits[i + 3];
    out.write(_zfill(word.toRadixString(16), 5));
  }
  return _Group(out.toString(), null);
}

const Map<Base32KeyErrorCode, String> _messages = {
  Base32KeyErrorCode.invalidCharacter: 'a character outside the alphabet',
  Base32KeyErrorCode.invalidLength: 'the wrong length',
  Base32KeyErrorCode.checksumMismatch: 'a check digit that does not match',
};

String _fold(String s, LetterCase letterCase) =>
    letterCase == LetterCase.upper ? s.toUpperCase() : s.toLowerCase();

List<String> _split(String key, bool grouped, bool checked,
    LetterCase letterCase, bool normalize) {
  if (!normalize) return key.split('-');
  final folded = _fold(key.replaceAll(_separators, ''), letterCase);
  if (!grouped) return [folded];
  final size = checked ? 5 : 4;
  final runes = folded.runes.toList();
  final parts = <String>[
    for (var i = 0; i < runes.length; i += size)
      String.fromCharCodes(runes.sublist(i, min(i + size, runes.length))),
  ];
  return parts.isEmpty ? [''] : parts;
}

class _Analysis {
  _Analysis(this.hex, this.invalid, this.code, [this.expected, this.actual]);
  final String hex;
  final List<int> invalid;
  final Base32KeyErrorCode? code;
  // Set when `groups` is given and the key has another number of groups.
  final int? expected;
  final int? actual;
}

_Analysis _analyzeWith(String key, bool grouped, bool checked,
    LetterCase letterCase, bool normalize, String? prefix, int? groups) {
  final alphabet = _alphabet(letterCase);
  final body = _stripPrefix(key, prefix, normalize);
  if (body == null) {
    return _Analysis('', [], Base32KeyErrorCode.invalidPrefix);
  }
  final parts = _split(body, grouped, checked, letterCase, normalize);
  final hex = StringBuffer();
  final invalid = <int>[];
  Base32KeyErrorCode? code;
  for (var index = 0; index < parts.length; index++) {
    final g = _decodeGroup(parts[index], alphabet, grouped, checked);
    if (g.error != null) {
      invalid.add(index);
      code ??= g.error;
    } else {
      hex.write(g.hex);
    }
  }
  if (groups == null || parts.length == groups) {
    return _Analysis(hex.toString(), invalid, code);
  }
  // Flag the missing groups, or the extra ones.
  final lo = min(parts.length, groups);
  final hi = max(parts.length, groups);
  final flagged = {...invalid, for (var i = lo; i < hi; i++) i}.toList()
    ..sort();
  return _Analysis(hex.toString(), flagged,
      code ?? Base32KeyErrorCode.invalidLength, groups, parts.length);
}

_Analysis _analyze(String key, bool grouped, bool checked,
    LetterCase letterCase, bool normalize, String? prefix, int? groups) {
  final p = checkPrefix(prefix);
  final g = _checkGroups(groups, grouped);
  final first = _analyzeWith(
      key,
      grouped,
      checked,
      letterCase == LetterCase.auto ? LetterCase.upper : letterCase,
      normalize,
      p,
      g);
  if (letterCase != LetterCase.auto || first.code == null) return first;
  final other =
      _analyzeWith(key, grouped, checked, LetterCase.lower, normalize, p, g);
  if (other.code == null || other.invalid.length < first.invalid.length) {
    return other;
  }
  return first;
}

/// Checks a key without throwing.
///
/// With [normalize] spaces and hyphens are ignored and letters are folded,
/// so `'222et 3zzgn'` reads as `'222ET-3ZZGN'`. `LetterCase.auto` tries
/// both alphabets and keeps the one whose check digits match. [groups]
/// requires exactly that many groups; missing or extra ones are listed in
/// [ValidationResult.invalidGroups] with `INVALID_LENGTH`.
ValidationResult validate(
  String key, {
  bool grouped = true,
  bool checked = true,
  LetterCase letterCase = LetterCase.upper,
  bool normalize = false,
  String? prefix,
  int? groups,
}) {
  final a =
      _analyze(key, grouped, checked, letterCase, normalize, prefix, groups);
  return ValidationResult(a.code == null, List.unmodifiable(a.invalid), a.code);
}

/// Decodes a key to hex with the leading zero groups kept. Used by key
/// templates.
String paddedHex(String key,
    {bool grouped = true,
    bool checked = true,
    LetterCase letterCase = LetterCase.upper,
    bool normalize = false,
    String? prefix,
    int? groups}) {
  final a =
      _analyze(key, grouped, checked, letterCase, normalize, prefix, groups);
  if (a.code == Base32KeyErrorCode.invalidPrefix) {
    throw Base32KeyException(
        a.code!, 'Invalid key: expected the prefix "${checkPrefix(prefix)}"');
  }
  if (a.expected != null) {
    throw Base32KeyException(
        Base32KeyErrorCode.invalidLength,
        'Invalid key: expected ${a.expected} groups, got ${a.actual}',
        a.invalid);
  }
  final code = a.code;
  if (code != null) {
    final inv = a.invalid;
    final where = inv.length == 1
        ? 'group ${inv[0] + 1}'
        : 'groups ${inv.map((i) => '${i + 1}').join(', ')}';
    final verb = inv.length == 1 ? 'has' : 'have';
    throw Base32KeyException(
        code, 'Invalid key: $where $verb ${_messages[code]}', inv);
  }
  return a.hex;
}

/// Decodes a key to a hex string without leading zeros.
///
/// Throws [Base32KeyException] naming every group that failed. The options
/// work as in [validate]. With [prefix] the key must start with it
/// (case-insensitive when normalizing).
String toHex(
  String key, {
  bool grouped = true,
  bool checked = true,
  LetterCase letterCase = LetterCase.upper,
  bool normalize = false,
  String? prefix,
  int? groups,
}) {
  final h = paddedHex(key,
      grouped: grouped,
      checked: checked,
      letterCase: letterCase,
      normalize: normalize,
      prefix: prefix,
      groups: groups);
  final stripped = h.replaceFirst(RegExp('^0+'), '');
  return stripped.isEmpty ? '0' : stripped;
}

String _bytesToHex(List<int> bytes) =>
    bytes.map((b) => _zfill((b & 0xff).toRadixString(16), 2)).join();

Uint8List _hexToBytes(String hex) {
  final out = Uint8List(hex.length ~/ 2);
  for (var i = 0; i < out.length; i++) {
    out[i] = int.parse(hex.substring(i * 2, i * 2 + 2), radix: 16);
  }
  return out;
}

/// Encodes bytes. With [withLength] the first group stores the byte count,
/// so leading zero bytes survive and cut keys are detected.
String fromBytes(
  List<int> data, {
  bool withLength = false,
  bool grouped = true,
  bool checked = true,
  LetterCase letterCase = LetterCase.upper,
  String? prefix,
}) {
  if (!withLength) {
    if (data.isEmpty) {
      throw ArgumentError('Cannot encode empty bytes without withLength');
    }
    return fromHex(_bytesToHex(data),
        grouped: grouped,
        checked: checked,
        letterCase: letterCase,
        prefix: prefix);
  }
  if (!grouped) throw ArgumentError('withLength requires grouped keys');
  if (data.length > maxLengthPrefixedBytes) {
    throw ArgumentError(
        'withLength supports at most $maxLengthPrefixedBytes bytes');
  }
  final h = _bytesToHex(data);
  return fromHex(
      _zfill(data.length.toRadixString(16), 5) +
          _zfill(h, _ceilDiv(h.length, 5) * 5),
      checked: checked,
      letterCase: letterCase,
      prefix: prefix);
}

/// Decodes a key to bytes. See [fromBytes].
///
/// [length] left-pads the result with zero bytes to that size.
Uint8List toBytes(
  String key, {
  bool withLength = false,
  int? length,
  bool grouped = true,
  bool checked = true,
  LetterCase letterCase = LetterCase.upper,
  bool normalize = false,
  String? prefix,
  int? groups,
}) {
  if (withLength) {
    if (!grouped) throw ArgumentError('withLength requires grouped keys');
    final h = paddedHex(key,
        checked: checked,
        letterCase: letterCase,
        normalize: normalize,
        prefix: prefix,
        groups: groups);
    final n = int.parse(h.substring(0, 5), radix: 16);
    final data = h.substring(5);
    final expected = _ceilDiv(n * 2, 5) * 5;
    final padLength = max(0, min(data.length, expected - n * 2));
    final padding = data.substring(0, padLength);
    if (data.length != expected || padding.replaceAll('0', '').isNotEmpty) {
      throw Base32KeyException(
          Base32KeyErrorCode.invalidLength,
          'Invalid key: a $n-byte value needs ${expected ~/ 5 + 1} groups, '
          'got ${h.length ~/ 5}');
    }
    return _hexToBytes(data.substring(padLength));
  }
  final h = toHex(key,
      grouped: grouped,
      checked: checked,
      letterCase: letterCase,
      normalize: normalize,
      prefix: prefix,
      groups: groups);
  var out = _hexToBytes(_zfill(h, h.length + h.length % 2));
  if (length == null) return out;
  if (length < 0) {
    throw ArgumentError.value(length, 'length', 'must not be negative');
  }
  if (out.length == 1 && out[0] == 0) out = Uint8List(0);
  if (out.length > length) {
    throw Base32KeyException(Base32KeyErrorCode.invalidLength,
        'Invalid key: the value needs ${out.length} bytes, more than $length');
  }
  return Uint8List(length)..setRange(length - out.length, length, out);
}

final Random _secureRandom = Random.secure();

List<int> _randomBytes(int n) =>
    List<int>.generate(n, (_) => _secureRandom.nextInt(256));

/// Generates a random key: [groups] groups of 20 random bits each.
///
/// [filter] can reject candidates (a blocklist, keys already in use).
/// Throws [Base32KeyException] `GENERATION_FAILED` when it rejects
/// [maxAttempts] candidates in a row. [random] returns `n` random bytes and
/// defaults to `Random.secure()`.
String generateKey({
  int groups = 4,
  bool grouped = true,
  bool checked = true,
  LetterCase letterCase = LetterCase.upper,
  String? prefix,
  bool Function(String key)? filter,
  int maxAttempts = 100,
  List<int> Function(int n)? random,
}) {
  if (groups < 1) {
    throw ArgumentError.value(groups, 'groups', 'must be a positive integer');
  }
  if (maxAttempts < 1) {
    throw ArgumentError.value(
        maxAttempts, 'maxAttempts', 'must be a positive integer');
  }
  final alphabet = _alphabet(letterCase);
  final p = checkPrefix(prefix);
  final count = groups * 4;
  final source = random ?? _randomBytes;
  for (var attempt = 0; attempt < maxAttempts; attempt++) {
    final data = source(count);
    if (data.length < count) {
      throw ArgumentError('random must return $count bytes');
    }
    // 256 is a multiple of 32, so masking keeps the digits uniform.
    final digits = [for (var i = 0; i < count; i++) data[i] & 31];
    final key = _addPrefix(
        _encodeDigits(digits, alphabet, grouped, checked,
            keepLeadingZeros: true),
        p);
    if (filter == null || filter(key)) return key;
  }
  throw Base32KeyException(Base32KeyErrorCode.generationFailed,
      'No key accepted by filter after $maxAttempts attempts');
}

int _checkTagBytes(int tagBytes) {
  if (tagBytes < 4 || tagBytes > 32) {
    throw ArgumentError.value(
        tagBytes, 'tagBytes', 'must be an integer from 4 to 32');
  }
  return tagBytes;
}

/// The secret as bytes: a [String] (UTF-8) or a `List<int>`.
List<int> secretBytes(Object secret) {
  final List<int> raw;
  if (secret is String) {
    raw = utf8.encode(secret);
  } else if (secret is List<int>) {
    raw = secret;
  } else {
    throw ArgumentError.value(
        secret, 'secret', 'must be a String or a List<int>');
  }
  if (raw.isEmpty) throw ArgumentError('The signing secret must not be empty');
  return raw;
}

/// HMAC-SHA256 of [data] with [key].
List<int> hmacSha256(List<int> key, List<int> data) =>
    Hmac(sha256, key).convert(data).bytes;

/// Compares two byte lists in constant time.
bool constantTimeEquals(List<int> a, List<int> b) {
  if (a.length != b.length) return false;
  var diff = 0;
  for (var i = 0; i < a.length; i++) {
    diff |= a[i] ^ b[i];
  }
  return diff == 0;
}

/// Makes a key that carries [payload] and an HMAC-SHA256 tag, so only
/// someone with [secret] (a `String` or `List<int>`) can create valid keys.
/// The same keys as `signKey` in the npm package.
String signKey(
  List<int> payload,
  Object secret, {
  int tagBytes = 5,
  bool checked = true,
  LetterCase letterCase = LetterCase.upper,
  String? prefix,
}) {
  _checkTagBytes(tagBytes);
  final tag = hmacSha256(secretBytes(secret), payload).sublist(0, tagBytes);
  return fromBytes([...payload, ...tag],
      withLength: true,
      checked: checked,
      letterCase: letterCase,
      prefix: prefix);
}

/// Checks a key made by [signKey] and returns its payload.
///
/// Throws [Base32KeyException] like [toBytes] for a mistyped key, or
/// `INVALID_SIGNATURE` when the key was not signed with [secret].
Uint8List verifyKey(
  String key,
  Object secret, {
  int tagBytes = 5,
  bool checked = true,
  LetterCase letterCase = LetterCase.upper,
  bool normalize = false,
  String? prefix,
}) {
  _checkTagBytes(tagBytes);
  final signed = toBytes(key,
      withLength: true,
      checked: checked,
      letterCase: letterCase,
      normalize: normalize,
      prefix: prefix);
  if (signed.length < tagBytes) {
    throw Base32KeyException(Base32KeyErrorCode.invalidSignature,
        'Invalid key: too short to carry a signature');
  }
  final split = signed.length - tagBytes;
  final payload = Uint8List.sublistView(signed, 0, split);
  final expected =
      hmacSha256(secretBytes(secret), payload).sublist(0, tagBytes);
  if (!constantTimeEquals(Uint8List.sublistView(signed, split), expected)) {
    throw Base32KeyException(Base32KeyErrorCode.invalidSignature,
        'Invalid key: the signature does not match');
  }
  return Uint8List.fromList(payload);
}

/// Formats raw user input as a key: drops whitespace, applies the letter
/// case and puts hyphens between groups. Partial input is fine, and
/// characters outside the alphabet are kept so [validate] can flag them.
/// With [groups], input beyond that many groups is dropped.
///
/// ```dart
/// formatInput('222et3zz'); // '222ET-3ZZ'
/// ```
String formatInput(
  String raw, {
  bool grouped = true,
  bool checked = true,
  LetterCase letterCase = LetterCase.upper,
  String? prefix,
  int? groups,
}) {
  final fold =
      letterCase == LetterCase.lower ? LetterCase.lower : LetterCase.upper;
  final p = checkPrefix(prefix);
  final g = _checkGroups(groups, grouped);
  var rest = raw;
  if (p != null) {
    final cleaned = raw.replaceAll(_separators, '').toUpperCase();
    // Still typing the prefix.
    if (p.toUpperCase().startsWith(cleaned)) return cleaned;
    rest = _stripPrefix(raw, p, true) ?? raw;
  }
  var parts = _split(rest, grouped, checked, fold, true);
  if (g != null && parts.length > g) parts = parts.sublist(0, g);
  return _addPrefix(parts.join(grouped ? '-' : ''), p);
}

// Characters people confuse when reading or typing a key: each one maps to
// what it may have been meant as. Same table as the npm package.
const Map<String, String> _lookalikes = {
  '2': 'Zz', 'Z': '2', '5': 'Ss', 'S': '5', '8': 'B', 'B': '8', //
  '6': 'Gb', 'G': '6C', 'C': 'G', 'U': 'VY', 'V': 'UY', 'Y': 'VU',
  'M': 'N', 'N': 'M', '0': 'DQdq', 'O': 'DQ', '1': 'LJ7ij', 'I': 'LJ',
  'z': '2', 's': '5', 'b': '6', 'g': '9q', 'q': 'g9', '9': 'gq',
  'u': 'vy', 'v': 'uy', 'y': 'vu', 'm': 'n', 'n': 'm', 'o': 'dq',
  'l': 'ij7', 'i': 'j', 'j': 'i',
};

List<String> _groupCandidates(String group, String alphabet) {
  final chars = group.runes.map(String.fromCharCode).toList();
  final out = <String>[];
  void add(List<String> candidate) {
    final s = candidate.join();
    if (s != group && !out.contains(s)) out.add(s);
  }

  // Two neighbouring characters typed in the wrong order.
  for (var i = 0; i + 1 < chars.length; i++) {
    final c = [...chars];
    c[i] = chars[i + 1];
    c[i + 1] = chars[i];
    add(c);
  }
  // A character misread as a look-alike.
  for (var i = 0; i < chars.length; i++) {
    for (final r in (_lookalikes[chars[i]] ?? '').split('')) {
      if (alphabet.contains(r)) add([...chars]..[i] = r);
    }
  }
  return out;
}

/// Suggests valid keys close to a mistyped one, for a "Did you mean" hint.
///
/// Each invalid group is repaired by swapping two neighbouring characters
/// or replacing a look-alike (2/Z, 5/S, 8/B, U/V/Y, 0/O/D/Q …). Returns an
/// empty list for a valid key or when nothing close is found. Gives the same
/// suggestions as `suggest` in the npm package.
///
/// ```dart
/// suggest('222TE-3ZZGN'); // ['222ET-3ZZGN']
/// ```
List<String> suggest(
  String key, {
  bool grouped = true,
  bool checked = true,
  LetterCase letterCase = LetterCase.upper,
  bool normalize = true,
  String? prefix,
  int? groups,
  int limit = 5,
}) {
  if (limit < 1) {
    throw ArgumentError.value(limit, 'limit', 'must be a positive integer');
  }
  final p = checkPrefix(prefix);
  final g = _checkGroups(groups, grouped);
  final results = <String>[];
  final cases = letterCase == LetterCase.auto
      ? [LetterCase.upper, LetterCase.lower]
      : [letterCase];
  for (final keyCase in cases) {
    final v = validate(key,
        grouped: grouped,
        checked: checked,
        letterCase: keyCase,
        normalize: normalize,
        prefix: p,
        groups: g);
    if (v.valid) return [];
    if (v.code == Base32KeyErrorCode.invalidPrefix) continue;
    final formatted = formatInput(key,
        grouped: grouped, checked: checked, letterCase: keyCase, prefix: p);
    final head = p != null ? '$p-' : '';
    final body = formatted.substring(head.length);
    final parts = grouped ? body.split('-') : [body];
    // Changing characters cannot add or remove groups.
    if (g != null && parts.length != g) continue;
    // With normalize: false a strict check may flag groups formatting drops.
    if (v.invalidGroups.any((i) => i >= parts.length)) continue;
    final alphabet = _alphabet(keyCase);
    final choices = [
      for (final i in v.invalidGroups)
        _groupCandidates(parts[i], alphabet)
            .where((c) => validate(c,
                    grouped: grouped, checked: checked, letterCase: keyCase)
                .valid)
            .toList(),
    ];
    if (choices.any((c) => c.isEmpty)) continue;

    void combine(int depth, List<String> picked) {
      if (results.length >= limit) return;
      if (depth == choices.length) {
        final fixed = [...parts];
        for (var j = 0; j < picked.length; j++) {
          fixed[v.invalidGroups[j]] = picked[j];
        }
        results.add(head + fixed.join(grouped ? '-' : ''));
        return;
      }
      for (final candidate in choices[depth]) {
        combine(depth + 1, [...picked, candidate]);
      }
    }

    combine(0, []);
  }
  return results.length > limit ? results.sublist(0, limit) : results;
}
