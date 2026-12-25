// W1: a CollectionBox<List<String>> or CollectionBox<Map<String, int>> accepts
// values on web and hands them back from its cache, but reading them after a
// reload throws: dartify gives List<Object?> and Map<Object?, Object?>, which
// get casts to the box's type.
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
  test('typed lists and maps can be read back', () async {
    final name = fresh();
    var collection = await open(name);
    await (await collection.openBox<List<String>>('x')).put('a', ['p']);
    await (await collection.openBox<Map<String, int>>('y')).put('a', {'p': 1});
    collection.close();
    collection = await open(name);
    expect(await (await collection.openBox<List<String>>('x')).get('a'), ['p']);
    expect(await (await collection.openBox<Map<String, int>>('y')).get('a'),
        {'p': 1});
  });
}
