// K3: open() takes a .hivec with no .hive beside it for the finished box, but
// compaction never leaves that state: rename replaces .hive in one step. It
// arises only when .hive was removed (a restore, a cleanup) after a compaction
// was killed, and then the .hivec is a fragment of the data being replaced.
@Skip('Not fixed: a lone .hivec file is what a crash during a compaction leaves on some systems, so it has to be used.')
@Tags(['finding'])
library;

import 'dart:io';

import 'package:hive_ce/src/hive_impl.dart';
import 'package:hive_props/disk.dart';
import 'package:test/test.dart';

void main() {
  test('a restore that has no such box opens it empty', () async {
    // A compaction killed half-way through writing b.hivec.
    final disk = Disk.temp();
    addTearDown(disk.dispose);
    await disk.run(() async {
      final hive = HiveImpl()..init(disk.root.path);
      final box = await hive.openBox<dynamic>('b');
      await box.putAll({'a': 'old', 'b': 'old', 'c': 'old'});
      await box.delete('c');
      await box.compact();
      await hive.close();
    });
    final copying = disk.journal
        .indexWhere((op) => op is WriteOp && op.path == 'b.hivec');
    final half = (disk.journal[copying] as WriteOp).bytes.length ~/ 2;
    final dir = Disk.materialize(disk.imageAt(copying, tornBytes: half));
    addTearDown(() => dir.deleteSync(recursive: true));

    // An app's restore: delete *.hive and *.lock, move the
    // backup's files in. This backup is older than box b.
    for (final f in dir.listSync().whereType<File>()) {
      if (f.path.endsWith('.hive') || f.path.endsWith('.lock')) f.deleteSync();
    }

    final hive = HiveImpl()..init(dir.path);
    final box = await hive.openBox<dynamic>('b');
    final got = box.toMap();
    await hive.close();
    expect(got, isEmpty);
  });
}
