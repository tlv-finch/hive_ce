/// A Hive box under test beside the plain map it should behave like.
library;

import 'dart:async';
import 'dart:io';

import 'package:hegel/hegel.dart';
import 'package:hive_ce/hive_ce.dart';
// The tests need a Hive instance per case, not the global one.
// ignore: implementation_imports
import 'package:hive_ce/src/box/default_key_comparator.dart';
// ignore: implementation_imports
import 'package:hive_ce/src/hive_impl.dart';

import 'values.dart';

/// How a box is opened.
class BoxConfig {
  const BoxConfig({this.lazy = false, this.encrypted = false});
  final bool lazy;
  final bool encrypted;

  static Generator<BoxConfig> any() => tuples2(booleans(), booleans())
      .map((c) => BoxConfig(lazy: c.$1, encrypted: c.$2));

  HiveCipher? get cipher =>
      encrypted ? HiveAesCipher(List.generate(32, (i) => i)) : null;

  @override
  String toString() =>
      '${lazy ? 'lazy' : 'eager'}${encrypted ? '+encrypted' : ''}';
}

/// Opens box `b` in [dir] on a fresh Hive instance. Compaction only runs when
/// asked for, unless [compact] says otherwise.
Future<(HiveImpl, BoxBase<dynamic>)> openBox(
  String dir,
  BoxConfig config, {
  CompactionStrategy? compact,
  bool crashRecovery = true,
}) async {
  final hive = HiveImpl()..init(dir);
  compact ??= (_, __) => false;
  final box = config.lazy
      ? await hive.openLazyBox<dynamic>('b',
          encryptionCipher: config.cipher,
          compactionStrategy: compact,
          crashRecovery: crashRecovery)
      : await hive.openBox<dynamic>('b',
          encryptionCipher: config.cipher,
          compactionStrategy: compact,
          crashRecovery: crashRecovery);
  return (hive, box);
}

/// Everything in [box], in its order.
Future<Map<Object, Object?>> contents(BoxBase<dynamic> box) async => {
      for (final key in box.keys.toList())
        key as Object:
            box is LazyBox ? await box.get(key) : (box as Box).get(key),
    };

/// [m] in Hive's key order.
Map<Object, Object?> sorted(Map<Object, Object?> m) => {
      for (final k in m.keys.toList()..sort(defaultKeyComparator)) k: m[k],
    };

/// Null when [actual] is what [model] says, else what differs.
String? difference(Map<Object, Object?> actual, Map<Object, Object?> model) {
  final want = sorted(model);
  return same(actual, want) ? null : 'box has $actual, model has $want';
}

/// Null when [box]'s whole read API agrees with [model].
Future<String?> boxDifference(
    BoxBase<dynamic> box, Map<Object, Object?> model) async {
  final diff = difference(await contents(box), model);
  if (diff != null) return diff;
  final keys = sorted(model).keys.toList();
  if (box.length != keys.length)
    return 'length ${box.length} != ${keys.length}';
  if (box.isEmpty != keys.isEmpty) return 'isEmpty ${box.isEmpty}';
  for (var i = 0; i < keys.length; i++) {
    if (box.keyAt(i) != keys[i])
      return 'keyAt($i) = ${box.keyAt(i)}, want ${keys[i]}';
    if (!box.containsKey(keys[i])) return 'containsKey(${keys[i]}) is false';
    final at = box is LazyBox ? await box.getAt(i) : (box as Box).getAt(i);
    if (!same(at, model[keys[i]])) return 'getAt($i) = $at';
  }
  return null;
}

/// One key's change; a null [write] is a delete.
typedef FrameChange = (Object key, (Object?,)? write);

/// The write history as frames, for judging what a crash may leave behind.
///
/// Hive appends in issue order and promises nothing about atomicity across a
/// `putAll`, so a crash may leave any prefix that covers every write that had
/// completed.
class WriteLog {
  final List<FrameChange?> _frames = []; // null: clear()
  int _acked = 0;

  /// (journal length when it was recorded, frames acked by then).
  final List<(int, int)> _acks = [];
  final List<(int, int)> _issues = [];

  void issue(int journal, List<FrameChange?> frames) {
    _issues.add((journal, _frames.length + frames.length));
    _frames.addAll(frames);
  }

  /// Everything issued so far has completed.
  void ack(int journal) => _acks.add((journal, _acked = _frames.length));

  int get acked => _acked;

  /// The states allowed after a crash once [journal] operations hit the disk.
  Iterable<Map<Object, Object?>> allowedAt(int journal) sync* {
    var low = 0, high = 0;
    for (final (at, n) in _acks) {
      if (at <= journal) low = n;
    }
    for (final (at, n) in _issues) {
      if (at <= journal) high = n;
    }
    final state = <Object, Object?>{};
    for (var i = 0; i <= high; i++) {
      if (i >= low) yield {...state};
      if (i == high) break;
      final change = _frames[i];
      if (change == null) {
        state.clear();
      } else if (change.$2 == null) {
        state.remove(change.$1);
      } else {
        state[change.$1] = change.$2!.$1;
      }
    }
  }
}

/// Opens the crash image [files] and checks it against [log].
Future<String?> crashDifference(
    Directory files, BoxConfig config, WriteLog log, int journal) async {
  final (hive, box) = await openBox(files.path, config);
  try {
    final got = await contents(box);
    final allowed = log.allowedAt(journal).toList();
    if (allowed.any((m) => difference(got, m) == null)) return null;
    return 'after the crash the box has $got; allowed: ${allowed.map(sorted).toList()}';
  } finally {
    await hive.close();
  }
}
