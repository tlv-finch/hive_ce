// deleteBoxFromDisk of a box another isolate has open must leave it openable (K4).
@Tags(['finding'])
library;

import 'dart:io';

import 'package:hive_ce/hive_ce.dart';
import 'package:hive_ce/src/isolate/isolated_hive_impl/impl/isolated_hive_impl_vm.dart';
import 'package:hive_ce/src/util/logger.dart';
import 'package:test/test.dart';

/// Stands in for Flutter's process-wide IsolateNameServer.
class Names extends IsolateNameServer {
  final ports = <String, dynamic>{};
  @override
  dynamic lookupPortByName(String name) => ports[name];
  @override
  bool registerPortWithName(dynamic port, String name) {
    if (ports.containsKey(name)) return false;
    ports[name] = port;
    return true;
  }

  @override
  bool removePortNameMapping(String name) => ports.remove(name) != null;
}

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

  test('A deletes the box, then opens it', () async {
    final names = Names();
    final a = hiveOfAnIsolate(), b = hiveOfAnIsolate();
    await a.init(dir.path, isolateNameServer: names);
    await b.init(dir.path, isolateNameServer: names);
    await (await b.openBox('x')).put('k', 1);
    await a.deleteBoxFromDisk('x');
    final box = await a.openBox('x');
    expect(await box.length, 0);
  });
}
