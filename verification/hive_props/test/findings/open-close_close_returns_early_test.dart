// O4: a second close(), or Hive.close(), completes while the first close still
// has writes to finish and the files open.
@Tags(['finding'])
library;

import 'dart:async';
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

  for (final how in ['box.close', 'Hive.close']) {
    test('$how waits for a close already running', () async {
      final box = await hive.openBox<dynamic>('b');
      final writes = [
        for (var i = 0; i < 20; i++) box.put('k$i', 'x' * 100000),
      ];
      var closed = false;
      final first = box.close().then((_) => closed = true);
      while (hive.isBoxOpen('b')) {
        await Future<void>.value();
      }
      await (how == 'box.close' ? box.close() : hive.close());
      final closedThen = closed;
      await Future.wait(writes);
      await first;
      expect(closedThen, isTrue, reason: 'files were still being written');
    });
  }
}
