import 'dart:typed_data';

import 'package:base32_key/base32_key.dart';
import 'package:test/test.dart';

Matcher throwsCode(String code, [List<int>? groups]) {
  var m = isA<Base32KeyException>().having((e) => e.code.code, 'code', code);
  if (groups != null) m = m.having((e) => e.invalidGroups, 'groups', groups);
  return throwsA(m);
}

const values = {
  'campaign': 12,
  'expires': '2026-12-31',
  'amount': 50000,
  'serial': 1,
};

void main() {
  group('encoding', () {
    test('hex prefix and errors', () {
      expect(fromHex('0xC0FFEE'), '222ET-3ZZGN');
      for (final bad in ['', '0x', 'xyz']) {
        expect(() => fromHex(bad), throwsCode('INVALID_HEX'));
      }
      expect(() => fromHex('ab', letterCase: LetterCase.auto),
          throwsArgumentError);
    });

    test('zero round trips', () {
      for (final grouped in [true, false]) {
        for (final checked in [true, false]) {
          for (final c in [LetterCase.upper, LetterCase.lower]) {
            final key =
                fromHex('0', grouped: grouped, checked: checked, letterCase: c);
            expect(
                toHex(key, grouped: grouped, checked: checked, letterCase: c),
                '0');
          }
        }
      }
    });

    test('bytes options', () {
      expect(toBytes('222ET-3ZZGN'), [0xc0, 0xff, 0xee]);
      expect(toBytes('222ET-3ZZGN', length: 4), [0, 0xc0, 0xff, 0xee]);
      expect(toBytes(fromHex('0'), length: 0), isEmpty);
      expect(() => toBytes('222ET-3ZZGN', length: 2),
          throwsCode('INVALID_LENGTH'));
      expect(() => toBytes('222ET-3ZZGN', length: -1), throwsArgumentError);
      expect(() => fromBytes([]), throwsArgumentError);
      expect(() => fromBytes([1], withLength: true, grouped: false),
          throwsArgumentError);
      expect(() => toBytes('22222', withLength: true, grouped: false),
          throwsArgumentError);
      expect(toBytes(fromBytes([0, 0, 7], withLength: true), withLength: true),
          [0, 0, 7]);
    });

    test('cut or padded length-prefixed keys are rejected', () {
      final key =
          fromBytes(Uint8List.fromList([1, 2, 3, 4, 5, 6]), withLength: true);
      final cut = key.substring(0, key.length - 6);
      expect(
          () => toBytes(cut, withLength: true), throwsCode('INVALID_LENGTH'));
      expect(() => toBytes('$key-22222', withLength: true),
          throwsCode('INVALID_LENGTH'));
    });

    test('error messages name the groups', () {
      expect(
          () => toHex('222EX-3ZZGN-2222'),
          throwsA(isA<Base32KeyException>().having(
              (e) => e.message, 'message', contains('groups 1, 3 have'))));
      expect(
          () => toHex('222ET', groups: 2),
          throwsA(isA<Base32KeyException>()
              .having((e) => e.message, 'message',
                  'Invalid key: expected 2 groups, got 1')
              .having((e) => e.invalidGroups, 'groups', [1])));
      expect(() => validate('222ET', groups: 0), throwsArgumentError);
      expect(() => validate('222ET', grouped: false, groups: 1),
          throwsArgumentError);
    });

    test('prefix checks', () {
      expect(() => fromHex('c0ffee', prefix: 'L-C'), throwsArgumentError);
      expect(fromHex('c0ffee', prefix: ''), '222ET-3ZZGN');
      expect(toHex('lc-222et-3zzgn', prefix: 'LC', normalize: true), 'c0ffee');
      expect(() => toHex('LC222ET-3ZZGN', prefix: 'LC'),
          throwsCode('INVALID_PREFIX'));
    });
  });

  group('generateKey', () {
    test('shape and uniqueness', () {
      final keys = {for (var i = 0; i < 100; i++) generateKey()};
      expect(keys, hasLength(100));
      for (final key in keys) {
        expect(key,
            matches(RegExp(r'^([2-9A-HJ-NP-Z]{5}-){3}[2-9A-HJ-NP-Z]{5}$')));
        expect(validate(key).valid, isTrue);
      }
      expect(generateKey(groups: 2, prefix: 'LC', letterCase: LetterCase.lower),
          matches(RegExp(r'^LC-[a-z2-9]{5}-[a-z2-9]{5}$')));
    });

    test('deterministic random keeps leading zeros', () {
      expect(generateKey(groups: 1, random: (n) => List.filled(n, 0)), '22222');
      expect(
          generateKey(
              groups: 2, grouped: false, random: (n) => List.filled(n, 0)),
          '222222222');
    });

    test('filter and errors', () {
      var calls = 0;
      final key = generateKey(filter: (k) => ++calls > 3);
      expect(validate(key).valid, isTrue);
      expect(calls, 4);
      expect(() => generateKey(filter: (_) => false, maxAttempts: 3),
          throwsCode('GENERATION_FAILED'));
      expect(() => generateKey(groups: 0), throwsArgumentError);
      expect(() => generateKey(maxAttempts: 0), throwsArgumentError);
      expect(() => generateKey(random: (n) => [1]), throwsArgumentError);
    });
  });

  group('signed keys', () {
    test('round trip, typos and secrets', () {
      final payload = [0, 0, 1, 42];
      final key = signKey(payload, 's3cret');
      expect(key, '222BA-22222-22BCC-8255N-DK73S');
      expect(verifyKey(key, 's3cret'), payload);
      expect(verifyKey(key, 's3cret'.codeUnits), payload);
      expect(() => verifyKey(key, 'wrong'), throwsCode('INVALID_SIGNATURE'));
      final typo = '${key.substring(0, 6)}3${key.substring(7)}';
      expect(() => verifyKey(typo, 's3cret'),
          throwsCode('CHECKSUM_MISMATCH', [1]));
      expect(
          verifyKey(signKey(payload, 's', letterCase: LetterCase.lower), 's',
              letterCase: LetterCase.auto),
          payload);
      for (final bad in [3, 33]) {
        expect(() => signKey(payload, 's', tagBytes: bad), throwsArgumentError);
      }
      expect(() => signKey(payload, ''), throwsArgumentError);
      expect(() => signKey(payload, 42), throwsArgumentError);
      expect(() => verifyKey(fromBytes([1, 2], withLength: true), 's'),
          throwsCode('INVALID_SIGNATURE'));
    });
  });

  group('input helpers', () {
    test('formatInput and suggest options', () {
      expect(formatInput('222et3zzgn', letterCase: LetterCase.auto),
          '222ET-3ZZGN');
      expect(() => suggest('222TE', limit: 0), throwsArgumentError);
      expect(suggest('XX-222TE-3ZZGN', prefix: 'LC'), isEmpty);
      expect(suggest('222TE-3ZZGN', normalize: false), ['222ET-3ZZGN']);
    });
  });

  group('key templates', () {
    final voucher = KeyTemplate(KeyTemplatePresets.voucher({'prefix': 'LC'}));

    test('round trip and dates', () {
      final key = voucher
          .sign({...values, 'expires': DateTime.utc(2026, 12, 31)}, 's3cret');
      expect(key, 'LC-262EC-39Y2M-2EJ2F-22A2W-Q352U-DURHQ');
      expect(voucher.groups, 6);
      final back = voucher.verify(
          key.toLowerCase().replaceAll('-', ' '), 's3cret',
          today: DateTime(2026, 12, 31));
      expect(back['expires'], DateTime.utc(2026, 12, 31));
      expect(back['amount'], 50000);
      expect(() => voucher.verify(key, 's3cret', today: '2027-01-01'),
          throwsCode('EXPIRED'));
      expect(() => voucher.verify(key, 's3cret', today: 'nope'),
          throwsArgumentError);
      expect(() => voucher.verify(key, ''), throwsArgumentError);
    });

    test('default today is the current UTC date', () {
      final t = KeyTemplate(KeyTemplatePresets.activation());
      final key =
          t.sign({'product': 1, 'expires': '2199-01-01', 'serial': 2}, 'k');
      expect(t.verify(key, 'k')['serial'], 2);
      final old =
          t.sign({'product': 1, 'expires': '2020-01-02', 'serial': 2}, 'k');
      expect(() => t.verify(old, 'k'), throwsCode('EXPIRED'));
    });

    test('encrypted serials look unrelated', () {
      final order = KeyTemplate({
        'id': 9,
        'fields': [
          {'name': 'order', 'type': 'uint', 'bits': 40},
        ],
        'encrypt': true,
        'tagBytes': 0,
      });
      final keys = [
        for (var n = 0; n < 200; n++) order.sign({'order': n}, 's')
      ];
      expect(
          keys.map((k) => k.substring(0, 5)).toSet().length, greaterThan(150));
      for (var n = 0; n < keys.length; n++) {
        expect(order.verify(keys[n], 's'), {'order': n});
      }
    });

    test('verify errors', () {
      expect(() => voucher.verify('XX-262EC', 's3cret'),
          throwsCode('INVALID_PREFIX'));
      expect(() => voucher.verify('LC-262EC', 's3cret'),
          throwsCode('INVALID_LENGTH'));
      final member = KeyTemplate({
        'id': 3,
        'fields': [
          {
            'name': 'tier',
            'type': 'enum',
            'values': ['a', 'b', 'c'],
          },
        ],
        'tagBytes': 4,
      });
      final raw = KeyTemplate({
        'id': 3,
        'fields': [
          {'name': 'tier', 'type': 'uint', 'bits': 2},
        ],
        'tagBytes': 4,
      });
      expect(() => member.verify(raw.sign({'tier': 3}, 's'), 's'),
          throwsCode('UNKNOWN_TEMPLATE'));
    });

    test('verifyKeyTemplates', () {
      final templates = [
        KeyTemplate(KeyTemplatePresets.member()),
        KeyTemplate(KeyTemplatePresets.activation({'prefix': 'LC'})),
        voucher,
      ];
      final key = voucher.sign(values, 's3cret');
      final match =
          verifyKeyTemplates(templates, key, 's3cret', today: '2026-01-01');
      expect(match.template, same(voucher));
      expect(match.values['amount'], 50000);
      expect(
          () =>
              verifyKeyTemplates(templates, key, 'wrong', today: '2026-01-01'),
          throwsCode('INVALID_SIGNATURE'));
      expect(() => verifyKeyTemplates(templates.take(1), key, 's3cret'),
          throwsCode('UNKNOWN_TEMPLATE'));
      expect(
          () => verifyKeyTemplates(
              templates, 'LC-262EC-39Y2M-2EJ2F-22A2W-Q352U-DURH!', 's'),
          throwsCode('INVALID_CHARACTER'));
    });

    test('sign errors', () {
      final bad = <Map<String, Object?>>[
        {...values, 'extra': 1},
        {...values}..remove('serial'),
        {...values, 'amount': 50001},
        {...values, 'amount': -1000},
        {...values, 'amount': true},
        {...values, 'expires': '2019-12-31'},
        {...values, 'expires': '2026-02-30'},
        {...values, 'expires': 5},
      ];
      for (final v in bad) {
        expect(() => voucher.sign(v, 's3cret'), throwsArgumentError,
            reason: '$v');
      }
      final flags = KeyTemplate({
        'id': 4,
        'fields': [
          {'name': 'on', 'type': 'bool'},
          {
            'name': 'color',
            'type': 'enum',
            'values': ['red', 'blue'],
          },
        ],
      });
      for (final v in [
        {'on': 1, 'color': 'red'},
        {'on': true, 'color': 'green'},
      ]) {
        expect(() => flags.sign(v, 's'), throwsArgumentError);
      }
      expect(flags.verify(flags.sign({'on': true, 'color': 'blue'}, 's'), 's'),
          {'on': true, 'color': 'blue'});
    });

    test('definition errors', () {
      final base = {
        'id': 1,
        'fields': [
          {'name': 'n', 'type': 'uint', 'bits': 8},
        ],
      };
      final bad = <Map<String, Object?>>[
        {...base, 'id': 256},
        {...base, 'id': true},
        {...base, 'encrypt': 'yes'},
        {...base, 'tagBytes': 0},
        {...base, 'tagBytes': 3},
        {...base, 'tagBytes': 33},
        {...base, 'case': 'auto'},
        {...base, 'prefix': 'a-b'},
        {...base, 'fields': <Object>[]},
        {
          ...base,
          'fields': ['n'],
        },
        {
          ...base,
          'fields': [
            {'name': '1n', 'type': 'uint', 'bits': 8},
          ],
        },
        {
          ...base,
          'fields': [
            {'name': 'n', 'type': 'uint', 'bits': 49},
          ],
        },
        {
          ...base,
          'fields': [
            {'name': 'n', 'type': 'date', 'bits': 25},
          ],
        },
        {
          ...base,
          'fields': [
            {
              'name': 'n',
              'type': 'enum',
              'values': ['a'],
            },
          ],
        },
        {
          ...base,
          'fields': [
            {
              'name': 'n',
              'type': 'enum',
              'values': ['a', 'a'],
            },
          ],
        },
        {
          ...base,
          'fields': [
            {'name': 'n', 'type': 'float'},
          ],
        },
        {
          ...base,
          'fields': [
            {'name': 'n', 'type': 'bool'},
            {'name': 'n', 'type': 'bool'},
          ],
        },
        {...base, 'expires': 'n'},
        {
          ...base,
          'fields': [
            for (var i = 0; i < 6; i++)
              {'name': 'f$i', 'type': 'uint', 'bits': 48},
          ],
        },
      ];
      for (final d in bad) {
        expect(() => KeyTemplate(d), throwsArgumentError, reason: '$d');
      }
    });
  });
}
