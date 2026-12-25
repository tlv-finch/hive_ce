// An object replaced in a lazy box must not keep acting on the record.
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

  test('deleting a replaced object keeps its successor', () async {
    final box = await Hive.openLazyBox<Item>('b');
    final old = Item(1);
    await box.put(0, old);
    await box.put(0, Item(2));
    if (old.box != null) await old.delete();
    expect((await box.get(0))?.n, 2);
  });

  test('an object deleted by key can be stored again', () async {
    final box = await Hive.openLazyBox<Item>('b');
    final item = Item(1);
    final key = await box.add(item);
    await box.delete(key);
    await box.add(item);
    expect(box.length, 1);
  });
}
