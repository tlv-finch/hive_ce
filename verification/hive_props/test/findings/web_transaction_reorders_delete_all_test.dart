// O2: on web a transaction replays its writes all at once, but deleteAll issues
// its second delete only after the first finished, behind the writes that came
// after it. deleteAll([a, b]) then put(b) ends without b.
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
  test('a put after deleteAll in one transaction survives', () async {
    final name = fresh();
    final collection = await open(name);
    final box = await collection.openBox<String>('x');
    await box.put('a', 'old');
    await box.put('b', 'old');
    await collection.transaction(() async {
      await box.deleteAll(['a', 'b']);
      await box.put('b', 'new');
    });
    await Future<void>.delayed(const Duration(milliseconds: 300));
    final again = await open(name);
    expect(await (await again.openBox<String>('x')).get('b'), 'new');
  });
}
