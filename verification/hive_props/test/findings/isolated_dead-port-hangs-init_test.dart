// init() must not hang when the registered Hive isolate is gone. It may throw,
// but not start a second Hive isolate: the first one could also just be busy.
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

  test('stale port in the IsolateNameServer, asserts off', () async {
    // dart test turns asserts on, and Hive only guards against this in debug
    // mode, so run a program without them, as a release build is.
    final script = File('.dart_tool/isolated_dead_port_$pid.dart')
      ..writeAsStringSync('''
import 'dart:io';
import 'dart:isolate';
import 'package:hive_ce/hive_ce.dart';

class Names extends IsolateNameServer {
  Names(this.port);
  dynamic port;
  @override
  dynamic lookupPortByName(String name) => port;
  @override
  bool registerPortWithName(dynamic p, String name) {
    port = p;
    return true;
  }
  @override
  bool removePortNameMapping(String name) {
    port = null;
    return true;
  }
}

Future<void> main(List<String> args) async {
  final gone = ReceivePort();
  final names = Names(gone.sendPort);
  gone.close();
  final result = await IsolatedHive.init(args[0], isolateNameServer: names)
      .then((_) => 'initialized', onError: (e) => 'threw \${e.runtimeType}')
      // Hive waits a minute, in case the isolate is only busy
      .timeout(const Duration(seconds: 90), onTimeout: () => 'hung');
  final replaced = names.port != gone.sendPort;
  print('RESULT \$result, replaced: \$replaced');
  exit(0);
}
''');
    final result =
        await Process.run(Platform.resolvedExecutable, [script.path, dir.path]);
    script.deleteSync();
    expect(result.stdout, contains('RESULT threw HiveError, replaced: false'),
        reason: '${result.stderr}');
  });
}
