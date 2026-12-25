// A HiveList must not resolve a deleted object's key to its successor.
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

  test('a list read from disk drops an object deleted before first use',
      () async {
    var children = await Hive.openBox<Item>('children');
    var parents = await Hive.openBox<Item>('parents');
    final child = Item(1);
    await children.add(child);
    await parents.put(
        0, Item(100, children: HiveList(children, objects: [child])));
    await Hive.close();

    children = await Hive.openBox<Item>('children');
    parents = await Hive.openBox<Item>('parents');
    await children.clear();
    await children.add(Item(2)); // an unrelated object, again with key 0
    expect(parents.get(0)!.children, isEmpty);
  });

  test('a saved list does not link to an unrelated object after a reopen',
      () async {
    var children = await Hive.openBox<Item>('children');
    var parents = await Hive.openBox<Item>('parents');
    final child = Item(1);
    await children.add(child);
    final parent = Item(100, children: HiveList(children, objects: [child]));
    await parents.put(0, parent);
    await child.delete();
    expect(parent.children, isEmpty);
    await children.compact();
    await Hive.close();

    children = await Hive.openBox<Item>('children');
    parents = await Hive.openBox<Item>('parents');
    await children.add(Item(2));
    expect(parents.get(0)!.children, isEmpty);
  });
}
