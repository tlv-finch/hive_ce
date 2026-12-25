// W3: deleteBoxFromDisk with a collection opens the database itself, and when it
// is empty deletes it without closing that connection: it waits for itself,
// forever.
// Run with: dart test -p chrome --run-skipped (CHROME_EXECUTABLE if elsewhere)
@Tags(['finding'])
@TestOn('browser')
library;

// ignore: implementation_imports
import 'package:hive_ce/src/hive_impl.dart';
import 'package:test/test.dart';

const limit = Duration(seconds: 3);
var _n = 0;
String fresh() => 'web_${DateTime.now().microsecondsSinceEpoch}_${_n++}';

void main() {
  test('deleting a box of a collection that does not exist finishes', () async {
    await HiveImpl().deleteBoxFromDisk('a', collection: fresh()).timeout(limit);
  });
}
