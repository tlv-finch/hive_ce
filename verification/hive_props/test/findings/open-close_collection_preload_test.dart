// O5/M2: BoxCollection.openBox(preload: true) passes the box name where the
// collection name belongs, so it opens a different file from preload: false.
@Tags(['finding'])
library;

import 'dart:io';

import 'package:hive_ce/hive_ce.dart';
// ignore: implementation_imports
import 'package:test/test.dart';

void main() {
  test('preload opens the same box', () async {
    final dir = Directory.systemTemp.createTempSync('open_close_');
    final home = Directory('${dir.path}/home')..createSync();
    Hive.init(home.path);
    try {
      var collection = await BoxCollection.open('c', {'cats'});
      await (await collection.openBox<int>('cats')).put('tom', 1);
      await Hive.close();
      collection = await BoxCollection.open('c', {'cats'});
      final box = await collection.openBox<int>('cats', preload: true);
      expect(await box.get('tom'), 1);
    } finally {
      await Hive.close();
      dir.deleteSync(recursive: true);
    }
  });
}
