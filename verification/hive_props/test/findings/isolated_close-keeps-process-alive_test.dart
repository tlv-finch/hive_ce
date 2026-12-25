// IsolatedHive.close() is documented to shut the isolate down, so a program ends.
@Tags(['finding'])
library;

import 'dart:async';
import 'dart:io';

import 'package:hive_ce/src/isolate/isolated_hive_impl/impl/isolated_hive_impl_vm.dart';
import 'package:hive_ce/src/util/logger.dart';
import 'package:test/test.dart';

const soon = Duration(seconds: 10);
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

  test('a program that inits, closes and returns from main exits', () async {
    // Beside the lab's package config, so package:hive_ce resolves.
    final script = File('.dart_tool/isolated_exit_$pid.dart')
      ..writeAsStringSync('''
import 'package:hive_ce/hive_ce.dart';
Future<void> main(List<String> args) async {
  await IsolatedHive.init(args[0]);
  await (await IsolatedHive.openBox('x')).put(1, 1);
  await IsolatedHive.close();
  print('main returned');
}
''');
    final process = await Process.start(
        Platform.resolvedExecutable, [script.path, dir.path]);
    final returned = Completer<void>();
    process.stdout.listen((bytes) {
      if (String.fromCharCodes(bytes).contains('main returned')) {
        returned.complete();
      }
    });
    process.stderr.drain<void>();
    try {
      await returned.future.timeout(const Duration(minutes: 2));
      expect(await process.exitCode.timeout(soon, onTimeout: () => -1), 0);
    } finally {
      process.kill(ProcessSignal.sigkill);
      script.deleteSync();
    }
  });
}
