// Two isolates that call IsolatedHive.init at the same time, sharing an
// IsolateNameServer, must end up with one hive isolate.
@Tags(['finding'])
library;

import 'dart:io';

import 'package:hive_ce/src/isolate/isolated_hive_impl/impl/isolated_hive_impl_vm.dart';
import 'package:hive_ce/src/util/logger.dart';
import 'package:test/test.dart';

import 'processes_names.dart';

// Each IsolatedHiveImpl stands for the IsolatedHive of one isolate.
void main() {
  test('two simultaneous inits share one hive isolate', () async {
    Logger.level = LoggerLevel.error;
    final dir = Directory.systemTemp.createTempSync('hive_iso_');
    addTearDown(() => dir.deleteSync(recursive: true));
    final names = Names();
    final a = IsolatedHiveImpl(), b = IsolatedHiveImpl();
    await Future.wait([
      a.init(dir.path, isolateNameServer: names),
      b.init(dir.path, isolateNameServer: names),
    ]);
    final boxA = await a.openBox<int>('b'), boxB = await b.openBox<int>('b');
    await boxA.put(1, 1);
    await boxB.put(2, 2);
    expect([await boxA.toMap(), await boxB.toMap()], [
      {1: 1, 2: 2},
      {1: 1, 2: 2},
    ]);
  });
}
