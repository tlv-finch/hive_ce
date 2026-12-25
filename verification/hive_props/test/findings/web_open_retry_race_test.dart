// O5/F3: a failed open closes its half-made box without waiting, and that close
// unregisters the name later, when it already belongs to the app's retry. An
// open that then overlaps the retry gets a second box on the same file.
// Fixed upstream in 2.20.1.
@Tags(['finding'])
@TestOn('vm')
library;

import 'dart:io';

import 'package:hive_ce/hive_ce.dart';
// ignore: implementation_imports
import 'package:hive_ce/src/hive_impl.dart';
import 'package:test/test.dart';

void main() {
  test('opens that overlap a retry share its box', () async {
    final dir = Directory.systemTemp.createTempSync('web_retry_');
    try {
      final hive = HiveImpl()..init(dir.path);
      final first = await hive.openBox<dynamic>('b');
      for (var i = 0; i < 300; i++) {
        await first.put(i, 'x' * 1000);
      }
      await first.close();
      final file = File('${dir.path}/b.hive');
      final bytes = file.readAsBytesSync();
      bytes[bytes.length - 1] ^= 1;
      file.writeAsBytesSync(bytes);

      await expectLater(
          hive.openBox<dynamic>('b', crashRecovery: false), throwsA(anything));
      final retry = hive.openBox<dynamic>('b');
      await Future<void>.delayed(Duration.zero);
      final overlapping = hive.openBox<dynamic>('b');
      final List<Box<dynamic>> boxes = await Future.wait([retry, overlapping]);
      final same = identical(boxes[0], boxes[1]);
      await boxes[0].close();
      if (!same) await boxes[1].close().catchError((Object _) {});
      expect(same, isTrue, reason: 'one box per name');
    } finally {
      dir.deleteSync(recursive: true);
    }
  });
}
