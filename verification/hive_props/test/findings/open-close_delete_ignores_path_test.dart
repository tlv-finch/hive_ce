// K4: deleteBoxFromDisk(name, path: p) ignores p when a box of that name is
// open from another directory, and deletes that box instead.
@Tags(['finding'])
library;

import 'dart:io';

// ignore: implementation_imports
import 'package:hive_ce/src/hive_impl.dart';
import 'package:test/test.dart';

void main() {
  late Directory dir;
  late HiveImpl hive;
  setUp(() {
    dir = Directory.systemTemp.createTempSync('open_close_');
    hive = HiveImpl()..init(dir.path);
  });
  tearDown(() => dir.deleteSync(recursive: true));

  test('deleteBoxFromDisk deletes the box at the path given', () async {
    final other = '${dir.path}/other';
    final old = await hive.openBox<dynamic>('b', path: other);
    await old.put('a', 'old');
    await old.close();
    final box = await hive.openBox<dynamic>('b');
    await box.put('a', 'current');

    await hive.deleteBoxFromDisk('b', path: other);
    expect(File('${dir.path}/b.hive').existsSync(), isTrue,
        reason: 'the open box, elsewhere, was not the one named');
    expect(File('$other/b.hive').existsSync(), isFalse);
    await box.close();
  });
}
