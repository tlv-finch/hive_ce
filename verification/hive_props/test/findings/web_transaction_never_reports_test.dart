// W2/F1: on web, BoxCollection.transaction starts its writes unawaited and never
// awaits its own completer, so it returns before the commit and a failed write
// is an uncaught error while the cache says it is stored. Reloading right after
// transaction() returned lost its writes in 2 of 50 reloads (swarm/web/hive_web
// pages/durable.dart?mode=txn&size=10&n=50).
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
  test('a transaction whose write failed throws', () async {
    final collection = await open(fresh());
    final box = await collection.openBox<Object>('x');
    final uncaught = <Object>[];
    Object? thrown;
    await runZonedGuarded(() async {
      try {
        // Not storable without a fromJson converter.
        await collection.transaction(() => box.put('a', DateTime(2020)));
      } catch (e) {
        thrown = e;
      }
      await Future<void>.delayed(const Duration(milliseconds: 300));
    }, (e, _) => uncaught.add(e));
    expect(thrown, isNotNull,
        reason: 'uncaught instead: $uncaught; get says ${await box.get('a')}');
  });
}
