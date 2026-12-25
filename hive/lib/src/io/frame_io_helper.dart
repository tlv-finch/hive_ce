import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:hive_ce/hive_ce.dart';
import 'package:hive_ce/src/binary/binary_reader_impl.dart';
import 'package:hive_ce/src/binary/frame_helper.dart';
import 'package:hive_ce/src/box/keystore.dart';
import 'package:hive_ce/src/io/buffered_file_reader.dart';
import 'package:hive_ce/src/registry/type_registry_impl.dart';
import 'package:meta/meta.dart';

/// Not part of public API
class FrameIoHelper extends FrameHelper {
  /// Not part of public API
  @visibleForTesting
  Future<RandomAccessFile> openFile(String path) {
    return File(path).open();
  }

  /// Not part of public API
  @visibleForTesting
  Future<List<int>> readFile(String path) {
    return File(path).readAsBytes();
  }

  /// Like [framesFromFile], but does not read the values
  Future<int> keysFromFile(
    String path,
    Keystore keystore,
    HiveCipher? cipher,
    int? keyCrc, {
    void Function()? onDamage,
  }) async {
    final raf = await openFile(path);
    final fileReader = BufferedFileReader(raf);
    try {
      return await _KeyReader(fileReader, await raf.length())
          .readKeys(keystore, cipher, keyCrc, onDamage);
    } finally {
      await raf.close();
    }
  }

  /// See [framesFromBytes]
  Future<int> framesFromFile(
    String path,
    Keystore keystore,
    TypeRegistry registry,
    HiveCipher? cipher,
    int? keyCrc, {
    bool verbatim = false,
    void Function()? onDamage,
  }) async {
    final bytes = await readFile(path);
    return framesFromBytes(
      bytes as Uint8List,
      keystore,
      registry,
      cipher,
      keyCrc,
      verbatim: verbatim,
      onDamage: onDamage,
    );
  }
}

class _KeyReader {
  /// How much is loaded into memory to find the next intact frame
  static const _maxSearchedBytes = 256 * 1024 * 1024;

  final BufferedFileReader fileReader;
  final int fileLength;

  late BinaryReaderImpl _reader;

  _KeyReader(this.fileReader, this.fileLength);

  Future<int> readKeys(
    Keystore keystore,
    HiveCipher? cipher,
    int? keyCrc,
    void Function()? onDamage,
  ) async {
    while (true) {
      final offset = await _readIntactKeys(keystore, cipher, keyCrc);
      if (offset == -1 || onDamage == null) return offset;

      final available = await fileReader
          .loadBytes(min(fileLength - offset, _maxSearchedBytes));
      final bytes = fileReader.peekBytes(available);
      final next = FrameHelper.findFrame(bytes, 0, cipher, keyCrc);
      if (next == -1) return offset;
      onDamage();
      fileReader.skip(next);
    }
  }

  Future<int> _readIntactKeys(
    Keystore keystore,
    HiveCipher? cipher,
    int? keyCrc,
  ) async {
    await _load(4);
    while (true) {
      final frameOffset = fileReader.offset;

      if (_reader.availableBytes < 4) {
        final available = await _load(4);
        if (available == 0) {
          break;
        } else if (available < 4) {
          return frameOffset;
        }
      }

      final frameLength = _reader.peekUint32();
      // The length is damaged. Do not try to allocate that much memory.
      if (frameLength > fileLength - frameOffset) return frameOffset;
      if (_reader.availableBytes < frameLength) {
        final available = await _load(frameLength);
        if (available < frameLength) return frameOffset;
      }

      final frame = _reader.readFrame(
        cipher: cipher,
        keyCrc: keyCrc,
        lazy: true,
        frameOffset: frameOffset,
      );
      if (frame == null) return frameOffset;

      keystore.insert(frame, notify: false);

      fileReader.skip(frameLength);
    }

    return -1;
  }

  Future<int> _load(int bytes) async {
    final loadedBytes = await fileReader.loadBytes(bytes);
    final buffer = fileReader.peekBytes(loadedBytes);
    _reader = BinaryReaderImpl(buffer, TypeRegistryImpl.nullImpl);

    return loadedBytes;
  }
}
