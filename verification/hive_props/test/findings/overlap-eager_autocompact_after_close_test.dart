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

  test('put then close: the put, which is on disk, does not report failure',
      () async {
    // The default strategy: compacts once 61 records are dead.
    final hive = HiveImpl()..init(dir.path);
    final box = await hive.openBox<dynamic>('b');
    for (var i = 0; i < 61; i++) {
      await box.put(0, i);
    }
    final put = box.put(0, 'last');
    final closed = box.close();
    Object? error;
    await put.catchError((Object e) {
      error = e;
    });
    await closed;
    final (hive2, box2) = await open();
    final stored = box2.get(0);
    await hive2.close();
    expect(stored, 'last');
    expect(error, isNull);
  });
}
