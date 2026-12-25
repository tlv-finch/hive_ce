// D1/D2: a completed write is lost when the process dies between a
// compaction and an overwrite of that key made while compaction was running.
@Tags(['finding'])
library;

import 'dart:io';

import 'package:hive_ce/src/hive_impl.dart';
import 'package:hive_props/disk.dart';
import 'package:test/test.dart';

void main() {
  test('overwriting a key during compaction keeps its old value until the '
      'new one is on disk', () async {
    final dir = Directory.systemTemp.createTempSync('hive_f_');
    addTearDown(() => dir.deleteSync(recursive: true));
    final hive = HiveImpl()..init(dir.path);
    final box = await hive.openBox<dynamic>('b',
        compactionStrategy: (_, __) => false);
    await box.put('balance', 100); // completed
    await box.put('x', 1);
    await box.put('x', 2); // one stale record, so compact() has work

    // The value is large only to make the gap between the rename and the
    // write easy to photograph; the gap is there for any value.
    final file = File('${dir.path}/b.hive');
    final before = file.lengthSync();
    final compacting = box.compact();
    final writing = box.put('balance', 'n' * (64 << 20));

    // The first moment the compacted file is in place is what a kill leaves.
    List<int>? image;
    while (image == null) {
      if (file.lengthSync() < before) image = file.readAsBytesSync();
      await Future<void>.delayed(Duration.zero);
    }
    await Future.wait([compacting, writing]);
    await hive.close();

    final crash = Directory('${dir.path}/crash')..createSync();
    File('${crash.path}/b.hive').writeAsBytesSync(image);
    final hive2 = HiveImpl()..init(crash.path);
    final after = await hive2.openBox<dynamic>('b');
    addTearDown(hive2.close);
    expect(after.get('x'), 2);
    expect(after.get('balance'), isNotNull,
        reason: 'neither the old value nor the new one survived');
  });

  test('the same with automatic compaction and two independent writers',
      () async {
    final disk = Disk.temp();
    addTearDown(disk.dispose);
    await disk.run(() async {
      final hive = HiveImpl()..init(disk.root.path);
      final box = await hive.openBox<dynamic>('b'); // default compaction
      await box.put('balance', 100);
      Future<void> writer(String key) async {
        for (var i = 0; i < 100; i++) {
          await box.put(key, i);
        }
      }

      await Future.wait([writer('x'), writer('balance')]);
      await hive.close();
    });
    final lost = <String>[];
    var ready = false;
    for (var at = 1; at <= disk.journal.length; at++) {
      if (disk.journal[at - 1] is FlushOp) continue;
      final dir = Disk.materialize(disk.imageAt(at));
      final hive = HiveImpl()..init(dir.path);
      final box = await hive.openBox<dynamic>('b');
      final has = box.containsKey('balance');
      await hive.close();
      dir.deleteSync(recursive: true);
      ready |= has;
      if (ready && !has) lost.add('${disk.journal[at - 1]}');
    }
    expect(lost, isEmpty, reason: 'a kill after these left no balance at all');
  });

  test('the same without a crash, when the overwrite fails (disk full)',
      () async {
    final disk = Disk.temp();
    addTearDown(disk.dispose);
    await disk.run(() async {
      final hive = HiveImpl()..init(disk.root.path);
      final box = await hive.openBox<dynamic>('b',
          compactionStrategy: (_, __) => false);
      await box.put('x', 1);
      await box.put('x', 2);
      await box.put('balance', 100);
      var compacted = false;
      disk.fault = (call, path, length) {
        compacted |= call == IoCall.rename;
        return compacted && call == IoCall.write && path == 'b.hive' ? 0 : null;
      };
      final compacting = box.compact();
      await expectLater(box.put('balance', 200),
          throwsA(isA<FileSystemException>()));
      await compacting;
      disk.fault = null;
      expect(box.get('balance'), 100);
      await hive.close();
      final after = await hive.openBox<dynamic>('b');
      expect(after.toMap(), {'balance': 100, 'x': 2});
      await hive.close();
    });
  });
}
