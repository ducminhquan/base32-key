// Run with: dart run example/example.dart
import 'package:base32_key/base32_key.dart';

void main() {
  // Encode and decode.
  final key = fromHex('c0ffee');
  print(key); // 222ET-3ZZGN
  print(toHex(key)); // c0ffee

  // A typo points at the exact group, and suggest() offers a fix.
  final result = validate('222TE-3ZZGN');
  print('${result.code} in group ${result.invalidGroups.first + 1}');
  print(suggest('222TE-3ZZGN')); // [222ET-3ZZGN]

  // Format what the user types in a text field.
  print(formatInput('222et3zz')); // 222ET-3ZZ

  // Random keys and signed keys.
  print(generateKey(prefix: 'LC'));
  final signed = signKey([0, 0, 1, 42], 's3cret');
  print(verifyKey(signed, 's3cret')); // [0, 0, 1, 42]

  // A voucher that carries its campaign, expiry date and amount.
  final voucher = KeyTemplate(KeyTemplatePresets.voucher({'prefix': 'LC'}));
  final code = voucher.sign(
    {'campaign': 12, 'expires': '2026-12-31', 'amount': 50000, 'serial': 1},
    's3cret',
  );
  print(code); // LC-262EC-39Y2M-2EJ2F-22A2W-Q352U-DURHQ
  try {
    print(voucher.verify(code, 's3cret', today: '2026-12-01'));
  } on Base32KeyException catch (e) {
    print('${e.code}: ${e.message}');
  }
}
