@Tags(['finding'])
library;

import 'dart:io';

import 'package:hive_ce/src/hive_impl.dart';
import 'package:test/test.dart';

/// deleteBoxFromDisk asks File.exists() first, and that answers false for any
/// failed stat, not only for a missing file. With the directory unreadable for
/// a while, the delete completes normally and the box is still there later.
void main() {
  test('deleteBoxFromDisk throws or deletes', () async {
    final root = Directory.systemTemp.createTempSync('hive_unseen_');
    final dir = '${root.path}/h';
    void chmod(String mode) => Process.runSync('chmod', [mode, dir]);
    addTearDown(() {
      chmod('755');
      root.deleteSync(recursive: true);
    });
    final hive = HiveImpl()..init(dir);
    final box = await hive.openBox<dynamic>('b');
    await box.put('k', 'secret');
    await box.close();

    chmod('000');
    Object? error;
    try {
      await hive.deleteBoxFromDisk('b');
    } catch (e) {
      error = e;
    }
    chmod('755');

    final again = await hive.openBox<dynamic>('b');
    final left = again.toMap();
    await again.close();
    if (error == null) {
      expect(left, isEmpty, reason: 'the delete reported success');
    }
  }, testOn: 'mac-os || linux');
}
