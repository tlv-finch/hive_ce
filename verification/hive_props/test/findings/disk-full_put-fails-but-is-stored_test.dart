// F1: put awaits the automatic compaction, so when only that fails, put throws
// although its value is in memory and on disk. Plain dart:io.
@Tags(['finding'])
library;

import 'dart:io';

import 'package:hive_props/harness.dart';
import 'package:test/test.dart';

void main() {
  late Directory dir;
  setUp(() => dir = Directory.systemTemp.createTempSync('hive_props_'));
  tearDown(() => dir.deleteSync(recursive: true));

  test('a put that throws has not stored its value', () async {
    var (hive, box) = await openBox(dir.path, const BoxConfig(),
        compact: (entries, deleted) => deleted > 1);
    await box.put('a', 1);
    await box.put('a', 2);
    final blocker = Directory('${dir.path}/b.hivec')..createSync();
    Object? error;
    try {
      await box.put('a', 3); // the write works, the compaction does not
    } catch (e) {
      error = e;
    }
    blocker.deleteSync();
    final memory = await contents(box);
    await hive.close();
    (hive, box) = await openBox(dir.path, const BoxConfig());
    final reopened = await contents(box);
    await hive.close();
    final want = {'a': error == null ? 3 : 2};
    expect((memory, reopened).toString(), (want, want).toString(),
        reason: 'put threw $error');
  });
}
