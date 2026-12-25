// watch() reports each change once (M4), even if two isolates opened together.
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

  test('two isolates open at once, one watches', () async {
    final names = Names();
    final a = hiveOfAnIsolate(), b = hiveOfAnIsolate();
    await a.init(dir.path, isolateNameServer: names);
    await b.init(dir.path, isolateNameServer: names);
    final [box, _] = await Future.wait([a.openBox('x'), b.openBox('x')]);
    final events = <Object?>[];
    final sub = box.watch().listen((e) => events.add(e.value));
    await box.put('k', 1);
    await box.put('k', 2);
    await Future<void>.delayed(const Duration(milliseconds: 300));
    await sub.cancel();
    expect(events, [1, 2]);
  });
}
