// F1: clear empties the keystore but not its pending transactions. Undoing a
// put made after clear restores the value from before it, in memory only.
@Tags(['finding'])
library;

import 'dart:io';

import 'package:hive_ce/hive_ce.dart';
import 'package:hive_props/disk.dart';
import 'package:hive_props/harness.dart';
import 'package:test/test.dart';

/// The next write to the box file puts [bytes] bytes down, then gets ENOSPC.
void failNextWrite(Disk disk, int bytes) {
  disk.fault = (call, path, length) {
    if (call != IoCall.write || path != 'b.hive') return null;
    disk.fault = null;
    return bytes;
  };
}

void main() {
  test('undoing a put does not bring back a cleared value', () async {
    final disk = Disk.temp();
    addTearDown(disk.dispose);
    await disk.run(() async {
      final (hive, box) = await openBox(disk.root.path, const BoxConfig());
      await box.put('a', 'old');
      failNextWrite(disk, 0);
      final clearing = box.clear();
      final writing =
          expectLater(box.put('a', 'new'), throwsA(isA<FileSystemException>()));
      await clearing;
      await writing;
      final got = await contents(box);
      await hive.close();
      expect(got, isEmpty, reason: 'clear succeeded and the put failed');
    });
  });
}
