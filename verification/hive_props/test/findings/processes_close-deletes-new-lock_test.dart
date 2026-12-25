// close() lets go of the lock and then deletes the lock file. A process that
// took the lock in between loses its lock file, and a third gets in.
@Tags(['finding'])
library;

import 'dart:io';

import 'package:hive_ce/src/hive_impl.dart';
import 'package:hive_ce/src/util/logger.dart';
import 'package:test/test.dart';

import 'processes_other.dart';

void main() {
  test('two processes never both hold a box while a third closes it', () async {
    Logger.level = LoggerLevel.error;
    // Pausing the closing process stands in for the scheduler doing so. It has
    // to land between two system calls, so try until it does.
    for (var i = 0; i < 300; i++) {
      final dir = Directory.systemTemp.createTempSync('hive_close_');
      final closing = await Other.start(dir.path);
      final third = await Other.start(dir.path);
      try {
        await closing('open');
        final lock = File('${dir.path}/b.lock');
        final probe = lock.openSync(mode: FileMode.append);
        closing.send('close');
        while (true) {
          try {
            probe.lockSync();
            break;
          } on FileSystemException catch (_) {}
        }
        closing.process.kill(ProcessSignal.sigstop);
        probe.closeSync();
        sleep(const Duration(milliseconds: 5));
        if (!lock.existsSync()) continue; // Paused too late.

        final box = await (HiveImpl()..init(dir.path)).openBox<dynamic>('b');
        closing.process.kill(ProcessSignal.sigcont);
        await closing.reply();
        await box.put('mine', 1);
        // This box is open, so the third process must be refused.
        final refused = await third('open');
        printOnFailure('hit on try $i');
        expect(refused, contains('lock failed'));
        return;
      } finally {
        closing.process.kill(ProcessSignal.sigcont);
        await closing.kill();
        await third.kill();
        dir.deleteSync(recursive: true);
      }
    }
    fail('never paused in time');
  }, timeout: const Timeout(Duration(minutes: 3)));
}
