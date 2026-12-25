// Listening again to an isolated box delivers each event once.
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

  test('cancel, then listen again', () async {
    await IsolatedHive.init(dir.path);
    final box = await IsolatedHive.openBox<int>('iso');
    await box.watch().listen((_) {}).cancel();
    final events = <int>[];
    final sub = box.watch().listen((e) => events.add(e.value as int));
    await box.put(0, 1);
    await box.put(0, 2);
    await Future<void>.delayed(const Duration(milliseconds: 300));
    await sub.cancel();
    await IsolatedHive.close();
    expect(events, [1, 2]);
  });
}
