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

  test('clear then close: clear completes', () async {
    final (_, box) = await open();
    await box.put(0, 'x');
    final cleared = box.clear();
    final closed = box.close();
    Object? error;
    await cleared.then((_) {}, onError: (Object e) {
      error = e;
    });
    await closed;
    expect(error, isNull);
  });

  test('a failing put then close: the put reports its own error', () async {
    final (_, box) = await open();
    final put = box.put(0, Object()); // no adapter
    final closed = box.close();
    Object? error;
    await put.catchError((Object e) {
      error = e;
    });
    await closed;
    expect(error, isA<HiveError>());
  });
}
