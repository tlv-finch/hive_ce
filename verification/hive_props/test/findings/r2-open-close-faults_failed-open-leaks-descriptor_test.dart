@Tags(['finding'])
library;

import 'dart:ffi';
import 'dart:io';

import 'package:hive_ce/src/hive_impl.dart';
import 'package:test/test.dart';

@Native<Int32 Function(Int32, Int32)>(symbol: 'fcntl')
external int _fcntl(int fd, int cmd);

const _fGetFd = 1;
int openDescriptors() =>
    [for (var i = 0; i < 4096; i++) _fcntl(i, _fGetFd)].where((r) => r != -1).length;

/// StorageBackendVm.open opens the file for reading, then for writing. When
/// the second open fails nothing closes the first. Here it fails with EACCES;
/// EMFILE (the process is at its descriptor limit) does the same.
void main() {
  test('a failed open gives back its descriptors', () async {
    final dir = Directory.systemTemp.createTempSync('hive_fd_');
    addTearDown(() => dir.deleteSync(recursive: true));
    final file = File('${dir.path}/b.hive')..createSync();
    Process.runSync('chmod', ['444', file.path]);
    final hive = HiveImpl()..init(dir.path);

    final before = openDescriptors();
    for (var i = 0; i < 100; i++) {
      await expectLater(
          hive.openBox<dynamic>('b'), throwsA(isA<FileSystemException>()));
    }
    await Future<void>.delayed(const Duration(milliseconds: 200));
    expect(openDescriptors() - before, lessThan(20),
        reason: 'descriptors still open after 100 failed opens');
  }, testOn: 'mac-os || linux');
}
