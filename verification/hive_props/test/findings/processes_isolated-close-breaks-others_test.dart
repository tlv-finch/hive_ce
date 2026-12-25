// Closing an IsolatedBox in one isolate must not break it in another.
@Tags(['finding'])
library;

import 'dart:io';

import 'package:hive_ce/src/isolate/isolated_hive_impl/impl/isolated_hive_impl_vm.dart';
import 'package:hive_ce/src/util/logger.dart';
import 'package:test/test.dart';

import 'processes_names.dart';

// Each IsolatedHiveImpl stands for the IsolatedHive of one isolate.
void main() {
  test('a box closed by one isolate is usable, or reopenable, in another', () async {
    Logger.level = LoggerLevel.error;
    final dir = Directory.systemTemp.createTempSync('hive_iso_');
    addTearDown(() => dir.deleteSync(recursive: true));
    final names = Names();
    final a = IsolatedHiveImpl(), b = IsolatedHiveImpl();
    await a.init(dir.path, isolateNameServer: names);
    await b.init(dir.path, isolateNameServer: names);
    final boxA = await a.openBox<int>('b');
    await b.openBox<int>('b');
    await boxA.put(1, 1);
    await boxA.close();
    // openBox is documented to give the box, opening it if it is not.
    final boxB = await b.openBox<int>('b');
    expect(await boxB.get(1), 1);
  });
}
