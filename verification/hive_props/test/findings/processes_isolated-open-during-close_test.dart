// Opening an IsolatedBox while another isolate is closing it must wait, not
// throw "Box not found".
@Tags(['finding'])
library;

import 'dart:io';

import 'package:hive_ce/src/isolate/isolated_hive_impl/impl/isolated_hive_impl_vm.dart';
import 'package:hive_ce/src/util/logger.dart';
import 'package:test/test.dart';

import 'processes_names.dart';

// Each IsolatedHiveImpl stands for the IsolatedHive of one isolate.
void main() {
  test('opening during a close in another isolate works', () async {
    Logger.level = LoggerLevel.error;
    final dir = Directory.systemTemp.createTempSync('hive_iso_');
    addTearDown(() => dir.deleteSync(recursive: true));
    final names = Names();
    final a = IsolatedHiveImpl(), b = IsolatedHiveImpl();
    await a.init(dir.path, isolateNameServer: names);
    await b.init(dir.path, isolateNameServer: names);
    final boxA = await a.openBox<int>('b');
    await boxA.put(1, 1);
    final closing = boxA.close();
    final opening = b.openBox<int>('b');
    await Future.wait([closing, opening.then((_) {}, onError: (_) {})]);
    expect(await (await opening).get(1), 1);
  });
}
