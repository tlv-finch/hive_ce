@Skip('Not fixed: throwing would stop boxes from opening that open today.')
@Tags(['finding'])
library;

import 'dart:io';

import 'package:hive_ce/hive_ce.dart';
import 'package:hive_ce/src/hive_impl.dart';
import 'package:test/test.dart';

late Directory dir;
HiveImpl start() => HiveImpl()..init(dir.path);

enum New { none, walk, run, swim }

enum Old { none, walk }

// Generated shape, before and after `run` and `swim` were added.
class NewAdapter extends TypeAdapter<New> {
  @override
  final typeId = 1;
  @override
  New read(BinaryReader reader) {
    switch (reader.readByte()) {
      case 0:
        return New.none;
      case 1:
        return New.walk;
      case 2:
        return New.run;
      case 3:
        return New.swim;
      default:
        return New.none;
    }
  }

  @override
  void write(BinaryWriter writer, New obj) => writer.writeByte(obj.index);
}

class OldAdapter extends TypeAdapter<Old> {
  @override
  final typeId = 1;
  @override
  Old read(BinaryReader reader) {
    switch (reader.readByte()) {
      case 0:
        return Old.none;
      case 1:
        return Old.walk;
      default:
        return Old.none;
    }
  }

  @override
  void write(BinaryWriter writer, Old obj) => writer.writeByte(obj.index);
}

void main() {
  setUp(() => dir = Directory.systemTemp.createTempSync('hive_finding'));
  tearDown(() => dir.deleteSync(recursive: true));

  // Either outcome is fine: the older app fails to read the value, or a value
  // it saves back untouched is still there for the newer app.
  test('C4 older code does not silently replace an enum value', () async {
    var hive = start()..registerAdapter(NewAdapter());
    var box = await hive.openLazyBox('b');
    await box.put('last', New.run);
    await box.put('minutes', {New.run: 30, New.swim: 20});
    await hive.close();

    hive = start()..registerAdapter(OldAdapter());
    box = await hive.openLazyBox('b');
    for (final key in ['last', 'minutes']) {
      try {
        await box.put(key, await box.get(key));
      } catch (_) {}
    }
    await hive.close();

    hive = start()..registerAdapter(NewAdapter());
    box = await hive.openLazyBox('b');
    addTearDown(hive.close);
    expect([await box.get('last'), await box.get('minutes')], [
      New.run,
      {New.run: 30, New.swim: 20},
    ]);
  });
}
