@Tags(['finding'])
library;

import 'dart:io';

import 'package:hive_ce/hive_ce.dart';
import 'package:hive_ce/src/hive_impl.dart';
import 'package:test/test.dart';

late Directory dir;
HiveImpl start() => HiveImpl()..init(dir.path);

class Retired {}

class RetiredAdapter extends TypeAdapter<Retired> {
  @override
  final typeId = 1;
  @override
  Retired read(BinaryReader reader) {
    reader.readByte();
    return Retired();
  }

  @override
  void write(BinaryWriter writer, Retired obj) => writer.writeByte(0);
}

void main() {
  setUp(() => dir = Directory.systemTemp.createTempSync('hive_finding'));
  tearDown(() => dir.deleteSync(recursive: true));

  for (final how in ['deleted', 'overwritten']) {
    test('C4 a $how value of a retired type does not block the open', () async {
      var hive = start()..registerAdapter(RetiredAdapter());
      var box = await hive.openBox('b');
      await box.put('keep', 'me');
      await box.put('old', Retired());
      how == 'deleted' ? await box.delete('old') : await box.put('old', 1);
      await hive.close();

      // The next release has no adapter for it. The lazy box opens fine.
      hive = start();
      final lazy = await hive.openLazyBox('b');
      expect(await lazy.get('keep'), 'me');
      await hive.close();

      hive = start();
      addTearDown(hive.close);
      box = await hive.openBox('b');
      expect(box.get('keep'), 'me');
    });
  }
}
