import 'dart:async';

import 'package:hive_ce/hive_ce.dart';
import 'package:hive_ce/src/binary/frame.dart';
import 'package:hive_ce/src/box/box_base_impl.dart';
import 'package:hive_ce/src/object/hive_object.dart';

/// Not part of public API
class BoxImpl<E> extends BoxBaseImpl<E> implements Box<E> {
  /// Not part of public API
  BoxImpl(
    super.hive,
    super.name,
    super.keyComparator,
    super.compactionStrategy,
    super.backend, {
    super.isolated = false,
  });

  @override
  final lazy = false;

  /// The deletes that have not been written yet
  final _pendingDeletes = <dynamic, Future<void>>{};

  Future<void>? _pendingClear;

  @override
  Iterable<E> get values {
    checkOpen();

    return keystore.getValues();
  }

  @override
  Iterable<E> valuesBetween({dynamic startKey, dynamic endKey}) {
    checkOpen();

    return keystore.getValuesBetween(startKey, endKey);
  }

  @override
  E? get(dynamic key, {E? defaultValue}) {
    checkOpen();

    final frame = keystore.get(key);
    if (frame != null) {
      return frame.value as E?;
    } else {
      if (defaultValue != null && defaultValue is HiveObjectMixin) {
        defaultValue.initDefault(key, this);
      }
      return defaultValue;
    }
  }

  @override
  E? getAt(int index) {
    checkOpen();

    return keystore.getAt(index)?.value as E?;
  }

  @override
  Future<void> putAll(Map<dynamic, E> kvPairs) => putEntries(kvPairs);

  @override
  Future<void> putEntries(
    Map<dynamic, dynamic> kvPairs, {
    bool onlyNew = false,
  }) async {
    checkOpen();

    final frames = <Frame>[];
    for (final key in kvPairs.keys) {
      frames.add(Frame(key, kvPairs[key]));
    }

    checkHiveObjects(frames);

    if (!keystore.beginTransaction(frames)) return;
    await _finishTransaction(() => writeFrames(frames, onlyNew: onlyNew));
    await performCompactionIfNeeded();
  }

  @override
  Future<void> deleteAll(Iterable<dynamic> keys) async {
    checkOpen();

    final frames = <Frame>[];
    final pending = <Future<void>>{};
    for (final key in keys) {
      if (keystore.containsKey(key)) {
        frames.add(Frame.deleted(key));
      } else {
        // The key is only gone once an earlier delete has been written
        final earlier = _pendingDeletes[key] ?? _pendingClear;
        if (earlier != null) pending.add(earlier);
      }
    }

    if (keystore.beginTransaction(frames)) {
      final deleted = _finishTransaction(() => writeFrames(frames));
      pending.add(deleted);
      for (final frame in frames) {
        _pendingDeletes[frame.key] = deleted;
      }
      deleted.whenComplete(() {
        for (final frame in frames) {
          if (identical(_pendingDeletes[frame.key], deleted)) {
            _pendingDeletes.remove(frame.key);
          }
        }
      }).ignore();
    }
    if (pending.isEmpty) return;

    await Future.wait(pending);
    if (frames.isNotEmpty) await performCompactionIfNeeded();
  }

  @override
  Future<int> clear() async {
    checkOpen();

    final count = keystore.beginClear();
    final cleared = _pendingClear = _finishTransaction(backend.clear);
    try {
      await cleared;
    } finally {
      if (identical(_pendingClear, cleared)) _pendingClear = null;
    }
    return count;
  }

  /// Runs the backend part of the transaction that was begun last. The backend
  /// has to finish transactions in the order in which they were begun.
  Future<void> _finishTransaction(Future<void> Function() write) async {
    try {
      await write();
    } catch (_) {
      keystore.cancelTransaction();
      rethrow;
    }
    keystore.commitTransaction();
  }

  @override
  Map<dynamic, E> toMap() {
    final map = <dynamic, E>{};
    for (final frame in keystore.frames) {
      map[frame.key] = frame.value as E;
    }
    return map;
  }

  @override
  Future<void> flush() async {
    await backend.flush();
  }
}
