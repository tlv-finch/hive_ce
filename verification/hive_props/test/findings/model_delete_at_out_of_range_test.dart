// M1: BoxBase.deleteAt documents "If it does not exist, nothing happens", but
// an index past the end throws, synchronously.
@Tags(['finding'])
library;

import 'dart:io';

import 'package:hive_ce/src/hive_impl.dart';
import 'package:test/test.dart';

void main() {
  test('deleteAt an index that does not exist changes nothing', () async {
    final dir = Directory.systemTemp.createTempSync('hive_model_');
    final hive = HiveImpl()..init(dir.path);
    addTearDown(() async {
      await hive.close();
      dir.deleteSync(recursive: true);
    });
    final box = await hive.openBox<int>('b');
    await box.put('a', 1);
    // As documented since the fix, like putAt and keyAt.
    expect(() => box.deleteAt(1), throwsRangeError);
    expect(box.toMap(), {'a': 1});
  });
}
