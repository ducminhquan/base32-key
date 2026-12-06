import 'dart:convert';
import 'dart:typed_data';

import 'core.dart';

final RegExp _namePattern = RegExp(r'^[A-Za-z_][A-Za-z0-9_]*$');
final RegExp _datePattern = RegExp(r'^(\d{4})-(\d{2})-(\d{2})$');
final DateTime _epoch = DateTime.utc(2020);
const int _rounds = 10;
const List<int> _label = [0x42, 0x33, 0x32, 0x4b]; // "B32K"
const int _maxFieldBits = 256;
const int _maxSafeInteger = 9007199254740991; // 2^53 - 1, safe on the web

int _checkInt(String name, Object? value, int lo, int hi) {
  if (value is! int || value < lo || value > hi) {
    throw ArgumentError('$name must be an integer from $lo to $hi, got $value');
  }
  return value;
}

/// Days since 2020-01-01 of a [DateTime] or a `'YYYY-MM-DD'` string.
int _days(String name, Object? value) {
  DateTime? date;
  if (value is DateTime) {
    date = DateTime.utc(value.year, value.month, value.day);
  } else if (value is String) {
    final m = _datePattern.firstMatch(value);
    if (m != null) {
      final y = int.parse(m[1]!), mo = int.parse(m[2]!), d = int.parse(m[3]!);
      final parsed = DateTime.utc(y, mo, d);
      // DateTime rolls 2026-02-30 over to March; reject it instead.
      if (parsed.year == y && parsed.month == mo && parsed.day == d) {
        date = parsed;
      }
    }
  }
  if (date == null) {
    throw ArgumentError('$name must be a date "YYYY-MM-DD", got $value');
  }
  return (date.millisecondsSinceEpoch - _epoch.millisecondsSinceEpoch) ~/
      Duration.millisecondsPerDay;
}

DateTime _dateOf(int days) => _epoch.add(Duration(days: days));

String _isoDate(DateTime d) => '${d.year.toString().padLeft(4, '0')}-'
    '${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';

class _Field {
  _Field(this.name, this.bits, this.encode, this.decode);
  final String name;
  final int bits;
  final int Function(Object? value) encode;
  final Object? Function(int stored) decode;
}

_Field _field(Object? spec, int index) {
  final where = 'fields[$index]';
  if (spec is! Map) throw ArgumentError('$where must be an object');
  final name = spec['name'];
  if (name is! String || !_namePattern.hasMatch(name)) {
    throw ArgumentError('$where.name must be an identifier, got $name');
  }
  final kind = spec['type'];
  switch (kind) {
    case 'uint':
      final bits = _checkInt('$name.bits', spec['bits'], 1, 48);
      final unit =
          _checkInt('$name.unit', spec['unit'] ?? 1, 1, _maxSafeInteger);
      final big = (BigInt.one << bits) - BigInt.one;
      final limitBig = big * BigInt.from(unit);
      final limit = limitBig > BigInt.from(_maxSafeInteger)
          ? _maxSafeInteger
          : limitBig.toInt();
      return _Field(name, bits, (value) {
        final v = _checkInt(name, value, 0, limit);
        if (v % unit != 0) {
          throw ArgumentError('$name must be a multiple of $unit, got $value');
        }
        return v ~/ unit;
      }, (stored) => stored * unit);
    case 'date':
      final bits = _checkInt('$name.bits', spec['bits'] ?? 16, 8, 24);
      final count = 1 << bits;
      final last = _isoDate(_dateOf(count - 1));
      return _Field(name, bits, (value) {
        final days = _days(name, value);
        if (days < 0 || days >= count) {
          throw ArgumentError(
              '$name must be from 2020-01-01 to $last, got $value');
        }
        return days;
      }, _dateOf);
    case 'enum':
      final values = spec['values'];
      if (values is! List ||
          values.length < 2 ||
          values.length > 256 ||
          values.toSet().length != values.length ||
          values.any((v) => v is! String || v.isEmpty)) {
        throw ArgumentError(
            '$name.values must be 2 to 256 distinct non-empty strings');
      }
      final options = List<String>.from(values);
      final bits = (options.length - 1).bitLength;
      return _Field(name, bits < 1 ? 1 : bits, (value) {
        final i = value is String ? options.indexOf(value) : -1;
        if (i < 0) {
          throw ArgumentError(
              '$name must be one of ${options.join(', ')}, got $value');
        }
        return i;
      }, (stored) => stored < options.length ? options[stored] : null);
    case 'bool':
      return _Field(name, 1, (value) {
        if (value is! bool) {
          throw ArgumentError('$name must be true or false, got $value');
        }
        return value ? 1 : 0;
      }, (stored) => stored == 1);
    default:
      throw ArgumentError(
          '$where.type must be uint, date, enum or bool, got $kind');
  }
}

BigInt _mask(int bits) => (BigInt.one << bits) - BigInt.one;

Uint8List _toBytes(BigInt value, int length) {
  final out = Uint8List(length);
  var v = value;
  final byte = BigInt.from(0xff);
  for (var i = length - 1; i >= 0; i--) {
    out[i] = (v & byte).toInt();
    v = v >> 8;
  }
  return out;
}

BigInt _fromBytes(List<int> bytes) {
  var v = BigInt.zero;
  for (final b in bytes) {
    v = (v << 8) | BigInt.from(b);
  }
  return v;
}

BigInt _round(List<int> key, int r, BigInt x, int xBits, int width) {
  final data = [..._label, r, ..._toBytes(x, (xBits + 7) ~/ 8)];
  final mac = hmacSha256(key, data);
  return _fromBytes(mac.sublist(0, (width + 7) ~/ 8)) & _mask(width);
}

BigInt _feistel(List<int> key, BigInt value, int bits, bool decrypt) {
  final rightBits = bits ~/ 2;
  final leftBits = bits - rightBits;
  var left = value >> rightBits;
  var right = value & _mask(rightBits);
  for (var step = 0; step < _rounds; step++) {
    final r = decrypt ? _rounds - 1 - step : step;
    if (r.isEven) {
      left ^= _round(key, r, right, rightBits, leftBits);
    } else {
      right ^= _round(key, r, left, leftBits, rightBits);
    }
  }
  return (left << rightBits) | right;
}

Base32KeyException _unknown(String detail) => Base32KeyException(
    Base32KeyErrorCode.unknownTemplate, 'Invalid key: $detail');

/// A kind of key that carries typed fields, e.g. a voucher with its
/// campaign, expiry date and amount. Made by [KeyTemplate.new] from the same
/// JSON definition as `defineKeyTemplate` in the npm package (see SPEC.md,
/// "Key templates").
///
/// ```dart
/// final voucher = KeyTemplate(KeyTemplatePresets.voucher({'prefix': 'LC'}));
/// voucher.sign({'campaign': 12, 'expires': '2026-12-31',
///     'amount': 50000, 'serial': 1}, 's3cret');
/// // 'LC-262EC-39Y2M-2EJ2F-22A2W-Q352U-DURHQ'
/// ```
class KeyTemplate {
  /// Defines a template from a JSON-like map: `id` (0 to 255), `fields`
  /// (`uint`, `date`, `enum`, `bool`), and optionally `expires`,
  /// `tagBytes`, `encrypt`, `prefix` and `case`.
  ///
  /// Throws [ArgumentError] for an invalid definition.
  factory KeyTemplate(Map<String, Object?> definition) {
    final id = _checkInt('id', definition['id'], 0, 255);
    final encrypt = definition['encrypt'] ?? false;
    if (encrypt is! bool) throw ArgumentError('encrypt must be true or false');
    final tag = definition['tagBytes'] ?? 5;
    if (!(tag == 0 && encrypt)) {
      if (tag is! int || tag < 4 || tag > 32) {
        throw ArgumentError(
            'tagBytes must be an integer from 4 to 32, got $tag');
      }
    }
    final tagBytes = tag as int;
    final caseName = definition['case'] ?? 'upper';
    final LetterCase letterCase;
    if (caseName == 'upper') {
      letterCase = LetterCase.upper;
    } else if (caseName == 'lower') {
      letterCase = LetterCase.lower;
    } else {
      throw ArgumentError('Invalid case option: $caseName');
    }
    final rawPrefix = definition['prefix'];
    if (rawPrefix != null && rawPrefix is! String) {
      throw ArgumentError('prefix must be a string');
    }
    final prefix = checkPrefix(rawPrefix as String?);
    final specs = definition['fields'];
    if (specs is! List || specs.isEmpty) {
      throw ArgumentError('fields must be a non-empty array');
    }
    final fields = [for (var i = 0; i < specs.length; i++) _field(specs[i], i)];
    final names = fields.map((f) => f.name).toSet();
    if (names.length != fields.length) {
      throw ArgumentError('Field names must be unique');
    }
    final expires = definition['expires'];
    if (expires != null &&
        !specs.any(
            (s) => s is Map && s['name'] == expires && s['type'] == 'date')) {
      throw ArgumentError('expires must name a date field, got $expires');
    }
    final fieldBits = fields.fold<int>(0, (sum, f) => sum + f.bits);
    if (fieldBits > _maxFieldBits) {
      throw ArgumentError(
          'The fields need $fieldBits bits, more than $_maxFieldBits');
    }
    return KeyTemplate._(Map.unmodifiable(definition), id, encrypt, tagBytes,
        letterCase, prefix, fields, names, expires as String?, fieldBits);
  }

  KeyTemplate._(
      this.definition,
      this.id,
      this.encrypt,
      this.tagBytes,
      this.letterCase,
      this.prefix,
      this._fields,
      this._names,
      this.expires,
      int fieldBits)
      : groups = (8 + fieldBits + tagBytes * 8 + 19) ~/ 20 {
    _tagBits = tagBytes * 8;
    _bodyBits = groups * 20 - _tagBits;
    _padBits = _bodyBits - 8 - fieldBits;
  }

  /// The definition this template was made from.
  final Map<String, Object?> definition;

  /// The template id, 0 to 255.
  final int id;

  /// Whether the fields are encrypted.
  final bool encrypt;

  /// Length of the HMAC tag in bytes (0 only with [encrypt]).
  final int tagBytes;

  /// The alphabet of the keys.
  final LetterCase letterCase;

  /// The prefix of the keys, or null.
  final String? prefix;

  /// The name of the date field after which keys expire, or null.
  final String? expires;

  /// The number of groups in every key.
  final int groups;

  final List<_Field> _fields;
  final Set<String> _names;
  late final int _tagBits;
  late final int _bodyBits;
  late final int _padBits;

  BigInt _tag(List<int> key, BigInt body) {
    if (tagBytes == 0) return BigInt.zero;
    final data = _toBytes(body, (_bodyBits + 7) ~/ 8);
    return _fromBytes(hmacSha256(key, data).sublist(0, tagBytes));
  }

  Map<String, Object> _unpack(BigInt body) {
    if (body >> (_bodyBits - 8) != BigInt.from(id) ||
        body & _mask(_padBits) != BigInt.zero) {
      throw _unknown('it was not made with template $id');
    }
    var bits = body >> _padBits;
    final out = <String, Object>{};
    for (final field in _fields.reversed) {
      final value = field.decode((bits & _mask(field.bits)).toInt());
      if (value == null) throw _unknown('${field.name} is out of range');
      out[field.name] = value;
      bits = bits >> field.bits;
    }
    return {for (final f in _fields) f.name: out[f.name]!};
  }

  /// Makes a key that carries [values], signed with [secret] (a `String` or
  /// `List<int>`). Dates are a [DateTime] or a `'YYYY-MM-DD'` string.
  String sign(Map<String, Object?> values, Object secret) {
    for (final name in values.keys) {
      if (!_names.contains(name)) throw ArgumentError('Unknown field $name');
    }
    var body = BigInt.from(id);
    for (final field in _fields) {
      if (!values.containsKey(field.name)) {
        throw ArgumentError('Missing field ${field.name}');
      }
      body =
          (body << field.bits) | BigInt.from(field.encode(values[field.name]));
    }
    body = body << _padBits;
    final key = secretBytes(secret);
    if (encrypt) body = _feistel(key, body, _bodyBits, false);
    final value = (body << _tagBits) | _tag(key, body);
    return fromHex(value.toRadixString(16).padLeft(groups * 5, '0'),
        letterCase: letterCase, prefix: prefix);
  }

  /// Checks a key and returns its values: `int` for `uint`, a UTC
  /// [DateTime] for `date`, `String` for `enum` and `bool` for `bool`.
  ///
  /// Throws [Base32KeyException]: the usual codes for a mistyped key,
  /// `UNKNOWN_TEMPLATE` for a key of another template, `INVALID_SIGNATURE`
  /// for a key not signed with [secret] and `EXPIRED` after the [expires]
  /// date. [today] (a [DateTime] or `'YYYY-MM-DD'`) defaults to the current
  /// UTC date: pass the local date where the key is redeemed.
  Map<String, Object> verify(String key, Object secret,
      {Object? today, bool normalize = true}) {
    final value = BigInt.parse(
        paddedHex(key,
            letterCase: LetterCase.auto,
            normalize: normalize,
            prefix: prefix,
            groups: groups),
        radix: 16);
    var body = value >> _tagBits;
    if (!encrypt) _unpack(body);
    final raw = secretBytes(secret);
    if (tagBytes > 0 &&
        !constantTimeEquals(_toBytes(value & _mask(_tagBits), tagBytes),
            _toBytes(_tag(raw, body), tagBytes))) {
      throw Base32KeyException(Base32KeyErrorCode.invalidSignature,
          'Invalid key: the signature does not match');
    }
    if (encrypt) body = _feistel(raw, body, _bodyBits, true);
    final values = _unpack(body);
    final expiresField = expires;
    if (expiresField != null) {
      final now = DateTime.now().toUtc();
      final todayDays = today == null
          ? _days('today', DateTime.utc(now.year, now.month, now.day))
          : _days('today', today);
      final date = values[expiresField]! as DateTime;
      if (todayDays > _days(expiresField, date)) {
        throw Base32KeyException(Base32KeyErrorCode.expired,
            'Invalid key: it expired on ${_isoDate(date)}');
      }
    }
    return values;
  }

  @override
  String toString() => 'KeyTemplate(${jsonEncode(definition)})';
}

/// The template that fits a key, and the key's values. Returned by
/// [verifyKeyTemplates].
class TemplateMatch {
  /// Creates a match.
  const TemplateMatch(this.template, this.values);

  /// The template that the key was made with.
  final KeyTemplate template;

  /// The values the key carries.
  final Map<String, Object> values;
}

/// Verifies [key] against several templates and returns the one that fits
/// with the key's values.
TemplateMatch verifyKeyTemplates(
    Iterable<KeyTemplate> templates, String key, Object secret,
    {Object? today, bool normalize = true}) {
  Base32KeyException? signatureError;
  for (final template in templates) {
    try {
      return TemplateMatch(template,
          template.verify(key, secret, today: today, normalize: normalize));
    } on Base32KeyException catch (error) {
      if (error.code == Base32KeyErrorCode.invalidSignature) {
        signatureError = error;
      } else if (!(error.code == Base32KeyErrorCode.unknownTemplate ||
          error.code == Base32KeyErrorCode.invalidPrefix ||
          (error.code == Base32KeyErrorCode.invalidLength &&
              error.message.contains(' groups, got ')))) {
        rethrow;
      }
    }
  }
  throw signatureError ?? _unknown('it matches none of the templates');
}

/// Ready-made template definitions. Each takes overrides, e.g.
/// `KeyTemplatePresets.voucher({'prefix': 'LC', 'encrypt': true})`.
abstract final class KeyTemplatePresets {
  /// Id 1: campaign, expires, amount (multiples of 1000), serial.
  static Map<String, Object?> voucher(
          [Map<String, Object?> overrides = const {}]) =>
      {
        'id': 1,
        'fields': [
          {'name': 'campaign', 'type': 'uint', 'bits': 12},
          {'name': 'expires', 'type': 'date'},
          {'name': 'amount', 'type': 'uint', 'bits': 16, 'unit': 1000},
          {'name': 'serial', 'type': 'uint', 'bits': 20},
        ],
        'expires': 'expires',
        ...overrides,
      };

  /// Id 2: product, expires, serial.
  static Map<String, Object?> activation(
          [Map<String, Object?> overrides = const {}]) =>
      {
        'id': 2,
        'fields': [
          {'name': 'product', 'type': 'uint', 'bits': 16},
          {'name': 'expires', 'type': 'date'},
          {'name': 'serial', 'type': 'uint', 'bits': 24},
        ],
        'expires': 'expires',
        ...overrides,
      };

  /// Id 3: member (32 bits) and tier (standard, silver, gold, platinum).
  static Map<String, Object?> member(
          [Map<String, Object?> overrides = const {}]) =>
      {
        'id': 3,
        'fields': [
          {'name': 'member', 'type': 'uint', 'bits': 32},
          {
            'name': 'tier',
            'type': 'enum',
            'values': ['standard', 'silver', 'gold', 'platinum'],
          },
        ],
        ...overrides,
      };
}
