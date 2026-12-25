// F3: with no space left, no existing box can be opened, not even to read it:
// opening creates and writes <name>.lock, and a failure there fails the open.
// On real full volumes: HFS+ fails to create b.lock, APFS to write it, both
// with ENOSPC, while b.hive itself can still be read.
@Tags(['finding'])
library;

import 'package:hive_props/disk.dart';
import 'package:hive_props/harness.dart';
import 'package:test/test.dart';

void main() {
  for (final lazy in [false, true]) {
    test('a ${lazy ? 'lazy' : 'eager'} box opens on a full disk', () async {
      final disk = Disk.temp();
      addTearDown(disk.dispose);
      await disk.run(() async {
        final config = BoxConfig(lazy: lazy);
        var (hive, box) = await openBox(disk.root.path, config);
        await box.put('a', 1);
        await hive.close(); // cleanly: b.lock is gone, b.hive is intact

        // Full, as HFS+ behaves: a new file cannot be created.
        disk.fault = (call, path, _) => switch (call) {
              IoCall.open => path == 'b.hive' ? null : 0,
              IoCall.write || IoCall.create => 0,
              _ => null,
            };
        (hive, box) = await openBox(disk.root.path, config);
        expect(await contents(box), {'a': 1});
        await hive.close();
      });
    });
  }
}
