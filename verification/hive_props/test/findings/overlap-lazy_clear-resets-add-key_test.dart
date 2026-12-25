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

  // clear() resets the key counter when its disk work is done, although an
  // add() called after it has already taken a key.
  test('O2/M3 adds after an unawaited clear keep every value', () async {
    final box = await hive.openLazyBox<String>('b');
    final clear = box.clear();
    final first = box.add('first');
    await clear;
    final second = box.add('second');
    final keys = [await first, await second];
    expect(keys.toSet(), hasLength(2), reason: 'keys returned by add');
    expect([for (final k in box.keys) await box.get(k)], ['first', 'second']);
  });
}
