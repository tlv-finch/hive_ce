@Tags(['finding'])
library;

import 'dart:io';

import 'package:hive_ce/hive_ce.dart';
import 'package:hive_ce/src/hive_impl.dart';
import 'package:test/test.dart';

/// Notes the typeId it was asked to write with.
class Logging<T> extends TypeAdapter<T> {
  Logging(this.typeId, this.used, this.make);
  @override
  final int typeId;
  final List<int> used;
  final T Function() make;
  @override
  T read(BinaryReader reader) => make();
  @override
  void write(BinaryWriter writer, T obj) => used.add(typeId);
}

class A {}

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

  // 18 is also the number Hive gives its own DateTime adapter; 17 is a control
  // that passes today.
  for (final typeId in [17, 18]) {
    test('C4 override replaces the DateTime adapter (typeId $typeId)',
        () async {
      final used = <int>[];
      hive.registerAdapter(Logging(typeId, used, DateTime.now), override: true);
      final box = await hive.openBox('b');
      await box.put('t', DateTime(2026));
      expect(used, [typeId]);
    });
  }

  test('C4 override replaces every earlier adapter for the type', () async {
    final used = <int>[];
    hive.registerAdapter(Logging<A>(1, used, A.new));
    hive.registerAdapter(Logging<A>(2, used, A.new)); // to read older data
    hive.registerAdapter(Logging<A>(3, used, A.new), override: true);
    final box = await hive.openBox('b');
    await box.put('a', A());
    expect(used, [3]);
  });
}
