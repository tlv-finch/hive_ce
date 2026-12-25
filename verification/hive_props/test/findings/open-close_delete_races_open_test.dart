// K4/O5: deleteBoxFromDisk knows only registered boxes, so while one is opening
// it deletes the files from under it: the box opens on an unlinked file.
@Tags(['finding'])
library;

import 'dart:async';
import 'dart:io';

import 'package:hive_ce/hive_ce.dart';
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

  test('a box whose open overlapped a delete keeps its writes', () async {
    // The delete has to land while the open is reading the file, so try a few
    // moments; an open that fails instead is not what this test is about.
    for (var ms = 0; ms < 30; ms++) {
      final before = await hive.openLazyBox<dynamic>('b');
      await before.putAll({for (var i = 0; i < 4000; i++) i: 'x' * 5000});
      await before.close();

      final opening = hive.openLazyBox<dynamic>('b');
      final opened = opening.then<Object>((b) => b, onError: (Object e) => e);
      // The lock file appears just before the box file is read.
      while (!File('${dir.path}/b.lock').existsSync()) {
        await Future<void>.delayed(Duration.zero);
      }
      await Future<void>.delayed(Duration(milliseconds: ms));
      await hive.deleteBoxFromDisk('b');
      final box = await opened;
      if (box is! LazyBox || !box.isOpen) continue;
      await box.put('new', 1);
      await box.flush();
      try {
        await box.close();
      } on FileSystemException {
        // the lock file is gone
      }
      final after = await (HiveImpl()..init(dir.path)).openBox<dynamic>('b');
      final stored = after.get('new');
      await after.deleteFromDisk();
      expect(stored, 1,
          reason: 'put and flush completed after the delete (at $ms ms)');
    }
  });

  test('an open right after a delete works', () async {
    final box = await hive.openBox<dynamic>('b');
    final deleting = box.deleteFromDisk();
    while (hive.isBoxOpen('b')) {
      await Future<void>.value();
    }
    Object? error;
    try {
      await hive.openBox<dynamic>('b');
    } catch (e) {
      error = e;
    }
    await deleting;
    expect(error, isNull);
  });
}
