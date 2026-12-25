// W4/K1: BoxCollection.open on web accepts an encryption key and ignores it: the
// data is stored in the clear.
// Run with: dart test -p chrome --run-skipped (CHROME_EXECUTABLE if elsewhere)
@Tags(['finding'])
@TestOn('browser')
library;

import 'package:hive_ce/hive_ce.dart' show HiveAesCipher;
// ignore: implementation_imports
import 'package:hive_ce/src/box_collection/box_collection_indexed_db.dart';
import 'package:test/test.dart';

Future<BoxCollection> open(String name,
        [Set<String> boxes = const {'x', 'y'}]) =>
    BoxCollection.open(name, boxes);

var _n = 0;
String fresh() => 'web_${DateTime.now().microsecondsSinceEpoch}_${_n++}';

void main() {
  test('a collection opened with a key is encrypted', () async {
    final name = fresh();
    final key = HiveAesCipher(List.filled(32, 1));
    final collection = await BoxCollection.open(name, {'x', 'y'}, key: key);
    await (await collection.openBox<String>('x')).put('a', 'secret');
    collection.close();
    final withoutKey = await open(name);
    Object? read;
    try {
      read = await (await withoutKey.openBox<String>('x')).get('a');
    } catch (_) {}
    expect(read, isNot('secret'));
  });
}
