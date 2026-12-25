// W4/K4: no connection listens for versionchange, so none gives way to a delete.
// With the box open in another tab, deleteBoxFromDisk and deleteFromDisk never
// finish, and neither does any later open of that box in any tab.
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
  test('a box open in another tab can be deleted', () async {
    final name = fresh();
    final otherTab = await HiveImpl().openBox<dynamic>(name);
    await otherTab.put('a', 1);
    final box = await HiveImpl().openBox<dynamic>(name);
    await box.deleteFromDisk().timeout(limit);
  });
}
