// K4: BoxCollection.deleteFromDisk passes the bare box names to
// Hive.deleteBoxFromDisk, but the boxes are stored as <collection>_<name> in
// another directory. Nothing of the collection is deleted; a plain box that
// happens to share a name is.
@Tags(['finding'])
library;

import 'dart:io';

import 'package:hive_ce/hive_ce.dart';
// ignore: implementation_imports
import 'package:test/test.dart';

void main() {
  test('BoxCollection.deleteFromDisk deletes the collection, and only it',
      () async {
    final dir = Directory.systemTemp.createTempSync('open_close_');
    final home = Directory('${dir.path}/home')..createSync();
    Hive.init(home.path);
    try {
      final plain = await Hive.openBox<dynamic>('cats');
      await plain.put('unrelated', 1);
      await plain.close();

      var collection = await BoxCollection.open('c', {'cats'});
      await (await collection.openBox<int>('cats')).put('tom', 1);
      await collection.deleteFromDisk();
      final plainSurvives = await Hive.boxExists('cats');
      await Hive.close();

      collection = await BoxCollection.open('c', {'cats'});
      final keys = await (await collection.openBox<int>('cats')).getAllKeys();
      expect(keys, isEmpty, reason: 'the collection was deleted');
      expect(plainSurvives, isTrue, reason: 'a box outside the collection');
    } finally {
      await Hive.close();
      dir.deleteSync(recursive: true);
    }
  });
}
