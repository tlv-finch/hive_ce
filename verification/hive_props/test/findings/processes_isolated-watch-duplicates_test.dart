// When two isolates open an IsolatedBox at the same time, watch() still
// reports each change once.
@Tags(['finding'])
library;

import 'dart:io';

import 'package:hive_ce/src/isolate/isolated_hive_impl/impl/isolated_hive_impl_vm.dart';
import 'package:hive_ce/src/util/logger.dart';
import 'package:test/test.dart';

import 'processes_names.dart';

// Each IsolatedHiveImpl stands for the IsolatedHive of one isolate.
void main() {
  test('one event per change after two simultaneous opens', () async {
    Logger.level = LoggerLevel.error;
    final dir = Directory.systemTemp.createTempSync('hive_iso_');
    addTearDown(() => dir.deleteSync(recursive: true));
    final names = Names();
    final a = IsolatedHiveImpl(), b = IsolatedHiveImpl();
    await a.init(dir.path, isolateNameServer: names);
    await b.init(dir.path, isolateNameServer: names);
    final [boxA, _] =
        await Future.wait([a.openBox<int>('b'), b.openBox<int>('b')]);
    final events = <int>[];
    boxA.watch().listen((e) => events.add(e.value as int));
    await Future<void>.delayed(const Duration(milliseconds: 100));
    await boxA.put(1, 7);
    await Future<void>.delayed(const Duration(milliseconds: 300));
    expect(events, [7]);
  });
}
