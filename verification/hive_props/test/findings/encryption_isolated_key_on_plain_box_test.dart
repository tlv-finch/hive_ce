// K1: IsolatedHive accepts a key for a box written without one. Reads then
// throw, and writes leave a file that neither way of opening can read whole.
@Tags(['finding'])
library;

import 'dart:io';

import 'package:hive_ce/hive_ce.dart';
// ignore: implementation_imports
import 'package:hive_ce/src/hive_impl.dart';
// ignore: implementation_imports
import 'package:hive_ce/src/isolate/isolated_hive_impl/isolated_hive_impl.dart';
import 'package:test/test.dart';

void main() {
  final key = HiveAesCipher(List.filled(32, 1));
  late Directory dir;
  setUp(() => dir = Directory.systemTemp.createTempSync('encryption_'));
  tearDown(() => dir.deleteSync(recursive: true));

  Future<void> writePlain() async {
    final box = await (HiveImpl()..init(dir.path)).openBox<dynamic>('b');
    await box.putAll({'a': 'x' * 40, 'b': 2});
    await box.close();
  }

  test('a key on a plain box throws', () async {
    await writePlain();
    final isolated = IsolatedHiveImpl();
    await isolated.init(dir.path);
    final before = File('${dir.path}/b.hive').readAsBytesSync();
    Object? error;
    try {
      final box = await isolated.openBox<dynamic>('b',
          encryptionCipher: key, crashRecovery: false);
      await box.close();
    } catch (e) {
      error = e;
    }
    expect(File('${dir.path}/b.hive').readAsBytesSync(), before);
    expect(error, isNotNull, reason: 'the open succeeded');
  });

  test('every value stays readable one way or the other', () async {
    await writePlain();
    final isolated = IsolatedHiveImpl();
    await isolated.init(dir.path);
    final IsolatedBox<dynamic> box;
    try {
      box = await isolated.openBox<dynamic>('b',
          encryptionCipher: key, crashRecovery: false);
    } on HiveError {
      return; // Refused, so nothing can be mixed.
    }
    Object? readError;
    try {
      await box.get('a');
    } catch (e) {
      readError = e;
    }
    await box.put('c', 3); // reported done
    await box.close();
    // Without the key, as the box was made: recovery cuts the new record off.
    final plain = await (HiveImpl()..init(dir.path)).openBox<dynamic>('b');
    final got = plain.toMap();
    await plain.close();
    expect(got['c'], 3, reason: 'box has ${got.keys}; get(a) gave $readError');
  });
}
