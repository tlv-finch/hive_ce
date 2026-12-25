/// A pass-through `dart:io` layer that journals every change Hive makes to
/// its files, so a test can rebuild the disk as it was at any instant (a
/// crash), and can make chosen operations fail.
///
/// Files really are written, to a temporary directory: reads, positions and
/// locks behave as the OS does them.
library;

import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

/// One change to the disk, in the order the OS saw it.
sealed class DiskOp {
  DiskOp(this.path);
  final String path;
}

final class CreateOp extends DiskOp {
  CreateOp(super.path, {required this.truncate});
  final bool truncate;
  @override
  String toString() => 'create($path${truncate ? ', truncate' : ''})';
}

final class WriteOp extends DiskOp {
  WriteOp(super.path, this.position, this.bytes);
  final int position;
  final Uint8List bytes;
  @override
  String toString() => 'write($path @$position +${bytes.length})';
}

final class TruncateOp extends DiskOp {
  TruncateOp(super.path, this.length);
  final int length;
  @override
  String toString() => 'truncate($path, $length)';
}

final class RenameOp extends DiskOp {
  RenameOp(super.path, this.to);
  final String to;
  @override
  String toString() => 'rename($path -> $to)';
}

final class DeleteOp extends DiskOp {
  DeleteOp(super.path);
  @override
  String toString() => 'delete($path)';
}

/// Changes nothing; marks what an fsync made stable.
final class FlushOp extends DiskOp {
  FlushOp(super.path);
  @override
  String toString() => 'flush($path)';
}

/// The operations a [FaultHook] sees.
enum IoCall {
  open,
  create,
  write,
  truncate,
  rename,
  delete,
  flush,
  read,
  close
}

/// Decides whether a call fails. Null lets it through; for [IoCall.write], a
/// value of n writes n bytes first, then throws ENOSPC; for other calls any
/// value throws without doing anything.
typedef FaultHook = int? Function(IoCall call, String path, int length);

/// The journaled disk. Paths in the journal are relative to [root].
class Disk {
  Disk(this.root);

  final Directory root;
  final List<DiskOp> journal = [];
  FaultHook? fault;

  static Disk temp() =>
      Disk(Directory.systemTemp.createTempSync('hive_props_'));

  /// Runs [body] with every file under [root] journaled.
  Future<T> run<T>(Future<T> Function() body) =>
      IOOverrides.runWithIOOverrides(body, _Overrides(this));

  /// Journals the whole process instead, for tests whose calls span zones
  /// (a Hegel rule body has its own). Undone by [dispose].
  void install() => IOOverrides.global = _Overrides(this);

  bool owns(String path) => path.startsWith(root.path);
  String rel(String path) => path.substring(root.path.length + 1);

  void check(IoCall call, String path) {
    if (fault?.call(call, rel(path), 0) != null) throw enospc(path);
  }

  static FileSystemException enospc(String path) => FileSystemException(
      'injected failure', path, const OSError('No space left on device', 28));

  void dispose() {
    IOOverrides.global = null;
    if (root.existsSync()) root.deleteSync(recursive: true);
  }

  /// The files after the first [ops] operations, plus the first [tornBytes]
  /// bytes of the next one when it is a write.
  Map<String, Uint8List> imageAt(int ops, {int tornBytes = 0}) {
    final files = <String, Uint8List>{};
    void apply(DiskOp op) {
      switch (op) {
        case CreateOp():
          if (op.truncate || !files.containsKey(op.path)) {
            files[op.path] = Uint8List(0);
          }
        case WriteOp():
          final old = files[op.path] ?? Uint8List(0);
          final end = op.position + op.bytes.length;
          final next = Uint8List(end > old.length ? end : old.length)
            ..setAll(0, old)
            ..setAll(op.position, op.bytes);
          files[op.path] = next;
        case TruncateOp():
          final old = files[op.path] ?? Uint8List(0);
          final next = Uint8List(op.length);
          final n = old.length < op.length ? old.length : op.length;
          next.setRange(0, n, old);
          files[op.path] = next;
        case RenameOp():
          files[op.to] = files.remove(op.path)!;
        case DeleteOp():
          files.remove(op.path);
        case FlushOp():
      }
    }

    journal.take(ops).forEach(apply);
    if (tornBytes > 0 && ops < journal.length) {
      final next = journal[ops];
      if (next is WriteOp) {
        final n = tornBytes < next.bytes.length ? tornBytes : next.bytes.length;
        apply(WriteOp(
            next.path, next.position, Uint8List.sublistView(next.bytes, 0, n)));
      }
    }
    return files;
  }

  /// Writes [image] to a fresh directory.
  static Directory materialize(Map<String, Uint8List> image) {
    final dir = Directory.systemTemp.createTempSync('hive_crash_');
    image.forEach((path, bytes) {
      File('${dir.path}/$path')
        ..createSync(recursive: true)
        ..writeAsBytesSync(bytes);
    });
    return dir;
  }
}

base class _Overrides extends IOOverrides {
  _Overrides(this.disk);
  final Disk disk;

  @override
  File createFile(String path) {
    final real = super.createFile(path);
    return disk.owns(path) ? _File(disk, real) : real;
  }
}

/// Only what Hive calls; anything else throws, so a new call is noticed.
class _File implements File {
  _File(this.disk, this.real);
  final Disk disk;
  final File real;

  @override
  String get path => real.path;
  @override
  Future<bool> exists() => real.exists();
  @override
  bool existsSync() => real.existsSync();
  @override
  Future<int> length() => real.length();
  @override
  Future<Uint8List> readAsBytes() {
    disk.check(IoCall.read, path);
    return real.readAsBytes();
  }

  @override
  Uint8List readAsBytesSync() => real.readAsBytesSync();
  @override
  String readAsStringSync({Encoding encoding = utf8}) =>
      real.readAsStringSync(encoding: encoding);

  @override
  Future<File> create({bool recursive = false, bool exclusive = false}) async {
    disk.check(IoCall.create, path);
    await real.create(recursive: recursive, exclusive: exclusive);
    disk.journal.add(CreateOp(disk.rel(path), truncate: false));
    return this;
  }

  @override
  Future<FileSystemEntity> delete({bool recursive = false}) async {
    disk.check(IoCall.delete, path);
    await real.delete(recursive: recursive);
    disk.journal.add(DeleteOp(disk.rel(path)));
    return this;
  }

  @override
  Future<File> rename(String newPath) async {
    disk.check(IoCall.rename, path);
    final renamed = await real.rename(newPath);
    disk.journal.add(RenameOp(disk.rel(path), disk.rel(newPath)));
    return _File(disk, renamed);
  }

  @override
  Future<RandomAccessFile> open({FileMode mode = FileMode.read}) async {
    disk.check(IoCall.open, path);
    final raf = await real.open(mode: mode);
    if (mode != FileMode.read) {
      disk.journal.add(CreateOp(disk.rel(path),
          truncate: mode == FileMode.write || mode == FileMode.writeOnly));
    }
    return _Raf(disk, raf);
  }

  @override
  dynamic noSuchMethod(Invocation invocation) =>
      throw UnimplementedError('File.${invocation.memberName}');
}

class _Raf implements RandomAccessFile {
  _Raf(this.disk, this.real);
  final Disk disk;
  final RandomAccessFile real;

  @override
  String get path => real.path;
  @override
  Future<int> length() => real.length();
  @override
  Future<int> position() => real.position();

  @override
  Future<RandomAccessFile> setPosition(int position) async {
    await real.setPosition(position);
    return this;
  }

  @override
  Future<Uint8List> read(int count) {
    disk.check(IoCall.read, path);
    return real.read(count);
  }

  @override
  Uint8List readSync(int count) {
    disk.check(IoCall.read, path);
    return real.readSync(count);
  }

  @override
  int positionSync() => real.positionSync();
  @override
  int lengthSync() => real.lengthSync();

  @override
  void writeFromSync(List<int> buffer, [int start = 0, int? end]) {
    final bytes = Uint8List.fromList(buffer.sublist(start, end));
    final cut = disk.fault?.call(IoCall.write, disk.rel(path), bytes.length);
    final position = real.positionSync();
    final n = cut == null ? bytes.length : cut.clamp(0, bytes.length);
    real.writeFromSync(bytes, 0, n);
    if (n > 0 || cut == null) {
      disk.journal.add(WriteOp(
          disk.rel(path), position, Uint8List.sublistView(bytes, 0, n)));
    }
    if (cut != null) throw Disk.enospc(path);
  }

  @override
  Future<int> readInto(List<int> buffer, [int start = 0, int? end]) {
    disk.check(IoCall.read, path);
    return real.readInto(buffer, start, end);
  }

  @override
  Future<RandomAccessFile> writeFrom(List<int> buffer,
      [int start = 0, int? end]) async {
    final bytes = Uint8List.fromList(buffer.sublist(start, end));
    final cut = disk.fault?.call(IoCall.write, disk.rel(path), bytes.length);
    final position = await real.position();
    final n = cut == null ? bytes.length : cut.clamp(0, bytes.length);
    await real.writeFrom(bytes, 0, n);
    if (n > 0 || cut == null) {
      disk.journal.add(WriteOp(
          disk.rel(path), position, Uint8List.sublistView(bytes, 0, n)));
    }
    if (cut != null) throw Disk.enospc(path);
    return this;
  }

  @override
  void writeStringSync(String string, {Encoding encoding = utf8}) {
    final position = real.positionSync();
    real.writeStringSync(string, encoding: encoding);
    disk.journal.add(WriteOp(
        disk.rel(path), position, Uint8List.fromList(encoding.encode(string))));
  }

  @override
  Future<RandomAccessFile> truncate(int length) async {
    disk.check(IoCall.truncate, path);
    await real.truncate(length);
    disk.journal.add(TruncateOp(disk.rel(path), length));
    return this;
  }

  @override
  Future<RandomAccessFile> flush() async {
    disk.check(IoCall.flush, path);
    // No real fsync: it is slow and only the journal is ever "crashed".
    disk.journal.add(FlushOp(disk.rel(path)));
    return this;
  }

  @override
  void flushSync() {
    disk.journal.add(FlushOp(disk.rel(path)));
  }

  @override
  Future<RandomAccessFile> lock(
      [FileLock mode = FileLock.exclusive, int start = 0, int end = -1]) async {
    await real.lock(mode, start, end);
    return this;
  }

  @override
  Future<void> close() {
    disk.check(IoCall.close, path);
    return real.close();
  }

  @override
  dynamic noSuchMethod(Invocation invocation) =>
      throw UnimplementedError('RandomAccessFile.${invocation.memberName}');
}
