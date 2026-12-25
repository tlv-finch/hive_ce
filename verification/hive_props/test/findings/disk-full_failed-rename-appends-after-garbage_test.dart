// F1/F2: after a failed rename, compact reopens the box file and takes its
// length as the write position. If a failed write had left a torn record at the
// end, every later write lands behind it and recovery cuts them all off.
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
  test('writes after a failed write and a failed compaction survive', () async {
    final disk = Disk.temp();
    addTearDown(disk.dispose);
    await disk.run(() async {
      var (hive, box) = await openBox(disk.root.path, const BoxConfig());
      await box.put('a', 1);
      await box.put('a', 2);
      failNextWrite(disk, 10);
      await expectLater(box.put('b', 1), throwsA(isA<FileSystemException>()));
      disk.fault = (call, _, __) => call == IoCall.rename ? 0 : null;
      await expectLater(box.compact(), throwsA(isA<FileSystemException>()));
      disk.fault = null;

      await box.put('c', 3);
      await box.put('d', 4);
      await box.flush();
      await hive.close();
      (hive, box) = await openBox(disk.root.path, const BoxConfig());
      final got = await contents(box);
      await hive.close();
      expect(got, {'a': 2, 'c': 3, 'd': 4});
    });
  });
}
