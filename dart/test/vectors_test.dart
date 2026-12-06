// Checks the port against the shared test-vectors.json in the repository
// root. The file is read in a VM isolate, so this also runs on the web
// platforms (`dart test -p node` or `-p chrome`).
import 'dart:convert';

import 'package:base32_key/base32_key.dart';
import 'package:test/test.dart';

const _loader = '''
import 'dart:io';
import 'package:stream_channel/stream_channel.dart';

void hybridMain(StreamChannel<Object?> channel) {
  channel.sink.add(File('../test-vectors.json').readAsStringSync());
  channel.sink.close();
}
''';

typedef Json = Map<String, dynamic>;

List<int> hexBytes(String hex) => [
      for (var i = 0; i < hex.length; i += 2)
        int.parse(hex.substring(i, i + 2), radix: 16),
    ];

LetterCase caseOf(Object? name) => switch (name) {
      'lower' => LetterCase.lower,
      'auto' => LetterCase.auto,
      _ => LetterCase.upper,
    };

const modes = {
  'grouped': (grouped: true, checked: true),
  'ungrouped': (grouped: false, checked: true),
  'groupedUnchecked': (grouped: true, checked: false),
  'ungroupedUnchecked': (grouped: false, checked: false),
};

Object? plain(Object? value) {
  if (value is DateTime) {
    return '${value.year.toString().padLeft(4, '0')}-'
        '${value.month.toString().padLeft(2, '0')}-'
        '${value.day.toString().padLeft(2, '0')}';
  }
  return value;
}

void main() {
  late Json v;

  setUpAll(() async {
    final channel = spawnHybridCode(_loader);
    v = jsonDecode(await channel.stream.first as String) as Json;
  });

  List<Json> list(String name) => (v[name] as List).cast<Json>();

  test('valid', () {
    for (final item in list('valid')) {
      for (final c in ['upper', 'lower']) {
        for (final MapEntry(key: mode, value: o) in modes.entries) {
          final key = (item[c] as Json)[mode] as String;
          final reason = '${item['hex']} $c $mode';
          expect(
              fromHex(item['hex'] as String,
                  grouped: o.grouped,
                  checked: o.checked,
                  letterCase: caseOf(c)),
              key,
              reason: reason);
          expect(
              toHex(key,
                  grouped: o.grouped,
                  checked: o.checked,
                  letterCase: caseOf(c)),
              item['hex'],
              reason: reason);
          expect(
              validate(key,
                      grouped: o.grouped,
                      checked: o.checked,
                      letterCase: caseOf(c))
                  .valid,
              isTrue,
              reason: reason);
        }
      }
    }
  });

  test('invalid', () {
    for (final item in list('invalid')) {
      final key = item['key'] as String;
      expect(
          () => toHex(key),
          throwsA(isA<Base32KeyException>()
              .having((e) => e.code.code, 'code', item['code'])
              .having((e) => e.invalidGroups, 'invalidGroups',
                  item['invalidGroups'])),
          reason: key);
      final r = validate(key);
      expect([
        r.valid,
        r.invalidGroups,
        r.code?.code
      ], [
        false,
        item['invalidGroups'],
        item['code']
      ], reason: key);
    }
  });

  test('bytes', () {
    for (final item in list('bytes')) {
      final data = hexBytes(item['hex'] as String);
      expect(fromBytes(data, withLength: true), item['withLength']);
      expect(toBytes(item['withLength'] as String, withLength: true), data);
    }
  });

  test('prefixed', () {
    for (final item in list('prefixed')) {
      final prefix = item['prefix'] as String;
      expect(fromHex(item['hex'] as String, prefix: prefix), item['key']);
      expect(toHex(item['key'] as String, prefix: prefix), item['hex']);
    }
    for (final item in list('invalidPrefixed')) {
      final key = item['key'] as String, prefix = item['prefix'] as String;
      final r = validate(key, prefix: prefix);
      expect([r.valid, r.invalidGroups, r.code?.code],
          [false, <int>[], item['code']]);
      expect(
          () => toHex(key, prefix: prefix),
          throwsA(isA<Base32KeyException>()
              .having((e) => e.code.code, 'code', item['code'])));
    }
  });

  test('normalized', () {
    for (final item in list('normalized')) {
      expect(
          toHex(item['input'] as String,
              normalize: true,
              grouped: item['grouped'] as bool? ?? true,
              letterCase: caseOf(item['case']),
              prefix: item['prefix'] as String?),
          item['hex'],
          reason: item['input'] as String);
    }
  });

  test('signed', () {
    for (final item in list('signed')) {
      final payload = hexBytes(item['payloadHex'] as String);
      final tagBytes = item['tagBytes'] as int;
      final c = caseOf(item['case']);
      final prefix = item['prefix'] as String?;
      expect(
          signKey(payload, item['secret'] as String,
              tagBytes: tagBytes, letterCase: c, prefix: prefix),
          item['key']);
      expect(
          verifyKey(item['key'] as String, item['secret'] as String,
              tagBytes: tagBytes, letterCase: c, prefix: prefix),
          payload);
    }
    for (final item in list('invalidSigned')) {
      expect(
          () => verifyKey(item['key'] as String, item['secret'] as String,
              tagBytes: item['tagBytes'] as int),
          throwsA(isA<Base32KeyException>()
              .having((e) => e.code.code, 'code', item['code'])));
    }
  });

  test('groupCount', () {
    for (final item in list('groupCount')) {
      final r = validate(item['key'] as String, groups: item['groups'] as int);
      expect([
        r.valid,
        r.invalidGroups,
        r.code?.code
      ], [
        item['valid'],
        item['invalidGroups'],
        item['code']
      ], reason: item['key'] as String);
    }
  });

  test('autoCase', () {
    for (final item in list('autoCase')) {
      final key = item['key'] as String;
      if (item.containsKey('hex')) {
        expect(toHex(key, letterCase: LetterCase.auto), item['hex']);
      } else {
        expect(
            () => toHex(key, letterCase: LetterCase.auto),
            throwsA(isA<Base32KeyException>()
                .having((e) => e.code.code, 'code', item['code'])
                .having((e) => e.invalidGroups, 'invalidGroups',
                    item['invalidGroups'])),
            reason: key);
      }
    }
  });

  test('formatted', () {
    for (final item in list('formatted')) {
      final o = item['options'] as Json;
      expect(
          formatInput(item['input'] as String,
              grouped: o['grouped'] as bool? ?? true,
              checked: o['checked'] as bool? ?? true,
              letterCase: caseOf(o['case']),
              prefix: o['prefix'] as String?,
              groups: o['groups'] as int?),
          item['output'],
          reason: jsonEncode(item));
    }
  });

  test('suggestions', () {
    for (final item in list('suggestions')) {
      final o = item['options'] as Json;
      expect(
          suggest(item['input'] as String,
              grouped: o['grouped'] as bool? ?? true,
              checked: o['checked'] as bool? ?? true,
              letterCase: caseOf(o['case']),
              normalize: o['normalize'] as bool? ?? true,
              prefix: o['prefix'] as String?,
              groups: o['groups'] as int?,
              limit: o['limit'] as int? ?? 5),
          item['suggestions'],
          reason: jsonEncode(item));
    }
  });

  test('templates', () {
    for (final item in list('templates')) {
      final template = KeyTemplate(item['definition'] as Json);
      final values = item['values'] as Json;
      final key = template.sign(values, item['secret'] as String);
      expect(key, item['key'], reason: jsonEncode(item['definition']));
      final back =
          template.verify(key, item['secret'] as String, today: '2020-01-01');
      expect(back.map((k, x) => MapEntry(k, plain(x))), values);
    }
    for (final item in list('invalidTemplates')) {
      final template = KeyTemplate(item['definition'] as Json);
      expect(
          () => template.verify(item['key'] as String, item['secret'] as String,
              today: item['today']),
          throwsA(isA<Base32KeyException>()
              .having((e) => e.code.code, 'code', item['code'])),
          reason: jsonEncode(item));
    }
  });
}
