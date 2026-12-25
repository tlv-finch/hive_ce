// F2: a compaction that runs out of space leaves its half-written .hivec, so the
// box itself keeps the disk full until the app restarts.
@Tags(['finding'])
library;

import 'dart:io';

import 'package:hive_ce/hive_ce.dart';
import 'package:hive_props/disk.dart';
import 'package:hive_props/harness.dart';
import 'package:test/test.dart';

void main() {
  test('a failed compaction gives back the space it took', () async {
    final disk = Disk.temp();
    addTearDown(disk.dispose);
    await disk.run(() async {
      final (hive, box) = await openBox(disk.root.path, const BoxConfig());
      await box.put('a', 'x' * 1000);
      await box.put('a', 'y' * 1000);
      disk.fault = (call, path, _) =>
          call == IoCall.write && path == 'b.hivec' ? 900 : null;
      await expectLater(box.compact(), throwsA(isA<FileSystemException>()));
      disk.fault = null;
      final left = File('${disk.root.path}/b.hivec').existsSync();
      await hive.close();
      expect(left, isFalse, reason: 'b.hivec still holds 900 bytes');
    });
  });
}
