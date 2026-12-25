// O5/F3: a failed open cleans up without being waited for. Its late cleanup
// removes the retry's "opening" entry, so two callers that retry at about the
// same time each get their own Box on one file, and one's writes are lost.
@Tags(['finding'])
library;

import 'dart:io';

import 'package:hive_ce/hive_ce.dart';
// ignore: implementation_imports
import 'package:hive_ce/src/hive_impl.dart';
import 'package:test/test.dart';

void main() {
  final right = HiveAesCipher(List.filled(32, 1));
  final wrong = HiveAesCipher(List.filled(32, 2));

  Future<void> run({required bool failFirst}) async {
    final dir = Directory.systemTemp.createTempSync('encryption_');
    addTearDown(() => dir.deleteSync(recursive: true));
    final hive = HiveImpl()..init(dir.path);
    final first = await hive.openBox<dynamic>('b', encryptionCipher: right);
    await first.put('a', 1);
    await first.close();

    if (failFirst) {
      await expectLater(
          hive.openBox<dynamic>('b',
              encryptionCipher: wrong, crashRecovery: false),
          throwsA(isA<HiveError>()));
    }
    // Two parts of an app now open it with the right key, the second a few
    // microtasks after the first.
    final one = hive.openBox<dynamic>('b', encryptionCipher: right);
    for (var i = 0; i < 4; i++) {
      await Future<void>.value();
    }
    final two = hive.openBox<dynamic>('b', encryptionCipher: right);
    final x = await one, y = await two;
    await x.put('x', 1);
    await y.put('y', 2);
    Object? closeError;
    try {
      await Future.wait([x.close(), y.close()]);
    } catch (e) {
      closeError = e; // both delete the one lock file
    }
    final after = await (HiveImpl()..init(dir.path))
        .openBox<dynamic>('b', encryptionCipher: right);
    final keys = after.keys.toList();
    await after.close();
    expect(keys, ['a', 'x', 'y'],
        reason: 'same box: ${identical(x, y)}, close: $closeError');
  }

  test('without a failed open (control)', () => run(failFirst: false));
  test('after a failed open', () => run(failFirst: true));
}
