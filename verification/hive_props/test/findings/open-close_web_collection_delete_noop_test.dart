// K4: on web, deleteBoxFromDisk with a collection deletes the object store only
// in onupgradeneeded, which never fires for a database that exists.
// Run with: dart test -p chrome (CHROME_EXECUTABLE if Chrome is elsewhere)
@Tags(['finding'])
@TestOn('browser')
library;

// ignore: implementation_imports
import 'package:hive_ce/src/hive_impl.dart';
import 'package:test/test.dart';

const limit = Duration(seconds: 3);

void main() {
  test('deleteBoxFromDisk deletes a box in a collection', () async {
    final hive = HiveImpl();
    var box = await hive.openBox<dynamic>('a', collection: 'delete_one');
    await box.put('k', 1);
    await box.close();
    await hive.deleteBoxFromDisk('a', collection: 'delete_one');
    box = await hive.openBox<dynamic>('a', collection: 'delete_one');
    expect(box.keys, isEmpty);
  });
}
