@Tags(['finding'])
library;

import 'dart:io';

import 'package:hive_ce/hive_ce.dart';
import 'package:test/test.dart';

class Kid extends HiveObject {
  Kid(this.name);
  final String name;
}

class KidAdapter extends TypeAdapter<Kid> {
  @override
  final typeId = 1;
  @override
  Kid read(BinaryReader reader) => Kid(reader.readString());
  @override
  void write(BinaryWriter writer, Kid obj) => writer.writeString(obj.name);
}

void main() {
  late Directory dir;
  setUp(() {
    dir = Directory.systemTemp.createTempSync('hive_finding');
    Hive.init(dir.path);
    if (!Hive.isAdapterRegistered(1)) Hive.registerAdapter(KidAdapter());
  });
  tearDown(() async {
    await Hive.close();
    dir.deleteSync(recursive: true);
  });

  test('M6 a list holds the same objects before and after a reopen', () async {
    var kids = await Hive.openBox<Kid>('kids');
    var lists = await Hive.openBox('lists');
    await kids.put('a', Kid('old'));
    await lists.put('l', HiveList(kids, objects: [kids.get('a')!]));
    await kids.put('a', Kid('new')); // an update, not a delete

    List<String> names() =>
        [for (final k in lists.get('l') as HiveList) (k as Kid).name];
    final before = names();
    await Hive.close();
    kids = await Hive.openBox<Kid>('kids');
    lists = await Hive.openBox('lists');
    expect(before, names());
  });
}
