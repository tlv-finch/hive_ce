// D3/F1: flush() forgets that an earlier fsync failed. On Linux a failed fsync
// reports the error once and marks the unwritten pages clean, so the next
// fsync succeeds without writing them. Hive's next flush() then completes,
// although records before it, and so everything after them, are not on disk.
@Tags(['finding'])
library;

import 'dart:io';
import 'dart:typed_data';

import 'package:hive_ce/hive_ce.dart';
import 'package:hive_props/disk.dart';
import 'package:hive_props/harness.dart';
import 'package:test/test.dart';

/// b.hive after a power loss following a completed flush. What was written to
/// that file but not yet synced when the fsync failed ([failedAt] operations
/// in) never reached the disk, unless it was written again later.
Uint8List afterPowerLoss(Disk disk, int failedAt) {
  final onDisk = <int, bool>{}; // offset in b.hive: safe?
  for (final (i, op) in disk.journal.indexed) {
    if (op is RenameOp && op.to == 'b.hive') onDisk.clear();
    if (op is WriteOp && op.path == 'b.hive') {
      for (var o = 0; o < op.bytes.length; o++) {
        onDisk[op.position + o] = i >= failedAt;
      }
    }
    if (op is FlushOp && op.path == 'b.hive' && i < failedAt) {
      onDisk.updateAll((_, __) => true);
    }
  }
  final all = disk.imageAt(disk.journal.length)['b.hive']!;
  return Uint8List.fromList(
      [for (var i = 0; i < all.length; i++) onDisk[i] == false ? 0 : all[i]]);
}

void main() {
  Future<Map<Object, Object?>> survivors({required bool fail}) async {
    final disk = Disk.temp();
    addTearDown(disk.dispose);
    var failedAt = 0;
    final want = {'a': 1, 'b': 2, 'c': 3};
    await disk.run(() async {
      final (hive, box) = await openBox(disk.root.path, const BoxConfig());
      await box.put('a', 1);
      await box.flush();
      await box.put('b', 2);
      if (fail) {
        disk.fault = (call, path, _) {
          if (call != IoCall.flush || path != 'b.hive') return null;
          disk.fault = null;
          failedAt = disk.journal.length;
          return 0;
        };
        await expectLater(box.flush(), throwsA(isA<FileSystemException>()));
      }
      await box.put('c', 3);
      try {
        await box.flush();
      } on FileSystemException {
        // Refusing to vouch for the file would be correct too.
        want
          ..remove('b')
          ..remove('c');
      }
      await hive.close();
    });
    final dir = Disk.materialize({'b.hive': afterPowerLoss(disk, failedAt)});
    addTearDown(() => dir.deleteSync(recursive: true));
    final (hive, box) = await openBox(dir.path, const BoxConfig());
    final got = await contents(box);
    await hive.close();
    return {
      for (final k in want.keys) k: got[k],
    };
  }

  test('control: no failure, everything flushed survives', () async {
    expect(await survivors(fail: false), {'a': 1, 'b': 2, 'c': 3});
  });

  test('a flush() that completes covers what a failed flush() did not',
      () async {
    expect(await survivors(fail: true), {'a': 1, 'b': 2, 'c': 3});
  });
}
