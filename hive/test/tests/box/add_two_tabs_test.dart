@TestOn('browser')
library;

import 'package:hive_ce/hive_ce.dart';
import 'package:hive_ce/src/hive_impl.dart';
import 'package:test/test.dart';

class _Thing extends HiveObject {}

class _ThingAdapter extends TypeAdapter<_Thing> {
  @override
  final typeId = 1;

  @override
  _Thing read(BinaryReader reader) => _Thing();

  @override
  void write(BinaryWriter writer, _Thing obj) {}
}

void main() {
  for (final lazy in [true, false]) {
    test('add() in two tabs, lazy: $lazy', () async {
      final name = 'add-$lazy-${DateTime.now().microsecondsSinceEpoch}';
      Future<BoxBase<dynamic>> open() {
        final hive = HiveImpl()..registerAdapter(_ThingAdapter());
        return lazy
            ? hive.openLazyBox<dynamic>(name)
            : hive.openBox<dynamic>(name);
      }

      final one = await open();
      final two = await open();
      final thing = _Thing();
      final keys = await Future.wait([
        for (var i = 0; i < 5; i++) ...[one.add(i), two.add('$i')],
        two.add(thing),
        two.put('other', 1).then((_) => -1),
      ]);
      expect(keys.toSet(), hasLength(12));
      expect(thing.key, keys[10]);
      expect((await open()).length, 12);
    });
  }
}
