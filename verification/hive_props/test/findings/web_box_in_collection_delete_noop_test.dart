// K4: Box.deleteFromDisk for a box in a collection of several opens the database at
// its current version and waits for an upgrade that never comes: it completes
// and deletes nothing. (StorageBackendJs.deleteFromDisk; the same mistake as in
// BackendManager.deleteBox, see open-close_web_collection_delete_noop.)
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

const limit = Duration(seconds: 3);
var _n = 0;
String fresh() => 'web_${DateTime.now().microsecondsSinceEpoch}_${_n++}';

void main() {
  test('deleteFromDisk empties a box in a collection', () async {
    final name = fresh();
    (await open(name)).close();
    final hive = HiveImpl();
    var box = await hive.openBox<dynamic>('x', collection: name);
    await box.put('a', 1);
    await box.deleteFromDisk().timeout(limit);
    box = await hive.openBox<dynamic>('x', collection: name).timeout(limit);
    expect(box.keys, isEmpty);
  });
}
