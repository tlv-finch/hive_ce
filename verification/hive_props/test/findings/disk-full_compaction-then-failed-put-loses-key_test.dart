// F1/F2: compaction leaves out the stored record of a key whose overwrite is
// still queued. When that overwrite then fails, the old value is back in memory
// but nowhere on disk, with an offset into the old file; the next compaction
// copies whatever bytes are there.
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
  Future<void> check({required bool compactAgain}) async {
    final disk = Disk.temp();
    addTearDown(disk.dispose);
    await disk.run(() async {
      var (hive, box) = await openBox(disk.root.path, const BoxConfig());
      await box.put('a', 'old');
      await box.put('b', 1);
      await box.put('b', 2);
      failNextWrite(disk, 0);
      final compacting = box.compact();
      final writing =
          expectLater(box.put('a', 'new'), throwsA(isA<FileSystemException>()));
      await compacting;
      await writing;
      expect(await contents(box), {'a': 'old', 'b': 2});
      await box.put('b', 3);
      if (compactAgain) await box.compact();
      await hive.close();
      (hive, box) = await openBox(disk.root.path, const BoxConfig());
      final got = await contents(box);
      await hive.close();
      expect(got, {'a': 'old', 'b': 3});
    });
  }

  test('a failed put keeps the old value on disk',
      () => check(compactAgain: false));
  test('and the next compaction does not damage the file',
      () => check(compactAgain: true));
}
