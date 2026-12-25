// C2: a key of at most 255 characters but more than 255 UTF-8 bytes passes
// Hive's check, wraps the one-byte length field, and makes the box unopenable.
// 86 CJK characters is enough.
@Tags(['finding'])
library;

import 'package:hive_ce/hive_ce.dart';
import 'package:hive_props/disk.dart';
import 'package:hive_props/harness.dart';
import 'package:test/test.dart';

Future<Object?> reopened(String key) async {
  final disk = Disk.temp();
  try {
    final (hive, box) = await openBox(disk.root.path, const BoxConfig());
    await box.put('exercise', 1);
    try {
      await box.put(key, 2);
    } on HiveError {
      // Refusing the key is fine, as long as the box still opens.
      await hive.close();
      final (again, box2) =
          await openBox(disk.root.path, const BoxConfig());
      final keys = box2.keys.toList();
      await again.close();
      return [...keys, key];
    }
    await hive.close();
    try {
      final (again, box2) = await openBox(disk.root.path, const BoxConfig());
      final keys = box2.keys.toList();
      await again.close();
      return keys;
    } catch (e) {
      return '$e';
    }
  } finally {
    disk.dispose();
  }
}

void main() {
  for (final (name, char, n) in [
    ('control: 85 CJK characters (255 bytes)', '\u6f22', 85),
    ('86 CJK characters (258 bytes)', '\u6f22', 86),
    ('90 Thai characters (270 bytes)', '\u0e01', 90),
    ('90 Devanagari characters (270 bytes)', '\u0915', 90),
  ]) {
    test(name, () async {
      final key = char * n;
      expect(await reopened(key), unorderedEquals(['exercise', key]));
    });
  }
}
