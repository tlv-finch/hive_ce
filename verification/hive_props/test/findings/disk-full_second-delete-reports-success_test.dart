// F1/O2: delete sees that an unfinished delete already took the key and returns
// at once. If the first one fails the key is back, though the second succeeded.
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
  test('a delete that succeeded leaves the key deleted', () async {
    final disk = Disk.temp();
    addTearDown(disk.dispose);
    await disk.run(() async {
      final (hive, box) = await openBox(disk.root.path, const BoxConfig());
      await box.put('a', 1);
      failNextWrite(disk, 0);
      final first =
          expectLater(box.delete('a'), throwsA(isA<FileSystemException>()));
      final succeeded =
          await box.delete('a').then((_) => true, onError: (_) => false);
      await first;
      final got = await contents(box);
      await hive.close();
      if (succeeded) expect(got, isEmpty);
    });
  });
}
