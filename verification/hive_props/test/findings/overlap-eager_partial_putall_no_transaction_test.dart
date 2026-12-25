@Tags(['finding'])
library;

import 'dart:async';
import 'dart:io';

import 'package:hive_ce/hive_ce.dart';
import 'package:hive_ce/src/hive_impl.dart';
import 'package:test/test.dart';

class Item extends HiveObject {}

class ItemAdapter extends TypeAdapter<Item> {
  @override
  final typeId = 0;
  @override
  Item read(BinaryReader reader) => Item();
  @override
  void write(BinaryWriter writer, Item obj) {}
}

void main() {
  late Directory dir;
  setUp(() => dir = Directory.systemTemp.createTempSync('hive_oe_'));
  tearDown(() => dir.deleteSync(recursive: true));

  Future<(HiveImpl, Box<dynamic>)> open([CompactionStrategy? strategy]) async {
    final hive = HiveImpl()
      ..init(dir.path)
      ..registerAdapter(ItemAdapter());
    return (
      hive,
      await hive.openBox<dynamic>('b',
          compactionStrategy: strategy ?? (_, __) => false)
    );
  }

  test('a putAll that throws leaves memory as disk has it', () async {
    final (hive, box) = await open();
    final item = Item();
    await box.put('home', item);
    // The same HiveObject under a second key: Hive refuses it.
    await expectLater(
        box.putAll({'a': 1, 'b': item}), throwsA(isA<HiveError>()));
    final live = box.keys.toList();
    await hive.close();
    final (hive2, box2) = await open();
    final reopened = box2.keys.toList();
    await hive2.close();
    expect(live, reopened);
  });
}
