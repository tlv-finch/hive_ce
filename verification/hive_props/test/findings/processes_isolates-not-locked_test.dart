// The .lock file does not keep out a second isolate of the same process: two
// isolates both open the box, and each damages what the other completed.
// This is what some apps do on Android (Hive in the app, IsolatedHive in the
// background message handler).
@Skip('Not fixed: file locks do not apply within one process.')
@Tags(['finding'])
library;

import 'dart:io';
import 'dart:isolate';

import 'package:hive_ce/hive_ce.dart';
import 'package:hive_ce/src/hive_impl.dart';
import 'package:hive_ce/src/util/logger.dart';
import 'package:test/test.dart';

/// Reads slowly: does not return until the file `go` exists.
class SlowAdapter extends TypeAdapter<Value> {
  SlowAdapter(this.dir, this.wait);
  final String dir;
  final bool wait;
  @override
  int get typeId => 1;
  @override
  Value read(BinaryReader reader) {
    if (wait) {
      File('$dir/reading').createSync();
      while (!File('$dir/go').existsSync()) {
        sleep(const Duration(milliseconds: 1));
      }
    }
    return Value();
  }

  @override
  void write(BinaryWriter writer, Value obj) {}
}

class Value {}

Future<Map<dynamic, dynamic>> reopened(String dir) async {
  final hive = HiveImpl()
    ..init(dir)
    ..registerAdapter(SlowAdapter(dir, false));
  final box = await hive.openBox<dynamic>('b');
  final all = Map.of(box.toMap());
  await box.close();
  return all;
}

void main() {
  Logger.level = LoggerLevel.error;
  late String dir;
  setUp(() {
    dir = Directory.systemTemp.createTempSync('hive_iso_').path;
    addTearDown(() => Directory(dir).deleteSync(recursive: true));
  });

  test('app with Hive, background isolate with IsolatedHive: writes survive',
      () async {
    final app = await (HiveImpl()..init(dir)).openBox<dynamic>('b');
    await app.put('before', 1);

    // Runs in the hive isolate, a different isolate of this process.
    await IsolatedHive.init(dir);
    final expected = {'before': 1, 'app': 'x' * 50};
    try {
      final background = await IsolatedHive.openBox<dynamic>('b');
      await background.put('background', 'y' * 50);
      expected['background'] = 'y' * 50;
    } catch (_) {
      // Refusing the second opener would be right too.
    }

    await app.put('app', 'x' * 50);
    await app.flush();
    expect(await reopened(dir), expected);
  });

  test("a second opener's crash recovery keeps the first one's writes",
      () async {
    // The app was killed while writing: the last record is torn.
    final hive = HiveImpl()
      ..init(dir)
      ..registerAdapter(SlowAdapter(dir, false));
    final box = await hive.openBox<dynamic>('b');
    await box.put('old', Value());
    await box.put('torn', 'x' * 100);
    await box.close();
    final file = File('$dir/b.hive');
    file.writeAsBytesSync(
        file.readAsBytesSync().sublist(0, file.lengthSync() - 10));

    // A background isolate starts to open the box...
    final path = dir;
    final background = Isolate.run(() async {
      Logger.level = LoggerLevel.error;
      final hive = HiveImpl()
        ..init(path)
        ..registerAdapter(SlowAdapter(path, true));
      await hive.openBox<dynamic>('b');
    });
    while (!File('$dir/reading').existsSync()) {
      await Future<void>.delayed(const Duration(milliseconds: 1));
    }
    // ...and before it is done the app opens it, writes, and flushes.
    final again = HiveImpl()
      ..init(dir)
      ..registerAdapter(SlowAdapter(dir, false));
    var written = false;
    try {
      final app = await again.openBox<dynamic>('b');
      await app.put('new', 1);
      await app.flush();
      written = true;
    } finally {
      File('$dir/go').createSync();
    }
    await background.catchError((_) {});
    if (written) expect((await reopened(dir))['new'], 1);
  });
}
