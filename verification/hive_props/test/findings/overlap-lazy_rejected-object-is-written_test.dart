@Tags(['finding'])
library;

import 'dart:io';

import 'package:hive_ce/hive_ce.dart';
import 'package:hive_ce/src/hive_impl.dart';
import 'package:test/test.dart';

class Item extends HiveObject {
  Item(this.n);
  final int n;
}

class ItemAdapter extends TypeAdapter<Item> {
  @override
  final typeId = 1;
  @override
  Item read(BinaryReader reader) => Item(reader.readInt());
  @override
  void write(BinaryWriter writer, Item obj) => writer.writeInt(obj.n);
}

void main() {
  late Directory dir;
  late HiveImpl hive;

  setUp(() {
    dir = Directory.systemTemp.createTempSync('hive_finding');
    hive = HiveImpl()..init(dir.path);
  });
  tearDown(() async {
    await hive.close();
    dir.deleteSync(recursive: true);
  });

  // A lazy box writes the batch and only then checks whether each HiveObject
  // may be stored. An eager box checks first.
  test('O1 a lazy putAll that throws leaves disk and memory agreeing', () async {
    hive.registerAdapter(ItemAdapter());
    var box = await hive.openLazyBox<Item>('b');
    final item = Item(1);
    await box.put('a', item);
    await expectLater(
        box.putAll({'x': Item(2), 'copy': item, 'y': Item(3)}),
        throwsA(isA<HiveError>()));
    final live = box.keys.toList();
    await box.close();
    box = await hive.openLazyBox<Item>('b');
    expect(box.keys.toList(), live);
  });
}
