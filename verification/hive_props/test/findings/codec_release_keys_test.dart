// C2. Hive checks keys only inside `assert(assertKey(key))` (binary/frame.dart
// :27, :36, :44), so a release build checks nothing. writeKey then stores the
// key's byte count in one byte and an int key in four, and either wraps.
@Tags(['finding'])
library;

import 'dart:io';

import 'package:test/test.dart';

const _program = r'''
import 'package:hive_ce/hive_ce.dart';
import 'package:hive_ce/src/hive_impl.dart';

Future<void> main(List<String> args) async {
  var hive = HiveImpl()..init(args[0]);
  var box = await hive.openBox<dynamic>('b');
  await box.put('kept', 'old data');
  final key = args[1] == 'long' ? 'k' * 300 : int.parse(args[1]);
  try {
    await box.put(key, 'v');
  } on HiveError {
    print('rejected');
    return;
  }
  await hive.close();
  hive = HiveImpl()..init(args[0]);
  try {
    box = await hive.openBox<dynamic>('b');
    final same = box.get('kept') == 'old data' && box.get(key) == 'v' && box.length == 2;
    print(same ? 'stored' : 'reopened with keys ${box.keys.toList()}');
  } catch (e) {
    print('box does not open: ${'$e'.split('\n').first}');
  }
  await hive.close();
}
''';

void main() {
  // `dart file.dart` runs without asserts, as a Flutter release build does.
  for (final key in ['long', '-1', '4294967296', '1766600000000']) {
    test('without asserts, key $key is rejected or kept', () async {
      final dir = Directory.systemTemp.createTempSync('codec_keys');
      addTearDown(() => dir.deleteSync(recursive: true));
      final program = File('${dir.path}/p.dart')..writeAsStringSync(_program);
      final run = await Process.run(Platform.resolvedExecutable, [
        '--packages=.dart_tool/package_config.json',
        program.path,
        dir.path,
        key,
      ]);
      expect('${run.stdout}'.trim(), anyOf('rejected', 'stored'),
          reason: '${run.stderr}');
    });
  }
}
