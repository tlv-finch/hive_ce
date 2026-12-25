// C5. Opening a lazy box, _KeyReader (io/frame_io_helper.dart:90) asks for as
// many bytes as the length field says, and BufferedFileReader.loadBytes
// (io/buffered_file_reader.dart:73) allocates them without looking at the
// file's size. A flip in the field's top byte asks for up to 4 GB. The open
// dies of it, every time, before recovery can cut the bad record off.
@Tags(['finding'])
library;

import 'dart:io';

import 'package:test/test.dart';

const _program = r'''
import 'dart:io';
import 'package:hive_ce/src/hive_impl.dart';

Future<void> main(List<String> args) async {
  var hive = HiveImpl()..init(args[0]);
  var box = await hive.openLazyBox<dynamic>('b');
  await box.put('a', 1);
  final second = File('${args[0]}/b.hive').lengthSync();
  await box.put('b', 2);
  await hive.close();

  final file = File('${args[0]}/b.hive');
  final bytes = file.readAsBytesSync();
  bytes[second + 3] ^= 0x80; // the top bit of record 2's length
  file.writeAsBytesSync(bytes);

  hive = HiveImpl()..init(args[0]);
  try {
    box = await hive.openLazyBox<dynamic>('b');
    print('opened with ${box.keys.toList()}');
  } catch (e) {
    print('open threw: $e');
  }
  exit(0);
}
''';

void main() {
  test('a flipped bit in a length field does not stop a lazy open', () async {
    final dir = Directory.systemTemp.createTempSync('codec_oom');
    addTearDown(() => dir.deleteSync(recursive: true));
    final program = File('${dir.path}/p.dart')..writeAsStringSync(_program);
    // A 1 GB heap, as Flutter sets one from the size of an Android device.
    final run = await Process.run(Platform.resolvedExecutable, [
      '--old_gen_heap_size=1024',
      '--packages=.dart_tool/package_config.json',
      program.path,
      dir.path,
    ]);
    expect('${run.stdout}', contains('opened with [a]'),
        reason: '${run.stderr}');
  });
}
