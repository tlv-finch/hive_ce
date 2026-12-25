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

  test('a delete that completed survives a kill, also when repeated', () async {
    final (hive, box) = await open();
    await box.put(0, 'x');
    // Keeps the disk busy, as any queue of writes would.
    final big = box.put(1, 'y' * 20000000);
    final first = box.delete(0);
    await box.delete(0); // completed, so key 0 must be gone from disk
    // What a kill at this instant leaves.
    final bytes = File('${dir.path}/b.hive').readAsBytesSync();
    await big;
    await first;
    await hive.close();
    File('${dir.path}/b.hive').writeAsBytesSync(bytes);
    final (hive2, box2) = await open();
    final keys = box2.keys.toList();
    await hive2.close();
    expect(keys, isNot(contains(0)));
  });
}
