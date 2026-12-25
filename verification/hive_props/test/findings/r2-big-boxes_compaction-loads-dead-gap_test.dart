// F2, M5: compaction reads each run of dead records into memory as one block,
// only to throw it away, so the more a box needs compacting the more memory it
// takes. Past 2 GB the read itself is refused.
@Tags(['finding'])
library;

import 'dart:io';
import 'dart:typed_data';

import 'package:hive_ce/src/backend/vm/storage_backend_vm.dart';
import 'package:hive_ce/src/box/box_base_impl.dart';
import 'package:hive_ce/src/hive_impl.dart';
import 'package:test/test.dart';

/// Passes reads through, noting the largest buffer Hive asked to fill.
class _Reads implements RandomAccessFile {
  _Reads(this.real);
  final RandomAccessFile real;
  int largest = 0;

  @override
  Future<int> readInto(List<int> buffer, [int start = 0, int? end]) {
    final n = (end ?? buffer.length) - start;
    if (n > largest) largest = n;
    return real.readInto(buffer, start, end);
  }

  @override
  Future<RandomAccessFile> setPosition(int position) =>
      real.setPosition(position);
  @override
  Future<void> close() => real.close();
  @override
  dynamic noSuchMethod(Invocation i) => throw UnimplementedError('$i');
}

void main() {
  test('compaction needs no more memory than its largest live record', () async {
    final dir = Directory.systemTemp.createTempSync('hive_f_');
    addTearDown(() => dir.deleteSync(recursive: true));
    final hive = HiveImpl()..init(dir.path);
    addTearDown(hive.close);
    final box = await hive.openLazyBox<dynamic>('b',
        compactionStrategy: (_, __) => false);
    await box.put('first', 1);
    // One value rewritten 40 times: 20 MB of dead records in a row.
    for (var i = 0; i < 40; i++) {
      await box.put('hot', Uint8List(500000));
    }
    await box.put('hot', 2);

    final backend = (box as BoxBaseImpl).backend as StorageBackendVm;
    final reads = _Reads(backend.readRaf);
    backend.readRaf = reads;
    await box.compact();

    expect(await box.get('hot'), 2);
    // Both live records are under 100 bytes; the normal buffer is 64,000.
    expect(reads.largest, lessThan(1 << 20));
  });
}
