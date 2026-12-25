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

  test('after a failed put, the object it replaced still belongs to the box',
      () async {
    final (hive, box) = await open();
    final item = Item();
    await box.put(0, item);
    await expectLater(box.put(0, Object()), throwsA(isA<HiveError>()));
    final stored = identical(box.get(0), item);
    final inBox = item.isInBox;
    await hive.close();
    expect(stored, isTrue);
    expect(inBox, isTrue, reason: 'save() and delete() on it now throw');
  });
}
