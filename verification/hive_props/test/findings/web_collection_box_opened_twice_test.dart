// O5: BoxCollection.openBox(preload: true) registers the box only after loading
// it. A second openBox meanwhile makes a second box with its own cache, which
// never sees the first one's writes.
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
  test('opening a collection box twice at once gives one box', () async {
    final collection = await open(fresh());
    final [one, two] = await Future.wait([
      collection.openBox<String>('x', preload: true),
      collection.openBox<String>('x', preload: true),
    ]);
    await one.put('a', 'old');
    await two.get('a');
    await one.put('a', 'new');
    expect(await two.get('a'), 'new');
  });
}
