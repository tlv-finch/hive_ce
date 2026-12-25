// D4: one damaged length field stops openLazyBox from recovering the box,
// which openBox recovers: it allocates and reads whatever length it finds.
@Tags(['finding'])
library;

import 'dart:io';

import 'package:hive_ce/src/hive_impl.dart';
import 'package:test/test.dart';

void main() {
  for (final lazy in [false, true]) {
    test('${lazy ? 'openLazyBox' : 'openBox'} keeps the records before a '
        'damaged length field', () async {
      final dir = Directory.systemTemp.createTempSync('hive_f_');
      addTearDown(() => dir.deleteSync(recursive: true));
      final hive = HiveImpl()..init(dir.path);
      final file = File('${dir.path}/b.hive');
      final box = await hive.openBox<dynamic>('b');
      await box.put('a', 1);
      final secondRecord = file.lengthSync();
      await box.put('b', 2);
      await hive.close();
      file.writeAsBytesSync(file.readAsBytesSync()
        ..fillRange(secondRecord, secondRecord + 4, 0xff));

      final after = lazy
          ? await hive.openLazyBox<dynamic>('b')
          : await hive.openBox<dynamic>('b');
      expect(after.keys, ['a']);
      await hive.close();
    });
  }
}
