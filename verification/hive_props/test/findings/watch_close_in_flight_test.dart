// Closing a box with calls in flight must not make completed work throw.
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

  test('lazy put, then close', () async {
    final box = await Hive.openLazyBox<int>('b');
    Object? error;
    final put = box.put(0, 1).catchError((Object e) => error = e);
    await box.close();
    await put;
    final written = (await Hive.openLazyBox<int>('b')).containsKey(0);
    expect(
        {'written': written, 'error': error}, {'written': true, 'error': null});
  });

  test('eager clear, then close', () async {
    final box = await Hive.openBox<int>('b');
    await box.put(0, 1);
    Object? error;
    final clear = box.clear().catchError((Object e) {
      error = e;
      return -1;
    });
    await box.close();
    await clear;
    final empty = (await Hive.openBox<int>('b')).isEmpty;
    expect(
        {'cleared': empty, 'error': error}, {'cleared': true, 'error': null});
  });
}
