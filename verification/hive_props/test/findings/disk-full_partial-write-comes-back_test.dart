// F1: writeFrames does not cut off what a failed write left in the file. Whole
// records of the failed putAll sit behind the next write and are read back.
@Tags(['finding'])
library;

import 'dart:io';

import 'package:hive_ce/hive_ce.dart';
import 'package:hive_props/disk.dart';
import 'package:hive_props/harness.dart';
import 'package:test/test.dart';

/// The next write to the box file puts [bytes] bytes down, then gets ENOSPC.
void failNextWrite(Disk disk, int bytes) {
  disk.fault = (call, path, length) {
    if (call != IoCall.write || path != 'b.hive') return null;
    disk.fault = null;
    return bytes;
  };
}

void main() {
  test('a completed put is not undone by an earlier failed putAll', () async {
    final disk = Disk.temp();
    addTearDown(disk.dispose);
    await disk.run(() async {
      var (hive, box) = await openBox(disk.root.path, const BoxConfig());
      // Records for a, b and c are 20 bytes each. The disk fills inside c.
      failNextWrite(disk, 45);
      await expectLater(box.putAll({'a': 1, 'b': 1, 'c': 1}),
          throwsA(isA<FileSystemException>()));
      expect(await contents(box), isEmpty);
      await box.put('b', 2); // space is back; overwrites the record of a
      await hive.close();
      (hive, box) = await openBox(disk.root.path, const BoxConfig());
      final got = await contents(box);
      await hive.close();
      expect(got, {'b': 2});
    });
  });

  test('a failed deleteAll deletes nothing', () async {
    final disk = Disk.temp();
    addTearDown(disk.dispose);
    await disk.run(() async {
      var (hive, box) = await openBox(disk.root.path, const BoxConfig());
      await box.putAll({'a': 1, 'b': 1});
      failNextWrite(disk, 15); // the 11-byte delete of a, then 4 bytes
      await expectLater(
          box.deleteAll(['a', 'b']), throwsA(isA<FileSystemException>()));
      expect(await contents(box), {'a': 1, 'b': 1});
      await hive.close();
      (hive, box) = await openBox(disk.root.path, const BoxConfig());
      final got = await contents(box);
      await hive.close();
      expect(got, {'a': 1, 'b': 1});
    });
  });
}
