// A page whose buttons call hive_ce on IndexedDB, for Bombadil to press in any
// order, reloading whenever it likes.
//
// The page keeps its own account of what the box must hold, in localStorage:
// that is synchronous and survives a reload, so after one it says which writes
// had completed and which were still in flight. `#state` holds the verdict as
// JSON for the specification to read.
import 'dart:async';
import 'dart:convert';
import 'dart:js_interop';
import 'dart:typed_data';

import 'package:hive_ce/hive_ce.dart';
import 'package:web/web.dart';

const keys = ['a', 'b', '7'];

/// One value per path through the backend's encoder.
final values = <String, Object?>{
  'null': null,
  'int': 42,
  'double': 1.5,
  'string': 'héllo',
  'bytes': Uint8List.fromList([1, 2, 3]),
  'view': Uint8List.sublistView(Uint8List.fromList([9, 9, 1, 2, 9]), 2, 4),
  'prefix': Uint8List.fromList([0x90, 0xA9, 5]),
  'doubles': <double>[1, 2.5],
  'strings': <String>['x', 'y'],
  'map': <Object?, Object?>{
    'n': 1,
    'l': <Object?>[1, 'two', null]
  },
};

Object keyOf(String name) => int.tryParse(name) ?? name;

/// Type and content, so a value that comes back as another type shows.
String show(Object? v) => switch (v) {
      Uint8List() => 'bytes$v',
      List<double>() => 'doubles$v',
      List<String>() => 'strings$v',
      int() when v is! double || !identical(1, 1.0) => 'int:$v',
      _ => '$v',
    };

const absent = '<absent>';

/// What each key may hold: one entry once its last write completed, more
/// while writes are in flight or were cut off by a reload.
Map<String, List<String>> expected = {};
late BoxBase<dynamic> _box;
bool lazy = false;
int inFlight = 0;
int operations = 0;
String phase = 'opening';
String? problem;

void save() => window.localStorage
    .setItem('expected', jsonEncode({'lazy': lazy, 'keys': expected}));

void render() {
  document.querySelector('#state')!.textContent = jsonEncode({
    'phase': phase,
    'lazy': lazy,
    'inFlight': inFlight,
    'operations': operations,
    'problem': problem,
    'expected': expected,
  });
}

Future<void> openIt() async {
  phase = 'opening';
  render();
  _box = lazy
      ? await Hive.openLazyBox<dynamic>('b')
      : await Hive.openBox<dynamic>('b');
  phase = 'open';
}

Future<void> check(String when) async {
  final box = _box;
  for (final name in keys) {
    final key = keyOf(name);
    final Object? value =
        box is LazyBox ? await box.get(key) : (box as Box).get(key);
    // A button pressed during the read: what the key holds is open again.
    if (inFlight > 0 || phase != 'open') return;
    final got = box.containsKey(key) ? show(value) : absent;
    final allowed = expected[name] ?? [absent];
    if (!allowed.contains(got)) {
      problem ??= '$when: $name is $got, allowed $allowed';
    }
    // Seen once the box is quiet, so this is the value from now on.
    expected[name] = [got];
  }
  save();
}

/// Runs [body], and checks every key once nothing else is running.
Future<void> operate(String name, Map<String, String> writes,
    Future<void> Function() body) async {
  if (phase != 'open') return;
  operations++;
  inFlight++;
  writes.forEach((key, value) => (expected[key] ??= [absent]).add(value));
  save();
  render();
  try {
    await body();
    // Later writes to the same key may already be queued behind this one, so
    // only what came before it is ruled out.
    writes.forEach((key, value) {
      final list = expected[key]!;
      expected[key] = list.sublist(list.indexOf(value));
    });
  } catch (e) {
    problem ??= '$name threw $e';
  }
  inFlight--;
  if (inFlight == 0 && phase == 'open') await check('after $name');
  save();
  render();
}

void button(String id, void Function() onClick) {
  final b = document.createElement('button') as HTMLButtonElement
    ..id = id
    ..textContent = id;
  b.onclick = ((Event _) => onClick()).toJS;
  document.querySelector('#buttons')!.append(b);
}

Future<void> main() async {
  final stored = window.localStorage.getItem('expected');
  if (stored != null) {
    final json = jsonDecode(stored) as Map<String, dynamic>;
    lazy = json['lazy'] as bool;
    expected = (json['keys'] as Map<String, dynamic>)
        .map((k, v) => MapEntry(k, (v as List).cast<String>().toList()));
  }
  render();
  await openIt();
  await check('after load');
  render();

  for (final key in keys) {
    values.forEach((name, value) => button(
        'put-$key-$name',
        () => operate('put $key $name', {key: show(value)},
            () => _box.put(keyOf(key), value))));
    button(
        'delete-$key',
        () => operate(
            'delete $key', {key: absent}, () => _box.delete(keyOf(key))));
  }
  button(
      'put-all',
      () => operate('putAll', {'a': 'one', 'b': 'two'},
          () => _box.putAll({'a': 'one', 'b': 'two'})));
  button(
      'clear',
      () => operate('clear', {for (final k in keys) k: absent}, () async {
            await _box.clear();
          }));
  Future<void> reopen({required bool toggle}) async {
    if (phase != 'open' || inFlight > 0) return;
    phase = 'closing';
    render();
    await _box.close();
    if (toggle) lazy = !lazy;
    save();
    await openIt();
    await check('after reopen');
    render();
  }

  button('reopen', () => reopen(toggle: false));
  button('toggle-lazy', () => reopen(toggle: true));
}
