@Tags(['finding'])
library;

import 'dart:io';

import 'package:hive_ce/src/hive_impl.dart';
import 'package:test/test.dart';

/// A delete record for a key that is not in the box is garbage that Hive does
/// not count, so compact() sees nothing to do and leaves it in the file.
void main() {
  late Directory dir;

  setUp(() => dir = Directory.systemTemp.createTempSync('hive_finding'));
  tearDown(() => dir.deleteSync(recursive: true));

  test('M5 after compact the file of an empty box is empty', () async {
    final file = File('${dir.path}/b.hive');
    var hive = HiveImpl()..init(dir.path);
    var box = await hive.openLazyBox<int>('b');
    await box.putAll({for (var i = 0; i < 100; i++) i: i});
    // The delete is called before the clear has finished.
    await Future.wait([box.clear(), box.deleteAll(box.keys)]);
    expect(box.length, 0);

    await box.compact();
    final now = file.lengthSync();
    await hive.close();

    // Opening again does not count them either.
    hive = HiveImpl()..init(dir.path);
    box = await hive.openLazyBox<int>('b');
    await box.compact();
    final later = file.lengthSync();
    await hive.close();

    expect([now, later], [0, 0]);
  });
}
