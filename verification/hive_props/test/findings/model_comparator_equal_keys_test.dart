// M1, M5: with a comparator that calls two different keys equal, overwriting
// one through the other leaves the skip list's old key beside the new frame's
// key, so the box names the entry two ways, and compact + reopen renames it.
@Tags(['finding'])
library;

import 'dart:io';

import 'package:hive_ce/src/hive_impl.dart';
import 'package:test/test.dart';

int ignoreCase(dynamic a, dynamic b) =>
    (a as String).toLowerCase().compareTo((b as String).toLowerCase());

void main() {
  late Directory dir;
  late HiveImpl hive;
  setUp(() {
    dir = Directory.systemTemp.createTempSync('hive_model_');
    hive = HiveImpl()..init(dir.path);
  });
  tearDown(() async {
    await hive.close();
    dir.deleteSync(recursive: true);
  });

  test('keys, keyAt and toMap agree', () async {
    final box = await hive.openBox<int>('b', keyComparator: ignoreCase);
    await box.put('A', 1);
    await box.put('a', 2);
    expect(box.length, 1);
    expect(box.keyAt(0), box.keys.single);
    expect(box.toMap().keys.single, box.keys.single);
  });

  test('compact and reopen do not change the keys', () async {
    var box = await hive.openBox<int>('b', keyComparator: ignoreCase);
    await box.put('A', 1);
    await box.put('a', 2);
    final before = box.keys.toList();
    await box.compact();
    await box.close();
    box = await hive.openBox<int>('b', keyComparator: ignoreCase);
    expect(box.keys.toList(), before);
  });
}
