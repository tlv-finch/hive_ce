// A put rejected for a HiveObject already stored elsewhere must change nothing.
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

  test('eager: a rejected putAll changes neither the box nor its events',
      () async {
    final box = await Hive.openBox<Item>('b');
    final stored = Item(1);
    await box.put(5, stored);
    final events = <Object?>[];
    box.watch().listen((e) => events.add(e.key));
    await expectLater(
        box.putAll({0: Item(0), 1: stored}), throwsA(isA<HiveError>()));
    await pumpEventQueue();
    final live = box.keys.toList();
    await box.close();
    final disk = (await Hive.openBox<Item>('b')).keys.toList();
    expect({
      'live': live,
      'events': events,
      'disk': disk
    }, {
      'live': [5],
      'events': [],
      'disk': [5]
    });
  });

  test('lazy: a rejected put does not reach the file', () async {
    final box = await Hive.openLazyBox<Item>('b');
    final stored = Item(1);
    await box.put(5, stored);
    await expectLater(box.put(0, stored), throwsA(isA<HiveError>()));
    expect(box.keys, [5]);
    await box.close();
    expect((await Hive.openLazyBox<Item>('b')).keys, [5]);
  });
}
