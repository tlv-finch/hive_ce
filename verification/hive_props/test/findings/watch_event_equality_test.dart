// A BoxEvent for a delete must differ from the one for the put.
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

  test('distinct() keeps the delete', () async {
    final box = await Hive.openBox<String>('b');
    final events = <bool>[];
    box.watch().distinct().listen((e) => events.add(e.deleted));
    await box.put(0, 'x');
    await box.delete(0);
    await pumpEventQueue();
    expect(events, [false, true]);
  });
}
