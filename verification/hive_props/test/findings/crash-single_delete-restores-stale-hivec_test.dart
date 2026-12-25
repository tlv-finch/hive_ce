// D2/K4: deleteBoxFromDisk removes b.hive before b.hivec, so a kill between
// the two makes the next open "restore" what a crashed compaction left.
@Tags(['finding'])
library;

import 'package:hive_ce/src/hive_impl.dart';
import 'package:hive_props/disk.dart';
import 'package:test/test.dart';

void main() {
  test('a kill during deleteBoxFromDisk leaves the whole box or none of it',
      () async {
    // Two kills. First: compaction dies having copied record a, not b.
    final disk = Disk.temp();
    addTearDown(disk.dispose);
    await disk.run(() async {
      final hive = HiveImpl()..init(disk.root.path);
      final box = await hive.openBox<dynamic>('b');
      await box.putAll({'a': 1, 'b': 2, 'c': 3});
      await box.delete('c');
      await box.compact();
      await hive.close();
    });
    final copying = disk.journal
        .indexWhere((op) => op is WriteOp && op.path == 'b.hivec');
    final record = (disk.journal[copying] as WriteOp).bytes.length ~/ 2;
    final afterFirst =
        Disk.materialize(disk.imageAt(copying, tornBytes: record));

    // Second: the next run deletes the box without opening it, and dies.
    final next = Disk(afterFirst);
    addTearDown(next.dispose);
    disk.imageAt(copying, tornBytes: record).forEach((path, bytes) =>
        next.journal
          ..add(CreateOp(path, truncate: true))
          ..add(WriteOp(path, 0, bytes)));
    final start = next.journal.length;
    await next.run(() async {
      await (HiveImpl()..init(afterFirst.path)).deleteBoxFromDisk('b');
    });

    for (var at = start; at <= next.journal.length; at++) {
      final dir = Disk.materialize(next.imageAt(at));
      addTearDown(() => dir.deleteSync(recursive: true));
      final hive = HiveImpl()..init(dir.path);
      final got = (await hive.openBox<dynamic>('b')).toMap();
      await hive.close();
      expect(got, anyOf(isEmpty, {'a': 1, 'b': 2}),
          reason: 'killed after ${next.journal[at - 1]}');
    }
  });
}
