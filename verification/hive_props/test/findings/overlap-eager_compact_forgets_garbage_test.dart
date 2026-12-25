@Tags(['finding'])
library;

import 'dart:async';
import 'dart:io';

import 'package:hive_ce/hive_ce.dart';
import 'package:hive_ce/src/hive_impl.dart';
import 'package:test/test.dart';

void main() {
  late Directory dir;
  setUp(() => dir = Directory.systemTemp.createTempSync('hive_oe_'));
  tearDown(() => dir.deleteSync(recursive: true));

  Future<(HiveImpl, Box<dynamic>)> open([CompactionStrategy? strategy]) async {
    final hive = HiveImpl()..init(dir.path);
    return (
      hive,
      await hive.openBox<dynamic>('b',
          compactionStrategy: strategy ?? (_, __) => false)
    );
  }

  Future<int> size() => File('${dir.path}/b.hive').length();

  test('compact works after writes that overlapped an earlier compact',
      () async {
    final (hive, box) = await open();
    await box.put(0, 'a');
    final live = await size();
    await box.put(0, 'b');
    await Future.wait([
      box.compact(),
      for (var i = 0; i < 100; i++) box.put(0, 'c'),
    ]);
    await box.compact();
    final after = await size();
    await hive.close();
    expect(after, live);
  });

  test('a compact that completed has compacted', () async {
    final (hive, box) = await open();
    await box.put(0, 'a');
    final live = await size();
    await box.put(0, 'b');
    final first = box.compact();
    await box.compact();
    final after = File('${dir.path}/b.hive').lengthSync();
    await first;
    await hive.close();
    expect(after, live);
  });
}
