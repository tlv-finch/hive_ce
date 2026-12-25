// D: what a crash may take.
import 'dart:io';

import 'package:hegel/test.dart';
import 'package:hive_props/disk.dart';
import 'package:hive_props/harness.dart';
import 'package:hive_props/values.dart';
import 'package:test/test.dart';

void main() {
  hegelTest('D1 a process killed at any byte loses no completed write',
      (tc) async {
    final config = tc.draw(BoxConfig.any(), name: 'config');
    // Awaiting each write before the next is the simplest promise; without it
    // writes, deletes and compactions overlap.
    final overlap = tc.draw(booleans(), name: 'overlap');
    final disk = Disk.temp();
    final log = WriteLog();
    try {
      await disk.run(() async {
        final (hive, box) = await openBox(disk.root.path, config);
        final present = <Object>{};
        final pending = <Future<void>>[];
        try {
          Future<void> step(
              List<FrameChange?> frames, Future<void> Function() call) async {
            log.issue(disk.journal.length, frames);
            final done = call();
            if (overlap) {
              pending.add(done);
            } else {
              await done;
              log.ack(disk.journal.length);
            }
          }

          final steps = tc.draw(integers(min: 1, max: 12), name: 'steps');
          for (var i = 0; i < steps; i++) {
            switch (tc.draw(sampledFrom(['put', 'delete', 'compact', 'settle']),
                name: 'op')) {
              case 'put':
                final key = tc.draw(smallKeys(), name: 'key');
                await step([(key, (i,))], () => box.put(key, i));
                present.add(key);
              case 'delete':
                // Deleting an absent key writes nothing, and a lazy box does
                // not see a put still in flight (property O2), so let that
                // finish first.
                if (config.lazy) await Future.wait(pending);
                if (present.isEmpty) break;
                final key = tc.draw(sampledFrom(present.toList()), name: 'key');
                await step([(key, null)], () => box.delete(key));
                present.remove(key);
              case 'compact':
                final done = box.compact();
                overlap ? pending.add(done) : await done;
              case 'settle':
                await Future.wait(pending);
                pending.clear();
                log.ack(disk.journal.length);
            }
          }
          await Future.wait(pending);
          log.ack(disk.journal.length);
        } finally {
          // Hegel can end the case at any draw: let Hive finish before the
          // directory goes.
          await Future.wait(pending);
          await hive.close();
        }
      });
      final at =
          tc.draw(integers(min: 0, max: disk.journal.length), name: 'crashAt');
      final torn = tc.draw(integers(min: 0, max: 64), name: 'tornBytes');
      if (tc.wantsOutput) {
        disk.journal.take(at + 1).forEach((op) => tc.note('$op'));
      }
      final Directory image =
          Disk.materialize(disk.imageAt(at, tornBytes: torn));
      try {
        expect(await crashDifference(image, config, log, at), isNull);
      } finally {
        image.deleteSync(recursive: true);
      }
    } finally {
      disk.dispose();
    }
  });
}
