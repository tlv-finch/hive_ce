// K1 on web: nothing checks the key. A lazy box opens with any key or none, and
// a plain box holding only strings, doubles and bools opens with a key. One
// write through such a box leaves it impossible to open eagerly with any key.
// Run with: dart test -p chrome (CHROME_EXECUTABLE if Chrome is elsewhere)
@Tags(['finding'])
@TestOn('browser')
library;

import 'package:hive_ce/hive_ce.dart';
// ignore: implementation_imports
import 'package:hive_ce/src/hive_impl.dart';
import 'package:test/test.dart';

void main() {
  final right = HiveAesCipher(List.filled(32, 1));
  final wrong = HiveAesCipher(List.filled(32, 2));

  Future<void> write(String name, HiveCipher? cipher) async {
    final box = await HiveImpl().openBox<dynamic>(name, encryptionCipher: cipher);
    await box.put('a', 'hello');
    await box.close();
  }

  test('a lazy box refuses another key', () async {
    await write('enc_lazy_wrong', right);
    await expectLater(
        HiveImpl().openLazyBox<dynamic>('enc_lazy_wrong', encryptionCipher: wrong),
        throwsA(anything));
  });

  test('a lazy box refuses to open without its key', () async {
    await write('enc_lazy_none', right);
    await expectLater(HiveImpl().openLazyBox<dynamic>('enc_lazy_none'),
        throwsA(anything));
  });

  // Apps that added a key to an existing box rely on this, so it is allowed.
  test('a plain box that is opened with a key stays readable', () async {
    await write('enc_plain', null);
    for (final value in [1, 2]) {
      final box = await HiveImpl()
          .openBox<dynamic>('enc_plain', encryptionCipher: right);
      expect(box.get('a'), 'hello');
      if (value == 2) expect(box.get('b'), 1);
      await box.put('b', value);
      await box.close();
    }
  });

  test('the right key still opens the box after a wrong one was used', () async {
    await write('enc_mixed', right);
    try {
      final lazy = await HiveImpl()
          .openLazyBox<dynamic>('enc_mixed', encryptionCipher: wrong);
      // Long enough that a chance match of the padding cannot decode.
      await lazy.put('b', {for (var i = 0; i < 20; i++) 'k$i': i});
      await lazy.close();
    } on HiveError {
      // Refused, which is fine too.
    }
    final box = await HiveImpl()
        .openBox<dynamic>('enc_mixed', encryptionCipher: right);
    expect(box.get('a'), 'hello');
    await box.close();
  });
}
