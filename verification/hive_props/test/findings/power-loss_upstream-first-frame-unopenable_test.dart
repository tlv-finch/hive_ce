// Upstream only: fails on hive_ce 2.26.4, passes on 2.19.3. After a power loss
// a new (or just cleared) box whose first record never reached the disk reads
// as zeros; 2.26.4 takes that for a wrong cipher and refuses to open the box.
@Tags(['finding'])
library;

import 'dart:io';
import 'dart:typed_data';

import 'package:hive_ce/src/hive_impl.dart';
import 'package:test/test.dart';

void main() {
  test('a box whose unflushed first page was lost still opens', () async {
    final dir = Directory.systemTemp.createTempSync('hive_first_frame_');
    addTearDown(() => dir.deleteSync(recursive: true));
    final file = File('${dir.path}/b.hive');

    var hive = HiveImpl()..init(dir.path);
    final box = await hive.openBox<dynamic>('b');
    await box.put(0, 'a');
    await hive.close();
    // Power loss: the file's new length is on disk, its data is not.
    file.writeAsBytesSync(Uint8List(file.lengthSync()));

    for (var launch = 0; launch < 2; launch++) {
      hive = HiveImpl()..init(dir.path);
      final again = await hive.openBox<dynamic>('b');
      expect(again.isEmpty, isTrue);
      await hive.close();
    }
  });
}
