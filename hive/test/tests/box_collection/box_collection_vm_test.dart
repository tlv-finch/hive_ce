@TestOn('vm')
library;

import 'dart:io';

import 'package:hive_ce/hive_ce.dart';
import 'package:hive_ce/src/hive_impl.dart';
import 'package:test/test.dart';

void main() {
  final hive = Hive as HiveImpl;
  late Directory dir;

  setUp(() {
    dir = Directory.systemTemp.createTempSync('box_collection_');
    hive.init('${dir.path}/home');
  });

  tearDown(() async {
    await hive.close();
    hive.homePath = null;
    dir.deleteSync(recursive: true);
  });

  Future<CollectionBox<int>> open({required bool preload}) async {
    await hive.close();
    final collection = await BoxCollection.open('c', {'cats'});
    return await collection.openBox<int>('cats', preload: preload);
  }

  for (final preload in [true, false]) {
    test('preload: ${!preload} opens what preload: $preload wrote', () async {
      final box = await open(preload: preload);
      await box.put('a', 1);
      final other = await open(preload: !preload);
      expect(await other.getAllValues(), {'a': 1});
      final again = await open(preload: preload);
      expect(await again.getAllValues(), {'a': 1});
    });

    test('.openBox() after closing, preload: $preload', () async {
      final box = await open(preload: preload);
      await box.put('a', 1);
      await hive.close();
      final reopened =
          await box.boxCollection.openBox<int>('cats', preload: preload);
      expect(await reopened.get('a'), 1);
    });

    test('.deleteFromDisk() after preload: $preload', () async {
      final plain = await hive.openBox<int>('cats');
      await plain.put('unrelated', 1);
      final box = await open(preload: preload);
      await box.put('a', 1);
      await box.put('long' * 100, 1);
      await box.boxCollection.deleteFromDisk();

      final files = dir
          .listSync(recursive: true)
          .whereType<File>()
          .map((file) => file.uri.pathSegments.last);
      expect(files, contains('cats.hive'));
      expect(files.where((name) => name.startsWith('c_')), isEmpty);
      expect(await (await open(preload: preload)).getAllKeys(), isEmpty);
    });
  }

  test('a box that exists in both places is opened as before', () async {
    for (final directory in ['c', 'cats']) {
      final box = await hive.openBox<int>('c_cats', collection: directory);
      await box.put('a', directory.length);
      await box.close();
    }
    expect(await (await open(preload: false)).get('a'), 1);
    expect(await (await open(preload: true)).get('a'), 4);
  });

  test('.openBox() returns the open box', () async {
    final box = await open(preload: false);
    expect(await box.boxCollection.openBox<int>('cats'), same(box));
  });
}
