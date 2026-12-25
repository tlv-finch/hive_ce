// K1: with crash recovery on (the default), opening an encrypted box with
// another key, or with none, or a plain box with a key, truncates the file to
// nothing and hands back an empty box.
@Tags(['finding'])
library;

import 'dart:io';

import 'package:hive_ce/hive_ce.dart';
// ignore: implementation_imports
import 'package:hive_ce/src/hive_impl.dart';
import 'package:test/test.dart';

void main() {
  final a = HiveAesCipher(List.filled(32, 1));
  final b = HiveAesCipher(List.filled(32, 2));
  for (final (name, written, opened) in [
    ('another key', a, b),
    ('no key', a, null),
    ('a key on a plain box', null, a),
  ]) {
    for (final lazy in [false, true]) {
      test('$name leaves the file alone (lazy: $lazy)', () async {
        final dir = Directory.systemTemp.createTempSync('encryption_');
        addTearDown(() => dir.deleteSync(recursive: true));
        var hive = HiveImpl()..init(dir.path);
        final box = await hive.openBox<dynamic>('b', encryptionCipher: written);
        await box.putAll({for (var i = 0; i < 10; i++) 'k$i': i});
        await box.close();
        final file = File('${dir.path}/b.hive');
        final before = file.readAsBytesSync();

        hive = HiveImpl()..init(dir.path);
        Object? error;
        try {
          final box = lazy
              ? await hive.openLazyBox<dynamic>('b', encryptionCipher: opened)
              : await hive.openBox<dynamic>('b', encryptionCipher: opened);
          await box.close();
        } catch (e) {
          error = e;
        }
        await Future<void>.delayed(const Duration(milliseconds: 50));
        expect(file.readAsBytesSync(), before, reason: 'the file changed');
        expect(error, isNotNull, reason: 'the open succeeded');
      });
    }
  }
}
