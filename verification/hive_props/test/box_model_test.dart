// M: a box used one call at a time behaves like a sorted map.
import 'package:hegel/test.dart';
import 'package:hive_ce/hive_ce.dart';
import 'package:hive_ce/src/hive_impl.dart';
import 'package:hive_props/disk.dart';
import 'package:hive_props/harness.dart';
import 'package:hive_props/values.dart';
import 'package:test/test.dart';

class BoxMachine extends StateMachine {
  BoxMachine(this.config);
  final BoxConfig config;
  final disk = Disk.temp();
  final model = <Object, Object?>{};
  int nextKey = 0;

  /// The lowest key `add` may use. Below [nextKey] only after a reopen: Hive
  /// then counts on from the keys still in the file, and whether a deleted
  /// one is depends on compaction.
  int lowestNextKey = 0;
  late HiveImpl hive;
  late BoxBase<dynamic> box;

  Future<void> open() async {
    final opened = await openBox(disk.root.path, config);
    hive = opened.$1;
    box = opened.$2;
  }

  void bump(Object key) {
    if (key is! int) return;
    if (key >= nextKey) nextKey = key + 1;
    if (key >= lowestNextKey) lowestNextKey = key + 1;
  }

  @override
  List<Rule> get rules => [
        Rule('put', (tc) async {
          final key = tc.draw(smallKeys()), value = tc.draw(values(depth: 1));
          await box.put(key, value);
          model[key] = value;
          bump(key);
        }),
        Rule('putAll', (tc) async {
          final entries = tc.draw(maps(smallKeys(), scalars(), maxSize: 4));
          await box.putAll(entries);
          model.addAll(entries);
          entries.keys.forEach(bump);
        }),
        Rule('add', (tc) async {
          final value = tc.draw(scalars());
          final key = await box.add(value);
          expect(key, inInclusiveRange(lowestNextKey, nextKey),
              reason: 'auto-increment key');
          nextKey = key;
          model[key] = value;
          bump(key);
        }),
        Rule('delete', (tc) async {
          final key = tc.draw(smallKeys());
          await box.delete(key);
          model.remove(key);
        }),
        Rule('deleteAll', (tc) async {
          final keys = tc.draw(lists(smallKeys(), maxSize: 4));
          await box.deleteAll(keys);
          keys.forEach(model.remove);
        }),
        Rule('clear', (tc) async {
          expect(await box.clear(), model.length);
          model.clear();
          nextKey = lowestNextKey = 0;
        }),
        Rule('compact', (tc) => box.compact()),
        Rule('reopen', (tc) async {
          await hive.close();
          await open();
          lowestNextKey = 0;
          model.keys.forEach(bump);
        }, weight: 2),
      ];

  @override
  List<Invariant> get invariants => [
        Invariant('box equals model', (tc) async {
          expect(await boxDifference(box, model), isNull);
        }, alwaysCheck: true),
      ];

  @override
  Future<void> teardown() async {
    await hive.close();
    disk.dispose();
  }
}

void main() {
  hegelStatefulTest('M1 a box behaves like a sorted map', (tc) async {
    final machine = BoxMachine(tc.draw(BoxConfig.any(), name: 'config'));
    machine.disk.install();
    await machine.open();
    return machine;
  }, options: const StatefulOptions(stepCount: 25));
}
