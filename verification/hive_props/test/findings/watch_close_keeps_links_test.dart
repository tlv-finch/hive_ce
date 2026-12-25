// Closing a box must release its HiveObjects and refresh HiveLists.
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

  test('an object can be stored again after its box is closed', () async {
    var box = await Hive.openBox<Item>('b');
    final item = Item(1);
    await box.put(0, item);
    await box.close();
    box = await Hive.openBox<Item>('b');
    await box.put(0, item);
    expect(item.isInBox, isTrue);
  });

  test('a list in an open box follows its reopened child box', () async {
    var children = await Hive.openBox<Item>('children');
    final parents = await Hive.openBox<Item>('parents');
    final child = Item(1);
    await children.put(0, child);
    final parent = Item(100, children: HiveList(children, objects: [child]));
    await parents.put(0, parent);
    await children.close();
    children = await Hive.openBox<Item>('children');
    await children.get(0)!.delete();
    expect(parent.children, isEmpty);
  });
}
