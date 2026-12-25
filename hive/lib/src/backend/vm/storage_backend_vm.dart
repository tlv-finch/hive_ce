import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:hive_ce/hive_ce.dart';
import 'package:hive_ce/src/backend/lock_props.dart';
import 'package:hive_ce/src/backend/storage_backend.dart';
import 'package:hive_ce/src/backend/vm/read_write_sync.dart';
import 'package:hive_ce/src/binary/binary_reader_impl.dart';
import 'package:hive_ce/src/binary/binary_writer_impl.dart';
import 'package:hive_ce/src/binary/frame.dart';
import 'package:hive_ce/src/box/keystore.dart';
import 'package:hive_ce/src/io/buffered_file_reader.dart';
import 'package:hive_ce/src/io/buffered_file_writer.dart';
import 'package:hive_ce/src/io/frame_io_helper.dart';
import 'package:hive_ce/src/util/logger.dart';
import 'package:meta/meta.dart';

/// Storage backend for the Dart VM
class StorageBackendVm extends StorageBackend {
  final File _file;
  final File _lockFile;
  final bool _crashRecovery;
  final HiveCipher? _cipher;
  final int? _keyCrc;
  final FrameIoHelper _frameHelper;

  final ReadWriteSync _sync;

  /// Not part of public API
  ///
  /// Not `late final` for testing
  @visibleForTesting
  late RandomAccessFile readRaf;

  /// Not part of public API
  ///
  /// Not `late final` for testing
  @visibleForTesting
  late RandomAccessFile writeRaf;

  /// Not part of public API
  @visibleForTesting
  RandomAccessFile? lockRaf;

  /// Not part of public API
  @visibleForTesting
  var writeOffset = 0;

  /// Not part of public API
  @visibleForTesting
  late final TypeRegistry registry;

  /// Finds the box file and cleans up around it. Runs once the lock is held.
  final Future<File> Function()? _prepare;

  /// Whether [readRaf] and [writeRaf] are closed while the box is open, because
  /// they were not opened yet or could not be reopened after a compaction.
  var _filesClosed = false;

  Future<void>? _reopening;

  var _closed = false;

  /// Whether bytes of a failed write may be left behind [writeOffset]
  var _dirtyTail = false;

  /// Everything before this offset has reached the storage device
  var _syncedOffset = 0;

  var _syncFailed = false;

  /// Not part of public API
  StorageBackendVm(
    this._file,
    this._lockFile,
    this._crashRecovery,
    this._cipher,
    this._keyCrc, {
    Future<File> Function()? prepare,
  })  : _frameHelper = FrameIoHelper(),
        _sync = ReadWriteSync(),
        _prepare = prepare,
        _filesClosed = prepare != null;

  /// Not part of public API
  StorageBackendVm.debug(
    this._file,
    this._lockFile,
    this._crashRecovery,
    this._cipher,
    this._keyCrc,
    this._frameHelper,
    this._sync,
  ) : _prepare = null;

  @override
  String get path => _file.path;

  @override
  var supportsCompaction = true;

  /// Not part of public API
  Future open() async {
    final readRaf = await _file.open();
    RandomAccessFile? writeRaf;
    try {
      writeRaf = await _file.open(mode: FileMode.writeOnlyAppend);
      writeOffset = await writeRaf.length();
    } catch (_) {
      await readRaf.close();
      await writeRaf?.close();
      rethrow;
    }
    this.readRaf = readRaf;
    this.writeRaf = writeRaf;
    _filesClosed = false;
  }

  /// Repairs what an earlier failure left behind
  Future<void> _ready({bool forWrite = false}) async {
    if (_closed) throw HiveError('Box has already been closed.');
    if (_filesClosed) {
      await (_reopening ??= _reopen().whenComplete(() => _reopening = null));
    }
    if (forWrite && _dirtyTail) {
      await writeRaf.truncate(writeOffset);
      await writeRaf.setPosition(writeOffset);
      _dirtyTail = false;
    }
  }

  Future<void> _reopen() async {
    final offset = writeOffset;
    await open();
    writeOffset = offset;
    await writeRaf.setPosition(offset);
  }

  /// The lock file is kept when the box is closed. Deleting it would let two
  /// processes in if another one had already opened it.
  Future<void> _acquireLock({required bool isolated}) async {
    final exists = _lockFile.existsSync();
    final RandomAccessFile raf;
    try {
      // Do not truncate an existing file, writing it again needs free space
      raf = await _lockFile.open(
        mode: exists ? FileMode.append : FileMode.write,
      );
    } on FileSystemException catch (e) {
      if (!_isOutOfSpace(e)) rethrow;
      Logger.w('Opening box without a lock: $e');
      return;
    }

    try {
      await raf.lock();
    } catch (_) {
      await raf.close();
      rethrow;
    }
    lockRaf = raf;

    try {
      if (exists) {
        // Do not open the file again to read it, closing any handle of a file
        // releases all locks this process has on it
        await raf.setPosition(0);
        _checkIsolation(await raf.read(await raf.length()), isolated);
        await raf.truncate(0);
        await raf.setPosition(0);
      }
      raf.writeStringSync(jsonEncode(LockProps(isolated: isolated)));
      raf.flushSync();
    } on FileSystemException catch (e) {
      // The content is only used for a warning
      Logger.w('Could not write lock file: $e');
    }
  }

  void _checkIsolation(List<int> content, bool isolated) {
    late final LockProps props;
    try {
      props = LockProps.fromJson(jsonDecode(utf8.decode(content)));
    } catch (_) {
      props = LockProps();
    }
    if (Logger.unmatchedIsolationWarning && props.isolated && !isolated) {
      Logger.w(HiveWarning.unmatchedIsolation);
    }
  }

  static bool _isOutOfSpace(FileSystemException e) {
    final code = e.osError?.errorCode;
    if (Platform.isWindows) return code == 112 || code == 39;
    // ENOSPC, EROFS, EDQUOT
    return code == 28 || code == 30 || code == (Platform.isLinux ? 122 : 69);
  }

  @override
  Future<void> initialize(
    TypeRegistry registry,
    Keystore keystore,
    bool lazy, {
    bool isolated = false,
  }) async {
    this.registry = registry;

    await _acquireLock(isolated: isolated);

    final prepare = _prepare;
    if (prepare != null) {
      await prepare();
      await open();
    }

    var isDamaged = false;
    final onDamage = _crashRecovery ? () => isDamaged = true : null;
    int recoveryOffset;
    if (!lazy) {
      recoveryOffset = await _frameHelper.framesFromFile(
        path,
        keystore,
        registry,
        _cipher,
        _keyCrc,
        verbatim: isolated,
        onDamage: onDamage,
      );
    } else {
      recoveryOffset = await _frameHelper.keysFromFile(
        path,
        keystore,
        _cipher,
        _keyCrc,
        onDamage: onDamage,
      );
    }

    if (recoveryOffset != -1) {
      if (recoveryOffset == 0 && await _hasCompleteFirstFrame()) {
        throw HiveError(
          'Could not read the box. The encryption cipher may be wrong or the '
          'box may be corrupted.',
        );
      }

      if (await _hasOtherKey(recoveryOffset)) {
        throw HiveError('Could not read the box. The encryption key is wrong.');
      }

      if (_crashRecovery) {
        Logger.i('Recovering corrupted box.');
        await writeRaf.truncate(recoveryOffset);
        await writeRaf.setPosition(recoveryOffset);
        writeOffset = recoveryOffset;
      } else {
        throw HiveError('Wrong checksum in hive file. Box may be corrupted.');
      }
    }

    if (isDamaged) {
      Logger.w('Entries of the box "$path" are damaged and have been lost.');
      try {
        // Remove them from the file, other versions of Hive would also drop
        // everything after them
        await compact(keystore.framesForCompaction());
        keystore.resetDeletedEntries();
      } catch (e) {
        Logger.w('Could not remove damaged entries: $e');
      }
    }
  }

  /// Frames that IsolatedHive wrote without a key crc can be read with any key.
  /// If all frames before [offset] are such frames, and only complete ones that
  /// can't be read follow, those were likely written with another key.
  Future<bool> _hasOtherKey(int offset) async {
    if ((_keyCrc ?? 0) == 0) return false;

    var frameCount = 0;
    var frameOffset = offset;
    while (frameOffset < writeOffset) {
      final length = await _readFrameLength(frameOffset);
      if (length < 8) return false;
      frameOffset += length;
      frameCount++;
    }
    // A single one is more likely to be damaged
    if (frameCount < 2 || frameOffset != writeOffset) return false;

    final withoutKey = await _frameHelper.keysFromFile(
      path,
      Keystore.debug(),
      null,
      null,
    );
    return withoutKey == offset;
  }

  /// Returns 0 if the file ends before
  Future<int> _readFrameLength(int offset) async {
    await readRaf.setPosition(offset);
    final header = await readRaf.read(4);
    if (header.length < 4) return 0;
    return ByteData.sublistView(header).getUint32(0, Endian.little);
  }

  /// A crash leaves an incomplete frame, or one that was never written and
  /// reads as zeros. A complete first frame that can't be read likely means a
  /// wrong cipher, and must not be truncated.
  Future<bool> _hasCompleteFirstFrame() async {
    final length = await _readFrameLength(0);
    return length >= 8 && length <= writeOffset;
  }

  @override
  Future<dynamic> readValue(Frame frame, {bool verbatim = false}) {
    return _sync.syncRead(() async {
      await _ready();
      await readRaf.setPosition(frame.offset);

      final bytes = await readRaf.read(frame.length!);

      final reader = BinaryReaderImpl(bytes, registry);
      final readFrame = reader.readFrame(
        cipher: _cipher,
        keyCrc: _keyCrc,
        lazy: false,
        verbatim: verbatim,
      );

      if (readFrame == null) {
        throw HiveError(
          'Could not read value from box. Maybe your box is corrupted.',
        );
      }

      return readFrame.value;
    });
  }

  @override
  Future<void> writeFrames(List<Frame> frames, {bool verbatim = false}) {
    return _sync.syncWrite(() async {
      final writer = BinaryWriterImpl(registry);

      for (final frame in frames) {
        frame.length = writer.writeFrame(
          frame,
          cipher: _cipher,
          keyCrc: _keyCrc,
          verbatim: verbatim,
        );
      }

      await _ready(forWrite: true);
      try {
        await writeRaf.writeFrom(writer.toBytes());
      } catch (_) {
        // Records of this write that reached the file must not come back. If
        // this fails, the next write tries again.
        _dirtyTail = true;
        try {
          await _ready(forWrite: true);
        } catch (_) {}
        rethrow;
      }

      for (final frame in frames) {
        frame.offset = writeOffset;
        writeOffset += frame.length!;
      }
    });
  }

  @override
  Future<void> compact(Iterable<Frame> frames) {
    return _sync.syncReadWrite(() async {
      await _ready(forWrite: true);

      final compactFile = File('${path.substring(0, path.length - 5)}.hivec');
      final List<Frame> compactedFrames;
      try {
        compactedFrames = await _writeCompactedFile(compactFile, frames);

        // The box file may have been replaced by a backup. This also fails if
        // the file is gone.
        if (await _file.length() != writeOffset) {
          throw HiveError('Could not compact box: The file has been changed.');
        }

        // The files have to be closed before renaming on some systems
        _filesClosed = true;
        await readRaf.close();
        await writeRaf.close();

        await compactFile.rename(path);
      } catch (_) {
        try {
          await compactFile.delete();
        } catch (_) {}
        try {
          await _ready();
        } catch (_) {}
        rethrow;
      }

      var offset = 0;
      for (final frame in compactedFrames) {
        frame.offset = offset;
        offset += frame.length!;
      }
      writeOffset = offset;
      _syncedOffset = offset;
      _syncFailed = false;

      await _ready();
    });
  }

  /// Copies [frames] to [compactFile] and returns them in their new order
  Future<List<Frame>> _writeCompactedFile(
    File compactFile,
    Iterable<Frame> frames,
  ) async {
    await readRaf.setPosition(0);
    final reader = BufferedFileReader(readRaf);

    final compactRaf = await compactFile.open(mode: FileMode.write);
    try {
      final writer = BufferedFileWriter(compactRaf);

      // Frames that have not been written yet have no offset
      final sortedFrames = frames.where((e) => e.offset != -1).toList()
        ..sort((a, b) => a.offset.compareTo(b.offset));
      for (final frame in sortedFrames) {
        final skip = frame.offset - reader.offset;
        if (skip >= 0 && reader.remainingInBuffer >= skip) {
          reader.skip(skip);
        } else {
          await reader.seekTo(frame.offset);
        }

        final length = frame.length!;
        if (reader.remainingInBuffer < length) {
          if (await reader.loadBytes(length) < length) {
            throw HiveError('Could not compact box: Unexpected EOF.');
          }
        }
        await writer.write(reader.viewBytes(length));
      }
      await writer.flush();
      // Flush to the storage device before the file replaces the box file,
      // otherwise the box can be empty after a power loss
      await compactRaf.flush();
      return sortedFrames;
    } finally {
      await compactRaf.close();
    }
  }

  @override
  Future<void> clear() {
    return _sync.syncReadWrite(() async {
      await _ready();
      await writeRaf.truncate(0);
      writeOffset = 0;
      _syncedOffset = 0;
      _dirtyTail = true;
      try {
        await _ready(forWrite: true);
      } catch (_) {
        // The box has been cleared. The next write tries again.
      }
    });
  }

  /// Closes the files. The lock is still held afterwards.
  Future<void> _closeFiles() async {
    if (_dirtyTail) {
      try {
        await _ready(forWrite: true);
      } catch (_) {}
    }
    _closed = true;
    if (_filesClosed) return;
    _filesClosed = true;
    try {
      await readRaf.close();
    } finally {
      await writeRaf.close();
    }
  }

  Future<void> _releaseLock() async {
    final lockRaf = this.lockRaf;
    this.lockRaf = null;
    if (lockRaf == null) return;
    try {
      await lockRaf.truncate(0);
    } catch (_) {
      // The content is only used for a warning
    }
    await lockRaf.close();
  }

  @override
  Future<void> close() {
    return _sync.syncReadWrite(() async {
      if (_closed) return;
      try {
        await _closeFiles();
      } finally {
        await _releaseLock();
      }
    });
  }

  @override
  Future<void> deleteFromDisk() {
    return _sync.syncReadWrite(() async {
      if (!_closed) await _closeFiles();
      final lockRaf = this.lockRaf;
      this.lockRaf = null;
      await deleteBoxFiles(_file, _lockFile, lockRaf);
    });
  }

  @override
  Future<void> flush() {
    return _sync.syncWrite(() async {
      await _ready();
      try {
        if (_syncFailed) await _rewriteUnsynced();
        await writeRaf.flush();
      } catch (_) {
        _syncFailed = true;
        rethrow;
      }
      _syncFailed = false;
      _syncedOffset = writeOffset;
    });
  }

  /// After a failed flush the system may consider the data written, so that the
  /// next flush succeeds without writing it. Writing it again prevents that.
  Future<void> _rewriteUnsynced() async {
    final raf = await _file.open();
    try {
      var offset = _syncedOffset;
      await raf.setPosition(offset);
      await writeRaf.setPosition(offset);
      while (offset < writeOffset) {
        final bytes = await raf.read(min(64 * 1024, writeOffset - offset));
        if (bytes.isEmpty) break;
        await writeRaf.writeFrom(bytes);
        offset += bytes.length;
      }
    } finally {
      await raf.close();
      await writeRaf.setPosition(writeOffset);
    }
  }
}

/// Deletes a box. Throws if another process has opened it.
///
/// [lockRaf] has to be passed if this process already holds the lock.
Future<void> deleteBoxFiles(
  File file,
  File lockFile, [
  RandomAccessFile? lockRaf,
]) async {
  try {
    if (lockRaf == null && lockFile.existsSync()) {
      lockRaf = await lockFile.open(mode: FileMode.append);
      await lockRaf.lock();
    }
    // A compacted file without a box file would be opened as the box
    final path = file.path;
    await _deleteIfExists(File('${path.substring(0, path.length - 5)}.hivec'));
    await _deleteIfExists(file);
  } finally {
    await lockRaf?.close();
  }
  await _deleteIfExists(lockFile);
}

Future<void> _deleteIfExists(File file) async {
  try {
    await file.delete();
  } on PathNotFoundException {
    // Also thrown by delete() if the file exists but can't be accessed
    try {
      await file.length();
    } on PathNotFoundException {
      return;
    }
  }
}
