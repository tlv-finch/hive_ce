// M1, M5: openBox accepts any ASCII name of up to 255 characters and uses it
// unchanged as a file name, which not every such name can be.
@Tags(['finding'])
library;

import 'dart:io';

import 'package:hive_ce/hive_ce.dart';
import 'package:hive_ce/src/hive_impl.dart';
import 'package:test/test.dart';

void main() {
  late Directory dir;
  late HiveImpl hive;
  setUp(() {
    dir = Directory.systemTemp.createTempSync('hive_model_');
    hive = HiveImpl()..init(dir.path);
  });
  tearDown(() async {
    await hive.close();
    dir.deleteSync(recursive: true);
  });

  test('a 250-character name: writes keep working past the first compaction',
      () async {
    // NAME_MAX is 255: "<name>.hive" fits, "<name>.hivec" does not.
    final box = await hive.openBox<int>('n' * 250);
    for (var i = 0; i < 70; i++) {
      await box.put('a', i);
    }
  }, testOn: 'mac-os || linux');

  test('a name that is too long for the file system is refused', () async {
    await expectLater(hive.openBox<int>('n' * 255), throwsA(anything));
  });

  test('a name with a slash opens', () async {
    await hive.openBox<int>('a/b');
  });

  test('a name with a NUL is refused or keeps its data', () async {
    // The path ends at the NUL, so the box and its lock are one file, "a".
    final Box<int> first;
    try {
      first = await hive.openBox<int>('a\u0000b');
    } on HiveError {
      return;
    }
    var box = first;
    await box.put('k', 1);
    await box.close();
    box = await hive.openBox<int>('a\u0000b');
    expect(box.get('k'), 1);
  });
}
