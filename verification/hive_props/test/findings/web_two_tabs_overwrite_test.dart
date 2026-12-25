// W4/M3: a tab loads a box's keys once and never hears of another tab's writes.
// Both tabs hand out the same next key, so add() in one overwrites the entry
// the other just added; eager boxes and CollectionBox caches stay stale.
// Run with: dart test -p chrome --run-skipped (CHROME_EXECUTABLE if elsewhere)
@Tags(['finding'])
@TestOn('browser')
library;

// ignore: implementation_imports
import 'package:hive_ce/src/hive_impl.dart';
import 'package:test/test.dart';

var _n = 0;
String fresh() => 'web_${DateTime.now().microsecondsSinceEpoch}_${_n++}';

void main() {
  test('entries added in two tabs are both kept', () async {
    final name = fresh();
    final one = await HiveImpl().openBox<dynamic>(name);
    final two = await HiveImpl().openBox<dynamic>(name);
    await one.add('from tab one');
    await two.add('from tab two');
    final later = await HiveImpl().openBox<dynamic>(name);
    expect(later.values, unorderedEquals(['from tab one', 'from tab two']));
  });
}
