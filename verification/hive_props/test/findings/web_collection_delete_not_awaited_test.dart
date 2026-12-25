// W2/K4: BoxCollection.deleteFromDisk on web does not wait for deleteDatabase, nor
// look at its result: it completes before the data is gone, and also when the
// delete is blocked or fails.
// Run with: dart test -p chrome --run-skipped (CHROME_EXECUTABLE if elsewhere)
@Tags(['finding'])
@TestOn('browser')
library;

import 'dart:js_interop';

// ignore: implementation_imports
import 'package:hive_ce/src/box_collection/box_collection_indexed_db.dart';
import 'package:test/test.dart';
import 'package:web/web.dart';

Future<BoxCollection> open(String name,
        [Set<String> boxes = const {'x', 'y'}]) =>
    BoxCollection.open(name, boxes);

const limit = Duration(seconds: 3);
var _n = 0;
String fresh() => 'web_${DateTime.now().microsecondsSinceEpoch}_${_n++}';

void main() {
  test('a deleted collection is gone', () async {
    final name = fresh();
    final otherTab = await open(name);
    final collection = await open(name);
    await (await collection.openBox<String>('x')).put('a', 'private');
    await collection.deleteFromDisk().timeout(limit);
    final names = (await window.indexedDB.databases().toDart).toDart;
    final exists = names.any((database) => database.name == name);
    otherTab.close();
    expect(exists, isFalse, reason: 'deleteFromDisk completed without error');
  });
}
