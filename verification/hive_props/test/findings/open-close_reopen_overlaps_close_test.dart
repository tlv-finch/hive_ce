// O5/O4: once close() has unregistered the box, an open starts a second backend
// on the same file while the first is still writing to it.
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

  test('an open during a close loses no completed write', () async {
    final old = await hive.openBox<dynamic>('b');
    final written = <String>{};
    final writes = [
      for (var i = 0; i < 20; i++)
        old.put('old$i', 'x' * 5000).then((_) => written.add('old$i')),
    ];
    final closing = old.close();
    while (hive.isBoxOpen('b')) {
      await Future<void>.value();
    }
    // Hive says the box is not open, so this caller opens it.
    final box = await hive.openBox<dynamic>('b');
    await Future.wait(writes);
    await closing;
    await box.put('new', 1);
    written.add('new');
    Object? closeError;
    try {
      await box.close();
    } catch (e) {
      closeError = e; // the old close deleted this box's lock file
    }

    final after = await (HiveImpl()..init(dir.path)).openBox<dynamic>('b');
    final lost = written.difference(after.keys.toSet());
    await after.close();
    expect(lost, isEmpty, reason: 'writes that completed and are gone');
    expect(closeError, isNull);
  });
}
