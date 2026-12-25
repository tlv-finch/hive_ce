// O4: close() closes the change notifier before the writes in flight finish, so
// each lazy write (and any clear) reaches the disk and then throws
// "Cannot add new events after calling close".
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

  test('a lazy put in flight at close does not fail after being stored',
      () async {
    final box = await hive.openLazyBox<dynamic>('b');
    Object? error;
    final put = box.put('a', 1).catchError((Object e) => error = e);
    await box.close();
    await put;
    final after = await hive.openBox<dynamic>('b');
    final stored = after.get('a');
    await after.close();
    expect(stored, 1);
    expect(error, isNull, reason: 'the write is on disk, yet put threw');
  });

  test('a clear in flight at close does not fail after clearing', () async {
    final box = await hive.openBox<dynamic>('b');
    await box.put('a', 1);
    Object? error;
    final clear = box.clear().then<void>((_) {}, onError: (e) => error = e);
    await box.close();
    await clear;
    expect(File('${dir.path}/b.hive').lengthSync(), 0);
    expect(error, isNull, reason: 'the box was cleared, yet clear threw');
  });
}
