// O5: close() leaves the box registered until its notifier has closed, so an
// openBox made right after it returns the box that is closing.
@Tags(['finding'])
library;

import 'dart:io';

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

  test('close then open gives a working box', () async {
    final old = await hive.openBox<dynamic>('b');
    final closing = old.close();
    final box = await hive.openBox<dynamic>('b');
    await closing;
    expect(box.isOpen, isTrue);
    await box.put('a', 1);
    await box.close();
  });
}
