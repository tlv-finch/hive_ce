// K3: a box still holding its files when a backup is put in their place (its
// close queued behind a compaction, or the box left open) later renames its
// own compacted copy over the restored file. Nothing reports it.
@Tags(['finding'])
library;

import 'dart:async';
import 'dart:io';

import 'package:hive_ce/src/hive_impl.dart';
import 'package:test/test.dart';

void main() {
  late Directory dir;
  late File file, staged;
  setUp(() async {
    dir = Directory.systemTemp.createTempSync('swap_f_');
    file = File('${dir.path}/b.hive');
    // The backup to restore.
    final other = Directory('${dir.path}/other')..createSync();
    final hive = HiveImpl()..init(other.path);
    final box = await hive.openBox<dynamic>('b');
    await box.put('from', 'backup');
    await hive.close();
    staged = File('${other.path}/b.hive');
  });
  tearDown(() => dir.deleteSync(recursive: true));

  /// Deletes the box file and moves the backup in, as an app's restore might.
  void restore() {
    file.deleteSync();
    staged.renameSync(file.path);
  }

  /// What the restored box holds, long values cut short.
  Future<Map<dynamic, dynamic>> reopened() async {
    final hive = HiveImpl()..init(dir.path);
    final box = await hive.openBox<dynamic>('b');
    final got = {
      for (final k in box.keys.take(3)) k: '${box.get(k)}'.split('ooo').first,
    };
    await hive.close();
    return got;
  }

  test('close timed out behind a long compaction, then files replaced',
      () async {
    final hive = HiveImpl()..init(dir.path);
    final box = await hive.openLazyBox<dynamic>('b');
    for (var i = 0; i < 40; i++) {
      await box.put('k$i', 'o' * (1 << 20));
    }
    await box.put('from', 'old');
    await box.put('from', 'old data');
    final compacting = box.compact();
    final closing = hive.close();
    // An app might do Hive.close().timeout(5 s), then go on. The compaction is under
    // way once its output file is there.
    while (!File('${dir.path}/b.hivec').existsSync()) {
      await Future<void>.delayed(Duration.zero);
    }
    restore();
    // It may fail, but must leave the new file alone.
    await compacting.catchError((_) {});
    await closing;
    expect(await reopened(), {'from': 'backup'});
  });

  test('files replaced under a box that is still open', () async {
    final hive = HiveImpl()..init(dir.path);
    final box = await hive.openBox<dynamic>('b');
    await box.put('from', 'old data');
    restore();
    for (var i = 0; i < 70; i++) {
      await box.put('n', i); // the default strategy compacts after 60
    }
    await hive.close();
    expect(await reopened(), {'from': 'backup'});
  });
}
