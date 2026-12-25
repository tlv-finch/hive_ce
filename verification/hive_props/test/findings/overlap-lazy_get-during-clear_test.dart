@Tags(['finding'])
library;

import 'dart:io';

import 'package:hive_ce/hive_ce.dart';
import 'package:hive_ce/src/hive_impl.dart';
import 'package:test/test.dart';

void main() {
  late Directory dir;
  late HiveImpl hive;

  setUp(() {
    dir = Directory.systemTemp.createTempSync('hive_finding');
    hive = HiveImpl()..init(dir.path);
  });
  tearDown(() async {
    await hive.close();
    dir.deleteSync(recursive: true);
  });

  // clear() empties the file first and the key list after; a get() called in
  // between finds the key and then reads the emptied file.
  test('O3 a lazy get during clear gives the old value or null', () async {
    final box = await hive.openLazyBox<String>('b');
    await box.put('a', 'val a');
    final clear = box.clear();
    final read = box.get('a');
    await clear;
    expect(await read, anyOf('val a', isNull));
  });
}
