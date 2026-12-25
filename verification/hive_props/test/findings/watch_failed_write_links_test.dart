// After a failed put, HiveObjects must be linked as before the call.
@Tags(['finding'])
library;

import 'dart:io';

import 'package:hive_ce/hive_ce.dart';
import 'package:test/test.dart';

class Item extends HiveObject {
  Item(this.n, {this.children, this.extra});
  int n;
  HiveList<Item>? children;
  Object? extra;
  @override
  String toString() => 'Item($n)';
}

class ItemAdapter extends TypeAdapter<Item> {
  @override
  final typeId = 40;
  @override
  Item read(BinaryReader reader) => Item(reader.readInt(),
      children: (reader.read() as HiveList?)?.castHiveList<Item>(),
      extra: reader.read());
  @override
  void write(BinaryWriter writer, Item obj) => writer
    ..writeInt(obj.n)
    ..write(obj.children)
    ..write(obj.extra);
}

void main() {
  late Directory dir;
  setUp(() {
    dir = Directory.systemTemp.createTempSync('hive_watch_');
    Hive.init(dir.path);
    if (!Hive.isAdapterRegistered(40)) Hive.registerAdapter(ItemAdapter());
  });
  tearDown(() async {
    await Hive.close();
    dir.deleteSync(recursive: true);
  });

  test('a failed overwrite leaves the old object stored and the new one free',
      () async {
    final box = await Hive.openBox<Item>('b');
    final old = Item(1);
    await box.put(0, old);
    final list = HiveList<Item>(box, objects: [old]);
    // Object() has no adapter, so the write fails (a full disk does the same).
    final next = Item(2, extra: Object());
    await expectLater(box.put(0, next), throwsA(isA<HiveError>()));
    expect(box.get(0), same(old), reason: 'the put was reverted');
    expect({
      'old.isInBox': old.isInBox,
      'new.isInBox': next.isInBox,
      'list': list.length
    }, {
      'old.isInBox': true,
      'new.isInBox': false,
      'list': 1
    });
  });

  test('a failed add can be retried', () async {
    final box = await Hive.openBox<Item>('b');
    final item = Item(1, extra: Object());
    await expectLater(box.add(item), throwsA(isA<HiveError>()));
    item.extra = null;
    await box.add(item);
    expect(box.values, [item]);
  });
}
