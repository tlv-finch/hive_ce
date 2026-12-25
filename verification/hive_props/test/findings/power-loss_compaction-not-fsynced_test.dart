// D3: compact() replaces the box file with a new one it never fsyncs, so a
// power loss after it can lose records that flush() made safe before it.
@Tags(['finding'])
library;

import 'dart:typed_data';

import 'package:hive_props/disk.dart';
import 'package:hive_props/harness.dart';
import 'package:test/test.dart';

/// b.hive after a power loss that kept the rename. Of the current file only
/// what an fsync covered is on disk; [landed] says which later bytes made it,
/// the rest read as zeros (blocks allocated, data not written yet), or are
/// missing when [sizeLost].
Uint8List afterPowerLoss(Disk disk,
    {bool Function(int offset)? landed, bool sizeLost = false}) {
  final all = disk.imageAt(disk.journal.length)['b.hive']!;
  var stable = 0; // bytes of the current file covered by an fsync
  final sizes = <String, int>{}, synced = <String, int>{};
  for (final op in disk.journal) {
    switch (op) {
      case CreateOp():
        if (op.truncate) sizes[op.path] = synced[op.path] = 0;
      case WriteOp():
        sizes[op.path] = op.position + op.bytes.length;
      case FlushOp():
        synced[op.path] = sizes[op.path] ?? 0;
      case RenameOp():
        sizes[op.to] = sizes.remove(op.path) ?? 0;
        synced[op.to] = synced.remove(op.path) ?? 0;
      case TruncateOp() || DeleteOp():
    }
  }
  stable = synced['b.hive'] ?? 0;
  if (sizeLost) return Uint8List.sublistView(all, 0, stable);
  return Uint8List.fromList([
    for (var i = 0; i < all.length; i++)
      i < stable || (landed?.call(i) ?? false) ? all[i] : 0
  ]);
}

void main() {
  /// 1000 records and one overwrite, all flushed; then compact(), then
  /// [after]. Returns how many of the 1000 survive the power loss.
  Future<int> survivors(
      {bool flushAfter = false,
      bool Function(int offset)? landed,
      bool sizeLost = false}) async {
    final disk = Disk.temp();
    try {
      await disk.run(() async {
        final (hive, box) = await openBox(disk.root.path, const BoxConfig());
        await box.putAll({for (var i = 0; i < 1000; i++) i: 'record $i'});
        await box.put(0, 'record 0'); // one dead record, so compact() runs
        await box.flush();
        await box.compact();
        if (flushAfter) await box.flush();
        // The machine loses power here; closing is not part of the story.
        await hive.close();
      });
      final dir = Disk.materialize(
          {'b.hive': afterPowerLoss(disk, landed: landed, sizeLost: sizeLost)});
      try {
        final (hive, box) = await openBox(dir.path, const BoxConfig());
        final n = box.length;
        await hive.close();
        return n;
      } finally {
        dir.deleteSync(recursive: true);
      }
    } finally {
      disk.dispose();
    }
  }

  test('flushed records survive a compaction, no data written back', () async {
    expect(await survivors(), 1000);
  });

  test('the same, the new file still at length 0', () async {
    expect(await survivors(sizeLost: true), 1000);
  });

  test('the same, one 4 KiB page not written back', () async {
    expect(await survivors(landed: (i) => i ~/ 4096 != 1), 1000);
  });

  // Passes today: a flush() after the compaction does protect the box.
  test('control: flush() again after compact()', () async {
    expect(await survivors(flushAfter: true), 1000);
  });
}
