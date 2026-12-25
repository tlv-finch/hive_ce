// C: what is written is what is read, at the level of one frame.
import 'dart:convert';
import 'dart:typed_data';

import 'package:hegel/test.dart';
import 'package:hive_ce/hive_ce.dart' show HiveError;
import 'package:hive_ce/src/binary/binary_reader_impl.dart';
import 'package:hive_ce/src/binary/binary_writer_impl.dart';
import 'package:hive_ce/src/binary/frame.dart';
import 'package:hive_ce/src/registry/type_registry_impl.dart';
import 'package:hive_props/harness.dart';
import 'package:hive_props/values.dart';
import 'package:test/test.dart' hide same;

void main() {
  hegelTest('C1 a value survives encode and decode', (tc) {
    final registry = TypeRegistryImpl();
    final value = tc.draw(values(), name: 'value');
    final config = tc.draw(BoxConfig.any(), name: 'config');
    final writer = BinaryWriterImpl(registry)
      ..writeFrame(Frame('k', value), cipher: config.cipher);
    final frame = BinaryReaderImpl(writer.toBytes(), registry)
        .readFrame(cipher: config.cipher)!;
    expect(same(frame.value, value), isTrue,
        reason: 'wrote $value, read ${frame.value}');
  });

  hegelTest('C2 every accepted key survives encode and decode', (tc) {
    final registry = TypeRegistryImpl();
    final key = tc.draw(anyKeys(), name: 'key');
    final Frame written;
    try {
      written = Frame(key, 1);
    } on HiveError {
      expect(utf8.encode(key as String).length, greaterThan(255));
      return;
    }
    final writer = BinaryWriterImpl(registry)..writeFrame(written);
    final frame = BinaryReaderImpl(writer.toBytes(), registry).readFrame();
    expect(frame?.key, key);
    expect(frame?.value, 1);
  });

  hegelTest('C5 a frame with one flipped bit is rejected', (tc) {
    final registry = TypeRegistryImpl();
    final writer = BinaryWriterImpl(registry)
      ..writeFrame(Frame(tc.draw(smallKeys()), tc.draw(values())));
    final bytes = Uint8List.fromList(writer.toBytes());
    final bit =
        tc.draw(integers(min: 0, max: bytes.length * 8 - 1), name: 'bit');
    bytes[bit ~/ 8] ^= 1 << (bit % 8);
    expect(BinaryReaderImpl(bytes, registry).readFrame(), isNull);
  });
}
