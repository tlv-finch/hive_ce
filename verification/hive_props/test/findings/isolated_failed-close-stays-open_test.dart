// After a close() that failed at the end, the box must be openable (F3).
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

  test('close with the lock file gone, open again', () async {
    final hive = hiveOfAnIsolate();
    await hive.init(dir.path);
    final box = await hive.openBox('x');
    await box.put('k', 1);
    File('${dir.path}/x.lock').deleteSync();
    await box.close().catchError((_) {});
    final again = await hive.openBox('x');
    expect(await again.get('k'), 1);
  });
}
