// C1. _writeList (binary_writer_impl.dart:375) has cases for Set<int>, <double>
// and <String> but none for Set<bool>, which falls through to Set<dynamic>.
// openBox's own type check allows Set<bool> (util/type_utils.dart:3).
@Tags(['finding'])
library;

import 'dart:io';

import 'package:hive_ce/src/hive_impl.dart';
import 'package:test/test.dart';

void main() {
  test('a Box<Set<bool>> can be read after a reopen', () async {
    final dir = Directory.systemTemp.createTempSync('codec_setbool');
    addTearDown(() => dir.deleteSync(recursive: true));
    var hive = HiveImpl()..init(dir.path);
    await (await hive.openBox<Set<bool>>('b')).put('k', {true});
    await hive.close();
    hive = HiveImpl()..init(dir.path);
    addTearDown(hive.close);
    final box = await hive.openBox<Set<bool>>('b');
    expect(box.get('k'), {true});
  });
}
