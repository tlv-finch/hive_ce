// W2/O2: on web the write buffer of a running transaction belongs to the whole
// collection, not to the transaction. A write made elsewhere meanwhile completes
// into that buffer, and is lost when its box is not one of the transaction's.
// Run with: dart test -p chrome --run-skipped (CHROME_EXECUTABLE if elsewhere)
@Tags(['finding'])
@TestOn('browser')
library;

import 'dart:async';

// ignore: implementation_imports
import 'package:hive_ce/src/box_collection/box_collection_indexed_db.dart';
import 'package:test/test.dart';

Future<BoxCollection> open(String name,
        [Set<String> boxes = const {'x', 'y'}]) =>
    BoxCollection.open(name, boxes);

var _n = 0;
String fresh() => 'web_${DateTime.now().microsecondsSinceEpoch}_${_n++}';

void main() {
  test('a put beside a transaction is stored', () async {
    final name = fresh();
    final collection = await open(name);
    final x = await collection.openBox<String>('x');
    final y = await collection.openBox<String>('y');
    await runZonedGuarded(() async {
      final transaction = collection.transaction(() async {
        await x.put('a', '1');
        await Future<void>.delayed(const Duration(milliseconds: 50));
      }, boxNames: ['x']);
      await y.put('b', '1');
      await transaction;
    }, (e, _) => printOnFailure('uncaught: $e'));
    await Future<void>.delayed(const Duration(milliseconds: 300));
    final again = await open(name);
    expect(await (await again.openBox<String>('y')).get('b'), '1');
  });
}
