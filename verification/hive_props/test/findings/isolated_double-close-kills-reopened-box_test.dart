// A second close() still under way must not unregister the box opened since.
@Tags(['finding'])
library;

import 'dart:io';

import 'package:hive_ce/src/isolate/isolated_hive_impl/impl/isolated_hive_impl_vm.dart';
import 'package:hive_ce/src/util/logger.dart';
import 'package:test/test.dart';

late Directory dir;
final _started = <IsolatedHiveImpl>[];

/// One Dart isolate's IsolatedHive: each has its own instance of this class,
/// and all talk to the Hive isolate by message, so two instances here behave
/// as two isolates do.
IsolatedHiveImpl hiveOfAnIsolate() {
  final hive = IsolatedHiveImpl();
  _started.add(hive);
  return hive;
}

void setUpAndDown() {
  setUp(() {
    Logger.level = LoggerLevel.error;
    dir = Directory.systemTemp.createTempSync('hive_isolated_');
  });
  tearDown(() async {
    for (final hive in _started) {
      try {
        hive.connection.close();
      } catch (_) {} // never connected
    }
    _started.clear();
    dir.deleteSync(recursive: true);
  });
}

void main() {
  setUpAndDown();

  test('close twice, open, use', () async {
    final hive = hiveOfAnIsolate();
    await hive.init(dir.path);
    // The first close has to outlast the reopening, so try a few times.
    for (var round = 0; round < 20; round++) {
      final box = await hive.openBox('x');
      final writes = [
        for (var i = 0; i < 100; i++)
          box.put(i, 'v' * 10000).catchError((_) {}), // may lose to the close
      ];
      final closing = hive.close();
      await box.close();
      final again = await hive.openBox('x');
      await closing;
      await Future.wait(writes);
      await again.put('k', round);
      expect(await again.get('k'), round);
      await again.close();
    }
  });
}
