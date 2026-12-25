// M1: box.keys and box.values break the Iterator contract (moveNext() after
// the end throws), so skip() past the end crashes instead of being empty.
@Tags(['finding'])
library;

import 'dart:io';

import 'package:hive_ce/src/hive_impl.dart';
import 'package:test/test.dart';

void main() {
  test('skipping more entries than the box has gives an empty iterable',
      () async {
    final dir = Directory.systemTemp.createTempSync('hive_model_');
    final hive = HiveImpl()..init(dir.path);
    addTearDown(() async {
      await hive.close();
      dir.deleteSync(recursive: true);
    });
    final box = await hive.openBox<int>('b');
    await box.put('a', 1);
    // What the same calls give on a map.
    expect({'a': 1}.keys.skip(2).toList(), isEmpty);
    expect(box.toMap().values.skip(2).toList(), isEmpty);

    expect(box.keys.skip(2).toList(), isEmpty);
    expect(box.values.skip(2).toList(), isEmpty);
  });
}
