import 'dart:math';
import 'dart:typed_data';

import 'package:hive_ce/hive_ce.dart';
import 'package:hive_ce/src/binary/binary_reader_impl.dart';
import 'package:hive_ce/src/binary/frame.dart';
import 'package:hive_ce/src/box/keystore.dart';
import 'package:hive_ce/src/registry/type_registry_impl.dart';

/// Not part of public API
class FrameHelper {
  /// How many bytes [findFrame] reads to check frames that may not be any
  static const _maxUncertainBytes = 64 * 1024 * 1024;

  /// Inserts all frames into the [keystore] and returns -1, or the offset of the
  /// first frame that can't be read. If [onDamage] is given, it is called
  /// instead for damaged frames that intact ones follow.
  int framesFromBytes(
    Uint8List bytes,
    Keystore? keystore,
    TypeRegistry registry,
    HiveCipher? cipher,
    int? keyCrc, {
    bool verbatim = false,
    void Function()? onDamage,
  }) {
    final reader = BinaryReaderImpl(bytes, registry);

    // An unreadable value only matters if no later frame replaces or deletes it
    final unreadable = <Object, (Frame, Object, StackTrace)>{};
    void throwIfUnreadable() {
      for (final (frame, error, stackTrace) in unreadable.values) {
        if (identical(keystore!.get(frame.key), frame)) {
          Error.throwWithStackTrace(error, stackTrace);
        }
      }
    }

    while (reader.availableBytes != 0) {
      final frameOffset = reader.usedBytes;

      final frame = reader.readFrame(
        cipher: cipher,
        keyCrc: keyCrc,
        lazy: false,
        frameOffset: frameOffset,
        verbatim: verbatim,
        onUnreadableValue: (frame, error, stackTrace) =>
            unreadable[frame.key] = (frame, error, stackTrace),
      );
      if (frame == null) {
        final next = onDamage == null
            ? -1
            : findFrame(bytes, frameOffset, cipher, keyCrc);
        if (next == -1) {
          throwIfUnreadable();
          return frameOffset;
        }
        onDamage!();
        reader.skip(next - reader.usedBytes);
        continue;
      }

      keystore!.insert(frame, notify: false);
    }

    throwIfUnreadable();
    return -1;
  }

  /// Returns the offset of the first intact frame after the one at [damaged],
  /// or -1 if there is none
  static int findFrame(
    Uint8List bytes,
    int damaged,
    HiveCipher? cipher,
    int? keyCrc,
  ) {
    final data = ByteData.sublistView(bytes);

    // Returns -1 if there can't be a frame at the offset
    int frameEnd(int offset) {
      final available = bytes.length - offset;
      if (available < 10) return -1;
      final length = data.getUint32(offset, Endian.little);
      final minLength = switch (bytes[offset + 4]) {
        FrameKeyType.uintT => 13,
        FrameKeyType.utf8StringT => 10 + bytes[offset + 5],
        _ => available + 1,
      };
      return length < minLength || length > available ? -1 : offset + length;
    }

    bool isIntact(int offset) {
      final reader = BinaryReaderImpl(
        Uint8List.sublistView(bytes, offset),
        TypeRegistryImpl.nullImpl,
      );
      return reader.readFrame(cipher: cipher, keyCrc: keyCrc, lazy: true) !=
          null;
    }

    final damagedLength =
        bytes.length - damaged < 4 ? 0 : data.getUint32(damaged, Endian.little);
    final damagedEnd = damaged + damagedLength;

    // If another frame starts there, everything before it can only be the value
    // of the damaged frame, or frames that were written after an incomplete one
    final isEndKnown = damagedEnd < bytes.length &&
        damagedLength >= 8 &&
        frameEnd(damagedEnd) != -1 &&
        isIntact(damagedEnd);
    final limit = isEndKnown ? damagedEnd : bytes.length;

    // Returns the end of a byte list, or 0 if there is none at the offset
    int byteListEnd(int offset) =>
        offset + 5 <= bytes.length && bytes[offset] == FrameValueType.byteListT
            ? offset + 5 + data.getUint32(offset + 1, Endian.little)
            : 0;

    // A byte list can be a copy of a box, whose frames must not be restored.
    // Frames before this offset only count if they lead up to the limit, which
    // the ones in a value don't.
    var suspectEnd = isEndKnown ? limit : 0;
    final canContainFrames = cipher == null && (keyCrc ?? 0) == 0;
    if (canContainFrames && damaged + 6 <= bytes.length) {
      final keyLength = switch (bytes[damaged + 4]) {
        FrameKeyType.uintT => 5,
        FrameKeyType.utf8StringT => 2 + bytes[damaged + 5],
        _ => null,
      };
      if (keyLength != null) {
        suspectEnd = max(suspectEnd, byteListEnd(damaged + 4 + keyLength));
      }
    }

    var uncertainBytes = 0;
    for (var offset = damaged + 1; offset < limit; offset++) {
      var end = frameEnd(offset);
      if (end == -1) continue;
      if (end != bytes.length && frameEnd(end) == -1) {
        // Without a limit, this could take minutes for large damaged values
        uncertainBytes += end - offset;
        if (uncertainBytes > _maxUncertainBytes) continue;
      }
      if (!isIntact(offset)) continue;

      while (end < limit && frameEnd(end) != -1 && isIntact(end)) {
        end = frameEnd(end);
      }
      if (end == limit) return offset;
      if (canContainFrames && offset - 5 > damaged) {
        final listEnd = byteListEnd(offset - 5);
        if (listEnd >= end) suspectEnd = max(suspectEnd, listEnd);
      }
      if (offset >= suspectEnd) return offset;
      offset = end - 1;
    }
    if (limit < bytes.length) return limit;
    return -1;
  }
}
