// K2: on POSIX, Hive's lock is an fcntl lock, which the OS drops when the
// process closes ANY descriptor of the file. Copying the box's folder (a
// backup) reads b.lock, so from then on another process can open the box.
@Skip('Not fixed: POSIX drops all locks of a process when it closes any handle of the file.')
@Tags(['finding'])
@TestOn('mac-os || linux')
library;

import 'dart:io';

import 'package:hive_ce/src/hive_impl.dart';
import 'package:test/test.dart';

void main() {
  late Directory dir;
  setUp(() => dir = Directory.systemTemp.createTempSync('swap_f_'));
  tearDown(() => dir.deleteSync(recursive: true));

  /// Whether another process can take the box's lock.
  Future<bool> otherProcessCanLock() async {
    final script = File('${dir.path}/other.dart')
      ..writeAsStringSync('''
import 'dart:io';
void main(List<String> a) {
  final f = File(a[0]).openSync(mode: FileMode.append);
  try {
    f.lockSync();
    print('LOCKED');
  } on FileSystemException {
    print('REFUSED');
  }
}
''');
    final r = await Process.run(
        Platform.resolvedExecutable, [script.path, '${dir.path}/b.lock']);
    final out = '${r.stdout}'.trim();
    expect(out, anyOf('LOCKED', 'REFUSED'), reason: '${r.stderr}');
    return out == 'LOCKED';
  }

  for (final backup in [false, true]) {
    test('the box stays locked${backup ? ' after a backup' : ' (control)'}',
        () async {
      final hive = HiveImpl()..init(dir.path);
      final box = await hive.openBox<dynamic>('b');
      await box.put('a', 1);
      if (backup) {
        for (final f in dir.listSync().whereType<File>().toList()) {
          f.readAsBytesSync();
        }
      }
      final taken = await otherProcessCanLock();
      await hive.close();
      expect(taken, isFalse, reason: 'another process locked an open box');
    });
  }
}
