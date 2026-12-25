// K4: a compaction that fails part-way leaves its .hivec file; deleteFromDisk
// does not remove it, and the next open "restores" it as the box.
@Tags(['finding'])
library;

import 'dart:io';

// ignore: implementation_imports
import 'package:hive_ce/src/hive_impl.dart';
import 'package:hive_props/disk.dart';
import 'package:test/test.dart';

void main() {
  test('a deleted box stays deleted after a failed compaction', () async {
    final disk = Disk.temp()..install();
    try {
      final hive = HiveImpl()..init(disk.root.path);
      var box = await hive.openBox<dynamic>('b');
      for (var i = 0; i < 10; i++) {
        await box.put('k$i', 'private $i ' * 50);
      }
      await box.delete('k0');
      // The disk fills up during the compaction.
      disk.fault = (call, path, length) =>
          call == IoCall.write && path.endsWith('.hivec') ? length ~/ 2 : null;
      await expectLater(box.compact(), throwsA(isA<FileSystemException>()));
      disk.fault = null;

      await box.deleteFromDisk();
      final left = [
        for (final f in disk.root.listSync()) f.uri.pathSegments.last,
      ];
      box = await hive.openBox<dynamic>('b');
      final keys = box.keys.toList();
      await box.close();
      expect(keys, isEmpty, reason: 'deleted data came back');
      expect(left, isEmpty);
    } finally {
      disk.dispose();
    }
  });
}
