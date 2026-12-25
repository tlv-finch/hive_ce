// K4: deleteFromDisk on a box that is closed (or being closed or deleted by
// someone else) closes the closed files again, throws, and leaves the file.
@Tags(['finding'])
library;

import 'dart:async';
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

  test('deleteFromDisk after close removes the file', () async {
    final box = await hive.openBox<dynamic>('b');
    await box.put('a', 1);
    await box.close();
    Object? error;
    await box.deleteFromDisk().catchError((Object e) {
      error = e;
    });
    expect(File('${dir.path}/b.hive').existsSync(), isFalse, reason: '$error');
    expect(error, isNull);
  });

  test('two deleteBoxFromDisk at once both succeed', () async {
    await hive.openBox<dynamic>('b');
    await Future.wait([
      hive.deleteBoxFromDisk('b'),
      hive.deleteBoxFromDisk('b'),
    ]);
  });
}
