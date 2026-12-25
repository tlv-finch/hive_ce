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

  test('close completes while a watch() subscription is paused', () async {
    final (hive, box) = await open();
    final sub = box.watch().listen((_) {})..pause();
    await box.put(0, 'x');
    var hung = false;
    final closing = box.close();
    await closing.timeout(const Duration(seconds: 3), onTimeout: () {
      hung = true;
    });
    final stillRegistered = hive.isBoxOpen('b');
    final reopened = await hive.openBox<dynamic>('b');
    final usable = reopened.isOpen;
    await sub.cancel();
    await closing;
    await hive.close();
    expect(hung, isFalse, reason: 'close() never completed');
    expect(stillRegistered, isFalse);
    expect(usable, isTrue, reason: 'openBox returned the closed box');
  });
}
