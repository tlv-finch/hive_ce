// W2: on web, BoxCollection.transaction has no try/finally: when its action
// throws, _txnCache stays set, and from then on every put and delete of the
// whole collection completes without ever reaching IndexedDB.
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
  test('writes after a failed transaction are stored', () async {
    final name = fresh();
    var collection = await open(name);
    var box = await collection.openBox<String>('x');
    await expectLater(
        collection.transaction(() async => throw StateError('in the app')),
        throwsStateError);
    await box.put('a', 'saved');
    expect(await box.get('a'), 'saved');
    collection.close();
    collection = await open(name);
    box = await collection.openBox<String>('x');
    expect(await box.get('a'), 'saved', reason: 'after reopening');
  });
}
