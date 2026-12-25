// W4: boxExists with a collection does not abort the upgrade it triggers, so asking
// creates the database, empty, at version 1. BoxCollection.open then never
// creates its stores, and every use of the collection throws NotFoundError.
// Run with: dart test -p chrome --run-skipped (CHROME_EXECUTABLE if elsewhere)
@Tags(['finding'])
@TestOn('browser')
library;

// ignore: implementation_imports
import 'package:hive_ce/src/hive_impl.dart';
// ignore: implementation_imports
import 'package:hive_ce/src/box_collection/box_collection_indexed_db.dart';
import 'package:test/test.dart';

Future<BoxCollection> open(String name,
        [Set<String> boxes = const {'x', 'y'}]) =>
    BoxCollection.open(name, boxes);

var _n = 0;
String fresh() => 'web_${DateTime.now().microsecondsSinceEpoch}_${_n++}';

void main() {
  test('asking whether a box exists changes nothing', () async {
    final name = fresh();
    expect(await HiveImpl().boxExists('x', collection: name), isFalse);
    final collection = await open(name);
    final box = await collection.openBox<String>('x');
    await box.put('a', '1');
  });
}
