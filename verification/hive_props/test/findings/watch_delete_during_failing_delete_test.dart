// A delete that reports success must have deleted, even when it overlaps
// another delete of the same key.
@Tags(['finding'])
library;

import 'dart:io';

import 'package:hive_ce/hive_ce.dart';
import 'package:hive_ce/src/hive_impl.dart';
import 'package:hive_props/disk.dart';
import 'package:test/test.dart';

void main() {
  test('killed right after the second delete returns, the key is gone',
      () async {
    final dir = Directory.systemTemp.createTempSync('hive_watch_');
    final hive = HiveImpl()..init(dir.path);
    final box = await hive.openBox<int>('b');
    await box.put(0, 1);
    final earlier = box.put(1, 2); // any write still in flight
    final first = box.delete(0);
    await box.delete(0);
    File('${dir.path}/b.hive').copySync('${dir.path}/killed.hive');
    await Future.wait([earlier, first]);
    final killed = await hive.openBox<int>('killed');
    final left = killed.toMap();
    await hive.close();
    dir.deleteSync(recursive: true);
    expect(left, isNot(contains(0)));
  });

  test('the first delete fails (disk full), the second does not claim success', () async {
    final disk = Disk.temp()..install();
    addTearDown(disk.dispose);
    final hive = HiveImpl()..init(disk.root.path);
    final box = await hive.openBox<int>('b');
    await box.put(0, 1);
    disk.fault = (call, path, _) =>
        call == IoCall.write && path == 'b.hive' ? 0 : null;
    final first = box.delete(0);
    final second = box.delete(0);
    await expectLater(first, throwsA(isA<FileSystemException>()));
    final succeeded = await second.then((_) => true, onError: (_) => false);
    disk.fault = null;
    final left = box.toMap();
    await hive.close();
    if (succeeded) expect(left, isEmpty);
  });
}
