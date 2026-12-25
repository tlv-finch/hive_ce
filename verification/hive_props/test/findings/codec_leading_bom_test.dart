// C1, C2. binary_reader_impl.dart:141 (readString) and :230 (readKey) decode
// with Utf8Decoder.convert, which drops a leading U+FEFF; the writer stored it.
@Tags(['finding'])
library;

import 'dart:io';

import 'package:hive_ce/src/hive_impl.dart';
import 'package:test/test.dart';

void main() {
  Future<Map<dynamic, dynamic>> reopened(Map<Object, Object> entries) async {
    final dir = Directory.systemTemp.createTempSync('codec_bom');
    addTearDown(() => dir.deleteSync(recursive: true));
    var hive = HiveImpl()..init(dir.path);
    await (await hive.openBox<dynamic>('b')).putAll(entries);
    await hive.close();
    hive = HiveImpl()..init(dir.path);
    final got = (await hive.openBox<dynamic>('b')).toMap();
    await hive.close();
    return got;
  }

  test('a string value keeps its leading U+FEFF', () async {
    expect(await reopened({'k': '\uFEFFhello'}), {'k': '\uFEFFhello'});
  });

  test('two keys that differ by a leading U+FEFF stay two entries', () async {
    final entries = {'\uFEFFa': 1, 'a': 2};
    expect(await reopened(entries), entries);
  });
}
