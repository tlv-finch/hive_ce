// D3 (and D1): compaction leaves out a key that is being overwritten, so
// until the new value is on disk a crash loses the old one as well.
@Tags(['finding'])
library;

import 'package:hive_ce/hive_ce.dart';
import 'package:hive_props/disk.dart';
import 'package:hive_props/harness.dart';
import 'package:test/test.dart';

void main() {
  Future<void> check({required bool flushToo}) async {
    final disk = Disk.temp();
    addTearDown(disk.dispose);
    await disk.run(() async {
      final (hive, b) = await openBox(disk.root.path, const BoxConfig());
      final box = b as Box<dynamic>;
      await box.put('note', 'old');
      await box.put('other', 1);
      await box.put('other', 2); // one dead record, so compact() runs
      await box.flush();
      final compacting = box.compact();
      final flushing = flushToo ? box.flush() : Future<void>.value();
      final writing = box.put('note', 'new'); // while it compacts
      await Future.wait([compacting, flushing, writing]);
      await hive.close();
    });

    // The crash: right after the compacted file replaced the box file, before
    // the write of 'new'. Every byte before that is taken as safely on disk.
    // With [flushToo], after the flush() that followed the compaction.
    var at = disk.journal.indexWhere((op) => op is RenameOp) + 1;
    if (flushToo) at = disk.journal.indexWhere((op) => op is FlushOp, at) + 1;
    final dir = Disk.materialize(disk.imageAt(at));
    addTearDown(() => dir.deleteSync(recursive: true));
    final (hive, box) = await openBox(dir.path, const BoxConfig());
    final got = await contents(box);
    await hive.close();
    expect(got['note'], anyOf('old', 'new'), reason: 'the box has $got');
  }

  test('a flushed value survives a crash while put replaces it',
      () => check(flushToo: false));
  test('the same, with a completed flush() after the compaction',
      () => check(flushToo: true));
}
