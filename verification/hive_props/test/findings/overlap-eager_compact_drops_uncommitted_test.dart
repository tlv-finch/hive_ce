@Tags(['finding'])
library;

import 'dart:async';
import 'dart:io';

import 'package:hive_ce/hive_ce.dart';
import 'package:hive_ce/src/hive_impl.dart';
import 'package:test/test.dart';
import 'package:hive_props/disk.dart';

void main() {
  late Directory dir;
  setUp(() => dir = Directory.systemTemp.createTempSync('hive_oe_'));
  tearDown(() => dir.deleteSync(recursive: true));

  Future<(HiveImpl, Box<dynamic>)> open([CompactionStrategy? strategy]) async {
    final hive = HiveImpl()..init(dir.path);
    return (
      hive,
      await hive.openBox<dynamic>('b',
          compactionStrategy: strategy ?? (_, __) => false)
    );
  }

  test('a put that fails during a compaction leaves the old value on disk',
      () async {
    final (hive, box) = await open();
    await box.put(0, 'old');
    await box.put(0, 'saved'); // one dead record, so compact() has work
    final compacted = box.compact();
    // No adapter for Object: the put throws and changes nothing.
    await expectLater(box.put(0, Object()), throwsA(isA<HiveError>()));
    await compacted;
    expect(box.get(0), 'saved');
    await hive.close();

    final (hive2, box2) = await open();
    final reopened = box2.get(0);
    await hive2.close();
    expect(reopened, 'saved');
  });

  // In a process without asserts, as a release build is: with them the second
  // compact() trips an assert in BufferedFileReader.skip instead.
  test('the next compaction after that keeps the other keys', () async {
    final script = File('${dir.path}/main.dart')..writeAsStringSync('''
import 'package:hive_ce/hive_ce.dart';

Future<void> main(List<String> args) async {
  Hive.init(args.single);
  var box = await Hive.openBox<dynamic>('b');
  await box.put(0, 'old');
  await box.put(0, 'saved');
  for (var i = 1; i < 20; i++) {
    await box.put(i, 'value \$i');
  }
  final compacted = box.compact();
  await box.put(0, Object()).catchError((_) {});
  await compacted;
  await box.put(1, 'new');
  await box.compact();
  await box.close();
  box = await Hive.openBox<dynamic>('b');
  print('keys: \${box.length}');
  await box.close();
}
''');
    final packages = File('.dart_tool/package_config.json').absolute.path;
    final result = await Process.run(Platform.resolvedExecutable,
        ['--packages=$packages', script.path, dir.path]);
    expect(result.stderr, isEmpty);
    expect(result.stdout, contains('keys: 20'));
  });

  test('killed between a compaction and a queued put, the old value is there',
      () async {
    final disk = Disk(dir);
    await disk.run(() async {
      final (hive, box) = await open();
      await box.put(0, 'old');
      await box.put(0, 'saved');
      await Future.wait([box.compact(), box.put(0, 'new')]);
      await hive.close();
    });
    final renamed = disk.journal.indexWhere((op) => op is RenameOp) + 1;
    final image = Disk.materialize(disk.imageAt(renamed));
    final hive = HiveImpl()..init(image.path);
    final got = (await hive.openBox<dynamic>('b')).get(0);
    await hive.close();
    image.deleteSync(recursive: true);
    expect(got, 'saved');
  });
}
