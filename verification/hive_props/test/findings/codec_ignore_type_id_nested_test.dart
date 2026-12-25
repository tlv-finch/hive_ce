// C4. IgnoredTypeAdapter.read (adapters/ignored_type_adapter.dart:14) returns
// null without consuming the ignored object's bytes. Nothing in the format says
// how long an object is, so everything after it in the same list, map or
// object is read from the wrong place.
@Skip('Not fixed: the file format does not store the size of an object.')
@Tags(['finding'])
library;

import 'dart:io';

import 'package:hive_ce/hive_ce.dart';
import 'package:hive_ce/src/hive_impl.dart';
import 'package:test/test.dart';

class Old {
  Old(this.n);
  final int n;
}

class OldAdapter extends TypeAdapter<Old> {
  @override
  final typeId = 3;
  @override
  Old read(BinaryReader reader) => Old(reader.readByte());
  @override
  void write(BinaryWriter writer, Old obj) => writer.writeByte(obj.n);
}

void main() {
  Future<Object?> readIgnoring(Object value) async {
    final dir = Directory.systemTemp.createTempSync('codec_ignore');
    addTearDown(() => dir.deleteSync(recursive: true));
    var hive = HiveImpl()
      ..init(dir.path)
      ..registerAdapter(OldAdapter());
    await (await hive.openBox<dynamic>('b')).put('k', value);
    await hive.close();
    hive = HiveImpl()
      ..init(dir.path)
      ..ignoreTypeId<Old>(3);
    final got = (await hive.openBox<dynamic>('b')).get('k');
    await hive.close();
    return got;
  }

  test('ignored object in a list: its neighbours are read right', () async {
    // The object's one byte, 0, is taken for the next element's typeId: null.
    expect(await readIgnoring([Old(0), true]), [null, true]);
  });

  test('ignored object in a map: the box still opens', () async {
    expect(await readIgnoring({'a': Old(200), 'b': 5}), {'a': null, 'b': 5});
  });
}
