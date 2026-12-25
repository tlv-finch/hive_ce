// M1: valuesBetween finds startKey with the box's comparator but endKey with
// ==, so an endKey the box contains (by its comparator) is ignored and the
// range runs to the end of the box.
@Tags(['finding'])
library;

import 'dart:io';

import 'package:hive_ce/src/hive_impl.dart';
import 'package:test/test.dart';

int ignoreCase(dynamic a, dynamic b) =>
    (a as String).toLowerCase().compareTo((b as String).toLowerCase());

void main() {
  test('valuesBetween stops at endKey under a custom comparator', () async {
    final dir = Directory.systemTemp.createTempSync('hive_model_');
    final hive = HiveImpl()..init(dir.path);
    addTearDown(() async {
      await hive.close();
      dir.deleteSync(recursive: true);
    });
    final box = await hive.openBox<int>('b', keyComparator: ignoreCase);
    await box.putAll({'a': 1, 'b': 2, 'c': 3});
    expect(box.containsKey('B'), isTrue);
    expect(box.valuesBetween(startKey: 'A', endKey: 'B').toList(), [1, 2]);
  });
}
