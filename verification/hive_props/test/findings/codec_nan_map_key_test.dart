// C1. writeMap (binary_writer_impl.dart:215) writes `map[key]` for each key
// instead of the entry's value. A key the map cannot look up again (NaN, or an
// object changed since it was inserted) gets null for its value.
@Tags(['finding'])
library;

import 'package:hive_ce/src/binary/binary_reader_impl.dart';
import 'package:hive_ce/src/binary/binary_writer_impl.dart';
import 'package:hive_ce/src/registry/type_registry_impl.dart';
import 'package:test/test.dart';

void main() {
  test('a map entry whose key is NaN keeps its value', () {
    final registry = TypeRegistryImpl();
    final writer = BinaryWriterImpl(registry)..write({double.nan: 'v'});
    final read = BinaryReaderImpl(writer.toBytes(), registry).read() as Map;
    expect(read.values, ['v']);
  });
}
