// O5: when one IsolatedHive client closes a box, every other client (another
// isolate) keeps a dead handle it can neither use, close nor reopen.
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

  test('a box closed by one client can be reopened by another', () async {
    final a = await client();
    final b = await client();
    final boxA = await a.openBox<int>('b');
    await b.openBox<int>('b');
    await boxA.put('k', 1);
    await boxA.close();

    final again = await b.openBox<int>('b');
    expect(await again.get('k'), 1);
  });
}
