// K1: the web format has no checksum, so nothing notices a wrong or missing key.
// A lazy box always opens; an eager one, or a read, fails only if the garbage
// happens not to decode. Without the key, several values in a hundred read as something
// else, null or a date; writes then mix two keys in one box.
// Run with: dart test -p chrome --run-skipped (CHROME_EXECUTABLE if elsewhere)
@Tags(['finding'])
@TestOn('browser')
library;

import 'package:hive_ce/hive_ce.dart';
// ignore: implementation_imports
import 'package:hive_ce/src/hive_impl.dart';
import 'package:test/test.dart';

var _n = 0;
String fresh() => 'web_${DateTime.now().microsecondsSinceEpoch}_${_n++}';

void main() {
  test('a missing key is noticed', () async {
    final hive = HiveImpl();
    final read = <String>[];
    for (var i = 0; i < 100; i++) {
      final name = fresh();
      final cipher = HiveAesCipher(List.filled(32, i));
      final box = await hive.openBox<dynamic>(name, encryptionCipher: cipher);
      await box.put('a', 'secret');
      await box.close();
      try {
        final opened = await hive.openBox<dynamic>(name);
        read.add('${opened.get('a')}');
        await opened.close();
      } catch (_) {}
    }
    expect(read, isEmpty, reason: 'values read without the key');
  });

  test('a lazy box does not open with the wrong key', () async {
    final hive = HiveImpl();
    final name = fresh();
    final box = await hive.openLazyBox<dynamic>(name,
        encryptionCipher: HiveAesCipher(List.filled(32, 1)));
    await box.put('a', 'secret');
    await box.close();
    await expectLater(
        hive.openLazyBox<dynamic>(name,
            encryptionCipher: HiveAesCipher(List.filled(32, 2))),
        throwsA(anything));
  });
}
