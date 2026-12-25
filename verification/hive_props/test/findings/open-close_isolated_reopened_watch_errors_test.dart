// O5: the hive isolate never removes a closed box's watch handler, so watching
// the reopened box makes the old one throw into the new stream.
@Tags(['finding'])
library;

import 'dart:async';
import 'dart:io';

import 'package:hive_ce/hive_ce.dart';
// ignore: implementation_imports
import 'package:hive_ce/src/isolate/isolated_hive_impl/isolated_hive_impl.dart';
import 'package:test/test.dart';

class _Names extends IsolateNameServer {
  final _ports = <String, Object?>{};
  @override
  dynamic lookupPortByName(String name) => _ports[name];
  @override
  bool registerPortWithName(dynamic port, String name) {
    _ports[name] = port;
    return true;
  }

  @override
  bool removePortNameMapping(String name) => _ports.remove(name) != null;
}

void main() {
  late Directory dir;
  late _Names names;
  Future<IsolatedHiveImpl> client() async {
    final hive = IsolatedHiveImpl();
    await hive.init(dir.path, isolateNameServer: names);
    return hive;
  }

  setUp(() {
    dir = Directory.systemTemp.createTempSync('open_close_');
    names = _Names();
  });
  tearDown(() => dir.deleteSync(recursive: true));

  test('a reopened box can be watched', () async {
    final hive = await client();
    await (await hive.openBox<int>('b')).close();
    final box = await hive.openBox<int>('b');
    final errors = <Object>[];
    final watcher = box.watch().listen((_) {}, onError: errors.add);
    await box.put('k', 1);
    await Future<void>.delayed(const Duration(milliseconds: 200));
    await watcher.cancel();
    await hive.close();
    expect(errors, isEmpty);
  });
}
