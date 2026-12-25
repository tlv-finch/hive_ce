// Opening looks at, and cleans up, the box's files before it takes the lock.
@Tags(['finding'])
library;

import 'dart:convert';
import 'dart:io';

import 'package:hive_ce/hive_ce.dart';
import 'package:hive_ce/src/backend/storage_backend.dart';
import 'package:hive_ce/src/box/box_impl.dart';
import 'package:hive_ce/src/hive_impl.dart';
import 'package:hive_ce/src/util/logger.dart';
import 'package:test/test.dart';

import 'processes_other.dart';

void main() {
  late Directory dir;
  late Other other;
  setUp(() async {
    Logger.level = LoggerLevel.error;
    dir = Directory.systemTemp.createTempSync('hive_before_lock_');
    other = await Other.start(dir.path);
    addTearDown(() async {
      await other.kill();
      dir.deleteSync(recursive: true);
    });
  });

  /// What HiveImpl._openBox does, with [between] run between its two awaits.
  Future<Box<dynamic>> openWith(Future<void> Function() between) async {
    final hive = HiveImpl()..init(dir.path);
    final backend = await BackendManager.select()
        .open('b', dir.path, true, null, null, null);
    await between();
    final box = BoxImpl<dynamic>(hive, 'b', null, (_, __) => false, backend);
    await box.initialize();
    return box;
  }

  Future<List<dynamic>> keysOnDisk() async {
    final box = await (HiveImpl()..init(dir.path)).openBox<dynamic>('b');
    final keys = box.keys.toList();
    await box.close();
    return keys;
  }

  test('a write made just before the other process closed is not overwritten',
      () async {
    await other('open');
    final box = await openWith(() async {
      expect(await other('put theirs ${jsonEncode('x' * 20)}'), isNull);
      expect(await other('close'), isNull);
    });
    // The lock was free, so this box has the file to itself.
    expect(box.keys, ['theirs']);
    await box.put('mine', 1);
    await box.flush();
    await box.close();
    expect(await keysOnDisk(), ['mine', 'theirs']);
  });

  test('writes after the other process compacted and closed reach the box',
      () async {
    await other('open');
    await other('put a 1');
    await other('put a 2');
    final box = await openWith(() async {
      expect(await other('compact'), isNull);
      expect(await other('close'), isNull);
    });
    await box.put('mine', 1);
    await box.flush();
    await box.close();
    expect(await keysOnDisk(), ['a', 'mine']);
  });

  test('a refused open does not break a compaction in another process',
      () async {
    await other('open');
    await other('fill 3000 20000');
    await other('put k0 1');
    other.send('compact');
    final compacted = File('${dir.path}/b.hivec');
    while (!compacted.existsSync()) {}
    await expectLater((HiveImpl()..init(dir.path)).openBox<dynamic>('b'),
        throwsA(isA<FileSystemException>()));
    expect(await other.reply(), isNull);
  });
}
