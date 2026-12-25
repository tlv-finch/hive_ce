// C1, C2. binary_writer_impl.dart:225 (writeKey) and :134 (writeString) encode with Utf8Encoder,
// which silently turns a lone surrogate into U+FFFD. Frame.assertKey accepts
// such keys, so different keys become one.
@Tags(['finding'])
library;

import 'dart:io';

import 'package:hive_ce/hive_ce.dart';
import 'package:hive_ce/src/hive_impl.dart';
import 'package:test/test.dart';

void main() {
  test('keys ending in half an emoji are rejected or stay distinct', () async {
    final dir = Directory.systemTemp.createTempSync('codec_surrogate');
    addTearDown(() => dir.deleteSync(recursive: true));
    // What `text.substring(0, 2)` gives for 'x😀' and 'x🔥'... cut mid-character.
    final entries = {'x\uD83D': 1, 'x\uD83E': 2};
    var hive = HiveImpl()..init(dir.path);
    try {
      await (await hive.openBox<dynamic>('b')).putAll(entries);
    } on HiveError {
      await hive.close();
      return; // Refusing them would be fine.
    }
    await hive.close();
    hive = HiveImpl()..init(dir.path);
    final got = (await hive.openBox<dynamic>('b')).toMap();
    await hive.close();
    expect(got, entries);
  });
}
