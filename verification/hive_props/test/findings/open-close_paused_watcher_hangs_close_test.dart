// O4/O5: close() awaits the notifier's StreamController.close(), which does not
// complete while a watch() subscription is paused.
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

  test('close completes while a watcher is paused', () async {
    final box = await hive.openBox<dynamic>('b');
    final watcher = box.watch().listen((_) {})..pause();
    addTearDown(watcher.cancel);
    var closed = false;
    await box
        .close()
        .then((_) => closed = true)
        .timeout(const Duration(seconds: 2), onTimeout: () => false);
    expect(closed, isTrue, reason: 'close() still pending after 2 s');
  });

  test('a box can be closed from inside an await-for over watch()', () async {
    final box = await hive.openBox<dynamic>('b');
    var closed = false;
    final loop = () async {
      await for (final _ in box.watch()) {
        await box.close();
        closed = true;
      }
    }();
    await box.put('a', 1);
    await loop.timeout(const Duration(seconds: 2), onTimeout: () {});
    expect(closed, isTrue, reason: 'close() still pending after 2 s');
  });
}
