@Tags(['finding'])
library;

import 'dart:io';

import 'package:hive_ce/src/hive_impl.dart';
import 'package:hive_props/disk.dart';
import 'package:test/test.dart';

/// Opening a box creates and writes `.lock` first, so a full disk stops every
/// closed box from opening, although its file is intact and readable.
void main() {
  test('a healthy box can be read on a full disk (injected ENOSPC)', () async {
    final disk = Disk.temp();
    addTearDown(disk.dispose);
    await disk.run(() async {
      final hive = HiveImpl()..init(disk.root.path);
      final box = await hive.openBox<dynamic>('b');
      await box.put('k', 'v');
      await box.close();
      // A new directory entry needs space; reading b.hive does not.
      disk.fault = (call, path, _) =>
          call == IoCall.open && path == 'b.lock' ? 0 : null;
      final again = await hive.openBox<dynamic>('b');
      expect(again.get('k'), 'v');
    });
  });

  test('the same on a real full APFS volume', () async {
    final tmp = Directory.systemTemp.createTempSync('hive_full_');
    final mount = Directory('${tmp.path}/m')..createSync();
    ProcessResult run(List<String> a) {
      final r = Process.runSync('hdiutil', a);
      if (r.exitCode != 0) throw StateError('hdiutil $a: ${r.stderr}');
      return r;
    }

    run(['create', '-size', '20m', '-fs', 'APFS', '-volname', 'HiveFull', '${tmp.path}/d.dmg']);
    run(['attach', '-nobrowse', '-mountpoint', mount.path, '${tmp.path}/d.dmg']);
    addTearDown(() {
      run(['detach', '-force', mount.path]);
      tmp.deleteSync(recursive: true);
    });

    final dir = '${mount.path}/h';
    final hive = HiveImpl()..init(dir);
    final box = await hive.openBox<dynamic>('b');
    await box.put('k', 'v');
    await box.close();

    // Fill the volume: one big file, then small ones.
    final raf = File('${mount.path}/fill').openSync(mode: FileMode.write);
    for (final size in [1 << 20, 4096, 1]) {
      try {
        while (true) {
          raf.writeFromSync(List.filled(size, 1));
        }
      } on FileSystemException catch (_) {}
    }
    raf
      ..flushSync()
      ..closeSync();
    try {
      for (var i = 0; i < 20000; i++) {
        File('${mount.path}/small$i').writeAsStringSync('x' * 4000);
      }
    } on FileSystemException catch (_) {}

    // The box's own file is still readable.
    expect(File('$dir/b.hive').readAsBytesSync(), isNotEmpty);
    final again = await hive.openBox<dynamic>('b');
    expect(again.get('k'), 'v');
    await again.close();
  }, testOn: 'mac-os', timeout: const Timeout(Duration(minutes: 2)));
}
