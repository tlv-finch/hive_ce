// deleteBoxFromDisk must not delete a box that another process has open: that
// process goes on writing, successfully, to files that no longer exist.
@Tags(['finding'])
library;

import 'dart:io';

import 'package:hive_ce/src/hive_impl.dart';
import 'package:hive_ce/src/util/logger.dart';
import 'package:test/test.dart';

import 'processes_other.dart';

void main() {
  test('writes completed after another process deletes the box survive',
      () async {
    Logger.level = LoggerLevel.error;
    final dir = Directory.systemTemp.createTempSync('hive_delete_');
    final other = await Other.start(dir.path);
    addTearDown(() async {
      await other.kill();
      dir.deleteSync(recursive: true);
    });
    await other('open');
    await other('put before 1');
    try {
      await (HiveImpl()..init(dir.path)).deleteBoxFromDisk('b');
    } on FileSystemException catch (_) {
      // Refusing would be right.
    }
    final error = await other('put after 2') ?? await other('flush');
    await other.kill();
    final box = await (HiveImpl()..init(dir.path)).openBox<dynamic>('b');
    final keys = box.keys.toList();
    await box.close();
    expect(error == null && !keys.contains('after'), isFalse,
        reason: 'put reported success, but the box holds $keys');
  });
}
