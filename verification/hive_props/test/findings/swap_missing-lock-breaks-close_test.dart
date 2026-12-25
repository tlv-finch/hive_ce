// K4: close() and deleteFromDisk() throw when b.lock is already gone (a
// restore or cleanup removed it), and deleteFromDisk then keeps the data.
@Tags(['finding'])
library;

import 'dart:io';

import 'package:hive_ce/src/hive_impl.dart';
import 'package:test/test.dart';

void main() {
  late Directory dir;
  late HiveImpl hive;
  setUp(() {
    dir = Directory.systemTemp.createTempSync('swap_f_');
    hive = HiveImpl()..init(dir.path);
  });
  tearDown(() => dir.deleteSync(recursive: true));

  test('deleteFromDisk deletes the box although its lock file is gone',
      () async {
    final box = await hive.openBox<dynamic>('b');
    await box.put('secret', 1);
    File('${dir.path}/b.lock').deleteSync();
    Object? error;
    try {
      await hive.deleteFromDisk();
    } catch (e) {
      error = e;
    }
    expect(File('${dir.path}/b.hive').existsSync(), isFalse,
        reason: 'the data is still on disk; the call threw $error');
  });

  test('close succeeds although its lock file is gone', () async {
    final box = await hive.openBox<dynamic>('b');
    await box.put('a', 1);
    File('${dir.path}/b.lock').deleteSync();
    await expectLater(hive.close(), completes);
  });
}
