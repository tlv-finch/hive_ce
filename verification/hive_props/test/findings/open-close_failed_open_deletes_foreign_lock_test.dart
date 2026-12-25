// F3/K2: an open refused because another process holds the lock deletes that
// process's lock file, so the next attempt gets a fresh lock and both write.
@Tags(['finding'])
library;

import 'dart:async';
import 'dart:io';
import 'dart:isolate';

// ignore: implementation_imports
import 'package:hive_ce/src/hive_impl.dart';
import 'package:test/test.dart';

void main() {
  late Directory dir;
  late HiveImpl hive;
  setUp(() {
    dir = Directory.systemTemp.createTempSync('open_close_');
    hive = HiveImpl()..init(dir.path);
  });
  tearDown(() => dir.deleteSync(recursive: true));

  test('a refused open leaves the holder protected', () async {
    final script = File('${dir.path}/holder.dart')..writeAsStringSync('''
import 'dart:io';
import 'package:hive_ce/hive_ce.dart';
Future<void> main(List<String> args) async {
  Hive.init(args.single);
  final box = await Hive.openBox<dynamic>('b');
  await box.put('holder', 1);
  print('ready');
  stdin.readLineSync();
}
''');
    final packages = (await Isolate.packageConfig)!.toFilePath();
    final data = Directory('${dir.path}/data')..createSync();
    final holder = await Process.start(Platform.resolvedExecutable,
        ['--packages=$packages', script.path, data.path]);
    unawaited(holder.stderr.drain<void>());
    try {
      await holder.stdout.first; // "ready"
      hive.init(data.path);
      await expectLater(
          hive.openBox<dynamic>('b'), throwsA(isA<FileSystemException>()));
      await Future<void>.delayed(const Duration(milliseconds: 200));
      expect(File('${data.path}/b.lock').existsSync(), isTrue,
          reason: 'the lock file belongs to the other process');
      await expectLater(
          hive.openBox<dynamic>('b'), throwsA(isA<FileSystemException>()),
          reason: 'the other process still has the box open');
    } finally {
      holder.kill(ProcessSignal.sigkill);
      await holder.exitCode;
    }
  });
}
