// M1/M2: on web, getAllKeys, getAllValues and get after clear() inside a
// transaction read storage, which does not have the transaction's buffered
// writes yet. On files the same code sees them.
// Run with: dart test -p chrome --run-skipped (CHROME_EXECUTABLE if elsewhere)
@Tags(['finding'])
@TestOn('browser')
library;

// ignore: implementation_imports
import 'package:hive_ce/src/box_collection/box_collection_indexed_db.dart';
import 'package:test/test.dart';

Future<BoxCollection> open(String name,
        [Set<String> boxes = const {'x', 'y'}]) =>
    BoxCollection.open(name, boxes);

var _n = 0;
String fresh() => 'web_${DateTime.now().microsecondsSinceEpoch}_${_n++}';

void main() {
  test('a transaction reads what it wrote', () async {
    final collection = await open(fresh());
    final box = await collection.openBox<String>('x');
    await box.put('old', '1');
    await collection.transaction(() async {
      await box.clear();
      await box.put('new', '2');
      expect(await box.get('old'), isNull);
      expect(await box.getAllKeys(), ['new']);
      expect(await box.getAllValues(), {'new': '2'});
    });
  });
}
