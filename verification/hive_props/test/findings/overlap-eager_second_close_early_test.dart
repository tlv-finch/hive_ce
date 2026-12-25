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

  test('once close() completes the box is closed, also when called twice',
      () async {
    final (hive, box) = await open();
    final puts = [for (var i = 0; i < 200; i++) box.put(i, 'v$i')];
    final first = box.close();
    await box.close();
    final (hive2, box2) = await open();
    final seen = box2.length;
    await box2.put(1000, 'after');
    await Future.wait(puts);
    Object? error;
    try {
      await first;
      await hive2.close();
    } catch (e) {
      error = e; // whichever deletes the lock file second
    }
    final (hive3, box3) = await open();
    final reopened = box3.keys.toSet();
    await hive3.close();
    printOnFailure('seen $seen, reopened ${reopened.length} keys, '
        '1000 kept: ${reopened.contains(1000)}, error $error');
    expect(seen, 200, reason: 'seen by the box opened after close()');
    expect(error, isNull);
    expect(reopened, {for (var i = 0; i < 200; i++) i, 1000});
  });
}
