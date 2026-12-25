// W1/W4: initialize reads the keys in one transaction and the values in another,
// and pairs them by position. A write from another tab in between shifts them:
// the box opens with values under the wrong keys, or throws a RangeError.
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
  test('a box opened while another tab writes pairs keys and values', () async {
    final name = fresh();
    final writer = await HiveImpl().openBox<dynamic>(name);
    final reader = HiveImpl();
    await writer.putAll({for (var i = 10; i < 40; i++) 'k$i': 'v$i'});
    final wrong = <String>[];
    for (var round = 0; round < 200 && wrong.isEmpty; round++) {
      final opening = reader.openBox<dynamic>(name);
      // Moves the delete across the reader's two transactions.
      await Future<void>.delayed(Duration(milliseconds: round % 8));
      // One key gone and one new: as many values as keys, shifted.
      final writing = writer.delete('k10');
      final adding = writer.put('k99', 'v99');
      try {
        final box = await opening;
        for (final String key in box.keys) {
          if (box.get(key) != 'v${key.substring(1)}') {
            wrong.add('$key holds ${box.get(key)}');
          }
        }
        await box.close();
      } on RangeError catch (e) {
        wrong.add('open threw $e');
      }
      await writing;
      await adding;
      await writer.delete('k99');
      await writer.put('k10', 'v10');
    }
    expect(wrong, isEmpty);
  });
}
