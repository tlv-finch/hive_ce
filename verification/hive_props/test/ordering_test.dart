// O: calls made without awaiting take effect in the order they were made.
import 'package:hegel/test.dart';
import 'package:hive_props/disk.dart';
import 'package:hive_props/harness.dart';
import 'package:hive_props/values.dart';
import 'package:test/test.dart';

void main() {
  for (final lazy in [false, true]) {
    hegelTest(
        'O2 overlapping calls end where calls in turn would (lazy: $lazy)',
        (tc) async {
      final config = BoxConfig(lazy: lazy);
      final script = tc.draw(
          lists(
              tuples2(sampledFrom(['put', 'delete', 'clear', 'compact']),
                  smallKeys()),
              minSize: 1,
              maxSize: 6),
          name: 'script');
      final disk = Disk.temp()..install();
      try {
        final (hive, box) = await openBox(disk.root.path, config);
        final model = <Object, Object?>{};
        final calls = <Future<void>>[];
        for (final (i, (op, key)) in script.indexed) {
          switch (op) {
            case 'put':
              calls.add(box.put(key, i));
              model[key] = i;
            case 'delete':
              calls.add(box.delete(key));
              model.remove(key);
            case 'clear':
              calls.add(box.clear());
              model.clear();
            case 'compact':
              calls.add(box.compact());
          }
        }
        await Future.wait(calls);
        final live = await contents(box);
        await hive.close();
        final (hive2, box2) = await openBox(disk.root.path, config);
        final reopened = await contents(box2);
        await hive2.close();
        expect(difference(live, model), isNull, reason: 'before reopening');
        expect(difference(reopened, model), isNull, reason: 'after reopening');
      } finally {
        disk.dispose();
      }
    });
  }
}
