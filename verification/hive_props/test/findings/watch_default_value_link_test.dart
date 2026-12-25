// get(key, defaultValue: object) must not mark the object as stored.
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

  test('a default value that was never stored cannot delete another record',
      () async {
    final box = await Hive.openBox<Item>('b');
    final fallback = Item(0);
    box.get('x', defaultValue: fallback);
    final linkedUnstored = fallback.isInBox;
    await box.put('x', Item(9));
    final linkedAfterPut = fallback.isInBox;
    if (linkedAfterPut) await fallback.delete();
    expect({
      'unstored': linkedUnstored,
      'after put': linkedAfterPut,
      'x': box.get('x')?.n
    }, {
      'unstored': false,
      'after put': false,
      'x': 9
    });
  });

  test('one default object can serve two keys', () async {
    final box = await Hive.openBox<Item>('b');
    final fallback = Item(0);
    expect(box.get('x', defaultValue: fallback), fallback);
    expect(box.get('y', defaultValue: fallback), fallback);
  });
}
