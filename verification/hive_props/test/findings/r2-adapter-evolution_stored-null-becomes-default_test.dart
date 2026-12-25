@Skip("Not fixed: old files rely on it, the generated adapters can't tell the two apart.")
@Tags(['finding'])
library;

import 'dart:io';

import 'package:hive_ce/hive_ce.dart';
import 'package:hive_ce/src/hive_impl.dart';
import 'package:test/test.dart';

late Directory dir;
HiveImpl start() => HiveImpl()..init(dir.path);

// DefAdapter is what hive_ce_generator 1.11.1 emits for this class.
class Def {
  Def({this.n = 5});
  @HiveField(0)
  final int? n;
  @HiveField(1, defaultValue: 'none')
  String? note;
}

class DefAdapter extends TypeAdapter<Def> {
  @override
  final typeId = 1;

  @override
  Def read(BinaryReader reader) {
    final numOfFields = reader.readByte();
    final fields = <int, dynamic>{
      for (int i = 0; i < numOfFields; i++) reader.readByte(): reader.read(),
    };
    return Def(
      n: fields[0] == null ? 5 : (fields[0] as num?)?.toInt(),
    )..note = fields[1] == null ? 'none' : fields[1] as String?;
  }

  @override
  void write(BinaryWriter writer, Def obj) {
    writer
      ..writeByte(2)
      ..writeByte(0)
      ..write(obj.n)
      ..writeByte(1)
      ..write(obj.note);
  }
}

void main() {
  setUp(() => dir = Directory.systemTemp.createTempSync('hive_finding'));
  tearDown(() => dir.deleteSync(recursive: true));

  test('C4 a null stored in a nullable field reads back as null', () async {
    var hive = start()..registerAdapter(DefAdapter());
    var box = await hive.openBox<Def>('b');
    await box.put('d', Def(n: null)..note = null);
    await hive.close();
    hive = start()..registerAdapter(DefAdapter());
    box = await hive.openBox<Def>('b');
    addTearDown(hive.close);
    final d = box.get('d')!;
    expect([d.n, d.note], [null, null]);
  });
}
