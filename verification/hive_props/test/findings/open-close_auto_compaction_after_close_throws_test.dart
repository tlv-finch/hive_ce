// O4: a put in flight at close is stored, then the automatic compaction it
// triggers finds the box closed and put throws.
@Tags(['finding'])
library;

import 'dart:io';

// ignore: implementation_imports
import 'package:hive_ce/src/hive_impl.dart';
import 'package:test/test.dart';

void main() {
  late Directory dir;
  late HiveImpl hive;
  setUp(() {
    dir = Directory.systemTemp.createTempSync('open_close_');
    hive = HiveImpl()..init(dir.path);
  });
  tearDown(() => dir.deleteSync(recursive: true));

  test('a put in flight at close does not fail because of compaction',
      () async {
    final box = await hive.openBox<dynamic>('b');
    // Past the default strategy's 60 dead entries once the last put lands.
    for (var i = 0; i < 61; i++) {
      await box.put('a', i);
    }
    Object? error;
    final put =
        box.put('a', 'last').then<void>((_) {}, onError: (e) => error = e);
    await box.close();
    await put;
    final after = await hive.openBox<dynamic>('b');
    final stored = after.get('a');
    await after.close();
    expect(stored, 'last');
    expect(error, isNull, reason: 'the write is on disk, yet put threw');
  });
}
