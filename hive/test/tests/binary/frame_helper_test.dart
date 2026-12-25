import 'dart:math';
import 'dart:typed_data';

import 'package:hive_ce/hive_ce.dart';
import 'package:hive_ce/src/binary/binary_writer_impl.dart';
import 'package:hive_ce/src/binary/frame.dart';
import 'package:hive_ce/src/binary/frame_helper.dart';
import 'package:hive_ce/src/box/keystore.dart';
import 'package:hive_ce/src/registry/type_registry_impl.dart';
import 'package:test/test.dart';

import '../common.dart';

class _Custom {}

class _CustomAdapter extends TypeAdapter<_Custom> {
  @override
  final typeId = 1;

  @override
  _Custom read(BinaryReader reader) {
    reader.readByte();
    return _Custom();
  }

  @override
  void write(BinaryWriter writer, _Custom obj) => writer.writeByte(0);
}

final _registry = TypeRegistryImpl()..registerAdapter(_CustomAdapter());

Uint8List _frame(String key, Object? value, {bool deleted = false}) {
  final writer = BinaryWriterImpl(_registry)
    ..writeFrame(deleted ? Frame.deleted(key) : Frame(key, value));
  return writer.toBytes();
}

Uint8List _bytes(List<Uint8List> frames) =>
    Uint8List.fromList([for (final frame in frames) ...frame]);

(int, Keystore) _read(
  List<Uint8List> frames, {
  TypeRegistry? registry,
}) {
  final keystore = Keystore.debug();
  final recoveryOffset = FrameHelper().framesFromBytes(
    _bytes(frames),
    keystore,
    registry ?? _registry,
    null,
    null,
  );
  return (recoveryOffset, keystore);
}

void main() {
  group('FrameHelper', () {
    group('unreadable value', () {
      final other = _frame('other', 1);
      final unreadable = _frame('key', _Custom());
      final damaged = Uint8List.fromList(_frame('damaged', 1))..last ^= 1;

      test('throws', () {
        expect(
          () => _read([other, unreadable], registry: TypeRegistryImpl()),
          throwsHiveError(['unknown typeId']),
        );
      });

      test('is ignored if it is replaced or deleted later', () {
        for (final last in [
          _frame('key', 2),
          _frame('key', null, deleted: true),
        ]) {
          final (offset, keystore) =
              _read([unreadable, other, last], registry: TypeRegistryImpl());
          expect(offset, -1);
          expect(keystore.get('other')?.value, 1);
          expect(keystore.deletedEntries, 1);
        }
      });

      test('throws if a later value of the same key is unreadable', () {
        expect(
          () => _read(
            [_frame('key', 1), unreadable, unreadable],
            registry: TypeRegistryImpl(),
          ),
          throwsHiveError(['unknown typeId']),
        );
      });

      test('throws instead of recovering from later damage', () {
        expect(
          () => _read([unreadable, damaged], registry: TypeRegistryImpl()),
          throwsHiveError(['unknown typeId']),
        );
        final (offset, _) = _read(
          [unreadable, _frame('key', 2), damaged],
          registry: TypeRegistryImpl(),
        );
        expect(offset, unreadable.length + _frame('key', 2).length);
      });
    });

    group('.findFrame()', () {
      final intact = [_frame('a', 1), _frame('b', 2)];
      final frame = _frame('damaged', 'value');

      int find(List<Uint8List> frames, [int damaged = 0]) =>
          FrameHelper.findFrame(_bytes(frames), damaged, null, null);

      test('uses the length of the damaged frame', () {
        final damaged = Uint8List.fromList(frame)..[10] ^= 1;
        expect(find([damaged, ...intact]), damaged.length);
        expect(find([...intact, damaged], _bytes(intact).length), -1);
      });

      test('searches if the length is damaged', () {
        for (var i = 0; i < 4; i++) {
          final damaged = Uint8List.fromList(frame)..[i] ^= 0x7f;
          expect(find([damaged, ...intact]), damaged.length);
        }
      });

      test('finds frames after an incomplete one', () {
        for (var i = 1; i < frame.length; i++) {
          final damaged = Uint8List.sublistView(frame, 0, i);
          expect(find([damaged, ...intact]), i);
          expect(find([damaged]), -1);
        }
      });

      test('ignores frames in the value of an incomplete last frame', () {
        final nested = _frame('box', _bytes(intact));
        for (var i = 1; i < nested.length - 4; i++) {
          final torn = Uint8List.sublistView(nested, 0, i);
          final value = i - (nested.length - _bytes(intact).length - 4);
          // The end can't be told from a frame if the value ends with it
          if (value == intact[0].length || value == _bytes(intact).length) {
            continue;
          }
          expect(find([torn]), -1, reason: '$i');
        }
      });

      test('ignores a copy of a box before later frames', () {
        final nested = _frame('box', _bytes([_frame('a', 'old'), ...intact]));
        final later = [for (var i = 0; i < 20; i++) _frame('$i', i)];
        final torn = Uint8List.sublistView(nested, 0, nested.length - 20);
        expect(find([torn, ...later]), torn.length);

        // Damage over the end of the copy and the start of the next frame
        final zeroed = _bytes([nested, ...later])
          ..fillRange(nested.length - 6, nested.length + 6, 0);
        expect(find([zeroed]), nested.length + later[0].length);
      });

      test('finds frames between two damaged ones', () {
        final torn = Uint8List.sublistView(_frame('c', 'x' * 500), 0, 100);
        expect(find([torn, ...intact, torn]), torn.length);

        final badLength = Uint8List.fromList(frame)..[3] ^= 1;
        final badValue = Uint8List.fromList(frame)..[15] ^= 1;
        expect(
          find([badLength, ...intact, badValue, ...intact]),
          badLength.length,
        );
      });

      test('does not take long for large values', () {
        final random = Random(1);
        final bytes = Uint8List(20 * 1024 * 1024);
        for (var i = 0; i < bytes.length; i++) {
          bytes[i] = random.nextInt(256);
        }
        final stopwatch = Stopwatch()..start();
        expect(find([bytes]), -1);
        expect(stopwatch.elapsed, lessThan(const Duration(seconds: 20)));
      });
    });
  });
}
