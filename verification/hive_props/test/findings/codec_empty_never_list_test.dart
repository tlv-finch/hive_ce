// C1. `const []` in generic code is a List<Never>, which `is List<int>`, the
// first test in _writeList (binary_writer_impl.dart:360, sets :375). So an
// empty List<String> made that way is stored as a List<int>.
@Tags(['finding'])
library;

import 'dart:io';

import 'package:hive_ce/src/hive_impl.dart';
import 'package:test/test.dart';

List<T> orEmpty<T>(List<T>? list) => list ?? const [];

void main() {
  test('an empty list in a Box<List<String>> survives a reopen', () async {
    final dir = Directory.systemTemp.createTempSync('codec_never');
    addTearDown(() => dir.deleteSync(recursive: true));
    var hive = HiveImpl()..init(dir.path);
    await (await hive.openBox<List<String>>('b'))
        .put('k', orEmpty<String>(null));
    await hive.close();
    hive = HiveImpl()..init(dir.path);
    addTearDown(hive.close);
    final box = await hive.openBox<List<String>>('b');
    expect(box.get('k'), isEmpty);
  });
}
