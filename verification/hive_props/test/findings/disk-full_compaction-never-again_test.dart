// F2: _compactionScheduled is reset only after the rename step, so a compaction
// that fails earlier turns every later one into a silent no-op.
// Plain dart:io: a directory in the way makes opening b.hivec fail.
@Tags(['finding'])
library;

import 'dart:io';

import 'package:hive_props/harness.dart';
import 'package:test/test.dart';

void main() {
  late Directory dir;
  setUp(() => dir = Directory.systemTemp.createTempSync('hive_props_'));
  tearDown(() => dir.deleteSync(recursive: true));

  test('compact works again after it failed once', () async {
    final (hive, box) = await openBox(dir.path, const BoxConfig());
    for (var i = 0; i < 10; i++) {
      await box.put('a', i);
    }
    final blocker = Directory('${dir.path}/b.hivec')..createSync();
    await expectLater(box.compact(), throwsA(isA<FileSystemException>()));
    blocker.deleteSync();

    await box.put('a', 10);
    await box.compact(); // reports success
    final bytes = File('${dir.path}/b.hive').lengthSync();
    await hive.close();
    expect(bytes, 20, reason: 'one 20-byte record is live');
  });
}
