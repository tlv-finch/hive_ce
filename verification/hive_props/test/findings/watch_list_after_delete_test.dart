// A HiveList stays usable after one of its objects is deleted.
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

  late Box<Item> box;
  late Item item;
  late HiveList<Item> list;
  setUp(() async {
    box = await Hive.openBox<Item>('b');
    item = Item(1);
    await box.add(item);
    list = HiveList(box, objects: [item]);
    await item.delete();
  });

  test('dispose', () => list.dispose());

  test('castHiveList', () => expect(list.castHiveList<Item>(), isEmpty));

  test('storing the object again (undo) and adding it back', () async {
    await box.add(item);
    list.add(item);
    expect(list, [item]);
    list.remove(item);
    expect(list, isEmpty);
  });
}
