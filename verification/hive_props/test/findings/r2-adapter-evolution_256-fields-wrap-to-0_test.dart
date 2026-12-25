@Skip('Fixed in the generator, which refuses such classes. This adapter is what it used to generate.')
@Tags(['finding'])
library;

import 'dart:io';

import 'package:hive_ce/hive_ce.dart';
import 'package:hive_ce/src/hive_impl.dart';
import 'package:test/test.dart';

late Directory dir;
HiveImpl start() => HiveImpl()..init(dir.path);

/// Stands for a class with 256 fields numbered 0-255: the generator accepts
/// those numbers and emits `writer..writeByte(256)`, then each field.
class Big {
  Big(this.fields);
  final List<int?> fields;
}

class BigAdapter extends TypeAdapter<Big> {
  @override
  final typeId = 1;

  @override
  Big read(BinaryReader reader) {
    final numOfFields = reader.readByte();
    final fields = <int, dynamic>{
      for (int i = 0; i < numOfFields; i++) reader.readByte(): reader.read(),
    };
    return Big([
      for (var i = 0; i < 256; i++) (fields[i] as num?)?.toInt(),
    ]);
  }

  @override
  void write(BinaryWriter writer, Big obj) {
    writer.writeByte(256);
    for (var i = 0; i < 256; i++) {
      writer
        ..writeByte(i)
        ..write(obj.fields[i]);
    }
  }
}

void main() {
  setUp(() => dir = Directory.systemTemp.createTempSync('hive_finding'));
  tearDown(() => dir.deleteSync(recursive: true));

  test('C4 a class with 256 fields keeps them', () async {
    var hive = start()..registerAdapter(BigAdapter());
    var box = await hive.openBox<Big>('b');
    await box.put('x', Big(List.generate(256, (i) => i)));
    await hive.close();
    hive = start()..registerAdapter(BigAdapter());
    box = await hive.openBox<Big>('b');
    addTearDown(hive.close);
    expect(box.get('x')!.fields, List.generate(256, (i) => i));
  });
}
