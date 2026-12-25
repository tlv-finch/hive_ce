// F2: once the compacted file is in place, failing to reopen it (EMFILE, too
// many open files) leaves the box on closed files: every later write fails, and
// so does close, which then keeps the lock file.
@Tags(['finding'])
library;

import 'dart:io';

import 'package:hive_ce/hive_ce.dart';
import 'package:hive_props/disk.dart';
import 'package:hive_props/harness.dart';
import 'package:test/test.dart';

void main() {
  test('a box survives a failed reopen at the end of compaction', () async {
    final disk = Disk.temp();
    addTearDown(disk.dispose);
    await disk.run(() async {
      final (hive, box) = await openBox(disk.root.path, const BoxConfig());
      await box.put('a', 1);
      await box.put('a', 2);
      disk.fault =
          (call, path, _) => call == IoCall.open && path == 'b.hive' ? 0 : null;
      await expectLater(box.compact(), throwsA(isA<FileSystemException>()));
      disk.fault = null; // descriptors are available again
      Object? put, close;
      try {
        await box.put('b', 3);
      } catch (e) {
        put = e;
      }
      try {
        await hive.close();
      } catch (e) {
        close = e;
      }
      expect([put, close], [null, null]);
    });
  });
}
