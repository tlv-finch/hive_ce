// watch() on an isolated box that was closed and reopened must not fail.
@Tags(['finding'])
library;

import 'dart:io';

import 'package:hive_ce/hive_ce.dart';
import 'package:test/test.dart';

void main() {
  test('close, reopen, watch', () async {
    final dir = Directory.systemTemp.createTempSync('hive_watch_');
    await IsolatedHive.init(dir.path);
    var box = await IsolatedHive.openBox<int>('iso');
    await box.close();
    box = await IsolatedHive.openBox<int>('iso');
    final events = <int>[];
    final errors = <Object>[];
    final sub = box
        .watch()
        .listen((e) => events.add(e.value as int), onError: errors.add);
    await box.put(0, 1);
    await Future<void>.delayed(const Duration(milliseconds: 300));
    await sub.cancel();
    await IsolatedHive.close();
    dir.deleteSync(recursive: true);
    expect(errors, isEmpty);
    expect(events, [1]);
  });
}
