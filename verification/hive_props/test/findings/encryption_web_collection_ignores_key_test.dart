// On web, BoxCollection.open takes a key and ignores it: everything is stored
// in the clear.
// Run with: dart test -p chrome (CHROME_EXECUTABLE if Chrome is elsewhere)
@Tags(['finding'])
@TestOn('browser')
library;

import 'package:hive_ce/hive_ce.dart';
import 'package:test/test.dart';

void main() {
  test('a collection opened with a key encrypts', () async {
    final key = HiveAesCipher(List.filled(32, 1));
    final written = await BoxCollection.open('enc_col', {'a'}, key: key);
    final box = await written.openBox<String>('a');
    await box.put('k', 'secret');
    written.close();

    // Without the key.
    final plain = await BoxCollection.open('enc_col', {'a'});
    Object? got;
    try {
      got = await (await plain.openBox<String>('a')).get('k');
    } catch (e) {
      got = e;
    }
    plain.close();
    expect(got, isNot('secret'));
  });
}
