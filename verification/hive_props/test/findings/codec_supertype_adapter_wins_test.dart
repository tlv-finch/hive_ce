// C4. When no adapter matches a value's exact runtime type, findAdapterForValue
// (type_registry_impl.dart:123) takes the first registered adapter whose type
// fits, not the most specific one.
@Tags(['finding'])
library;

import 'dart:io';

import 'package:hive_ce/hive_ce.dart';
import 'package:hive_ce/src/hive_impl.dart';
import 'package:test/test.dart';

class Animal {
  Animal(this.name);
  final String name;
}

class Dog extends Animal {
  Dog(super.name, this.breed);
  final String breed;
}

/// A generated implementation class, as freezed makes.
class _DogImpl extends Dog {
  _DogImpl(super.name, super.breed);
}

class AnimalAdapter extends TypeAdapter<Animal> {
  @override
  final typeId = 1;
  @override
  Animal read(BinaryReader reader) => Animal(reader.readString());
  @override
  void write(BinaryWriter writer, Animal obj) => writer.writeString(obj.name);
}

class DogAdapter extends TypeAdapter<Dog> {
  @override
  final typeId = 2;
  @override
  Dog read(BinaryReader reader) =>
      _DogImpl(reader.readString(), reader.readString());
  @override
  void write(BinaryWriter writer, Dog obj) => writer
    ..writeString(obj.name)
    ..writeString(obj.breed);
}

void main() {
  test('a Dog is stored by the Dog adapter, not the Animal one', () async {
    final dir = Directory.systemTemp.createTempSync('codec_super');
    addTearDown(() => dir.deleteSync(recursive: true));
    HiveImpl start() => HiveImpl()
      ..init(dir.path)
      ..registerAdapter(AnimalAdapter())
      ..registerAdapter(DogAdapter());
    var hive = start();
    await (await hive.openBox<dynamic>('b')).put('k', _DogImpl('rex', 'lab'));
    await hive.close();
    hive = start();
    final got = (await hive.openBox<dynamic>('b')).get('k');
    await hive.close();
    expect(got, isA<Dog>());
  });
}
