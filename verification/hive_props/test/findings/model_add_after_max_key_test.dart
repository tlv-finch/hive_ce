// M3: the key range is only checked inside an assert. In a release build,
// add() after key 0xFFFFFFFF hands out 0x100000000, which is stored as key 0
// and replaces the entry there. (With asserts on, add() throws instead.)
@Tags(['finding'])
library;

import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:test/test.dart';

const _program = r'''
import 'dart:io';
import 'package:hive_ce/src/hive_impl.dart';

void main(List<String> args) async {
  final hive = HiveImpl()..init(args.single);
  var box = await hive.openBox<String>('b');
  await box.put(0, 'zero');
  await box.put(0xFFFFFFFF, 'last');
  try {
    await box.add('new');
  } catch (_) {
    // Refusing is fine; the other entries must survive.
  }
  await box.close();
  box = await hive.openBox<String>('b');
  stdout.write(box.get(0));
  await hive.close();
}
''';

void main() {
  test('add never overwrites a live entry when asserts are off', () async {
    final dir = Directory.systemTemp.createTempSync('hive_model_');
    addTearDown(() => dir.deleteSync(recursive: true));
    final program = File(p.join(dir.path, 'main.dart'))
      ..writeAsStringSync(_program);
    // `dart file` runs without asserts, as a release build does.
    final result = await Process.run(Platform.resolvedExecutable, [
      '--packages=${p.absolute('.dart_tool', 'package_config.json')}',
      program.path,
      dir.path,
    ]);
    expect(result.exitCode, 0, reason: '${result.stderr}');
    expect(result.stdout, 'zero');
  });
}
