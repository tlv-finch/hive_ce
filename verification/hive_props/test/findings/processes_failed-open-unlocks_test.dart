// Being refused a box that another process holds must not remove that
// process's lock: the next try gets in, and the two overwrite each other.
// Fixed upstream by 2.26.4.
@Tags(['finding'])
library;

import 'dart:io';

import 'package:hive_ce/src/hive_impl.dart';
import 'package:hive_ce/src/util/logger.dart';
import 'package:test/test.dart';

import 'processes_other.dart';

void main() {
  test('a box held by another process stays locked after a failed open',
      () async {
    Logger.level = LoggerLevel.error;
    final dir = Directory.systemTemp.createTempSync('hive_lock_');
    addTearDown(() => dir.deleteSync(recursive: true));
    final other = await Other.start(dir.path);
    addTearDown(other.kill);
    await other('open');
    await other('put first 1');

    Future<Object?> attempt() async {
      try {
        final box = await (HiveImpl()..init(dir.path)).openBox<dynamic>('b');
        await box.put('mine', 'x' * 20);
        return 'opened';
      } on FileSystemException catch (_) {
        return 'refused';
      }
    }

    expect(await attempt(), 'refused');
    await Future<void>.delayed(const Duration(milliseconds: 200));
    final lockThere = File('${dir.path}/b.lock').existsSync();
    final second = await attempt();
    expect((lockThere, second), (true, 'refused'));
  });
}
