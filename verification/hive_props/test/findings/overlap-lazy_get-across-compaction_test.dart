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

  // get() looks its frame up when called, but reads the file when its turn
  // comes. Here the put replaces the frame and the compaction then moves
  // everything, so the read uses an offset from the old file.
  test('O3 a lazy get queued behind a put and a compaction reads its own key',
      () async {
    final box = await hive.openLazyBox<String>('b');
    await box.put('a', 'old a');
    await box.put('b', 'val b');
    await box.put('c', 'val c');
    await box.put('c', 'new c'); // something to compact

    final put = box.put('a', 'new a');
    final compact = box.compact();
    final read = box.get('a');
    await put;
    await compact;
    expect(await read, anyOf('old a', 'new a'));
  });

  test('O3 the same with the default automatic compaction', () async {
    final box = await hive.openLazyBox<String>('b');
    await box.put('a', 'old a');
    await box.put('b', 'val b');
    for (var i = 0; i < 61; i++) {
      await box.put('c', 'val c'); // 60 deleted entries: one short
    }
    final stored = box.watch(key: 'c').first;
    final first = box.put('c', 'new c'); // this one starts the compaction
    final second = box.put('a', 'new a');
    await stored; // the compaction is now queued, behind the second put
    final read = box.get('a');
    await Future.wait([first, second]);
    expect(await read, anyOf('old a', 'new a'));
  });
}
