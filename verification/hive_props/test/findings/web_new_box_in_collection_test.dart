// W4: BoxCollection.open on web always opens version 1, and creates stores only
// when the database is new. A box name added in a later release never gets its
// store: using it throws, and so does every transaction without boxNames.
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
  test('a collection can gain a box', () async {
    final name = fresh();
    (await open(name, {'x'})).close();
    final collection = await open(name, {'x', 'added'});
    final box = await collection.openBox<String>('added');
    await box.put('a', '1');
    expect(await box.get('a'), '1');
  });
}
