import 'dart:collection';
import 'dart:math';

import 'package:hive_ce/hive_ce.dart';
import 'package:hive_ce/src/binary/frame.dart';
import 'package:hive_ce/src/box/change_notifier.dart';
import 'package:hive_ce/src/box/default_key_comparator.dart';
import 'package:hive_ce/src/object/hive_object.dart';
import 'package:hive_ce/src/util/indexable_skip_list.dart';
import 'package:meta/meta.dart';

import 'package:hive_ce/src/box/box_base_impl.dart';

/// Not part of public API
class KeyTransaction<E> {
  /// The values that have been added
  final List<dynamic> added = [];

  /// The frames that have been deleted
  final Map<dynamic, Frame> deleted = HashMap();

  /// The HiveLists that contained the deleted objects
  final Map<HiveObjectMixin, Map<HiveList, int>> hiveLists = HashMap.identity();

  /// Whether this transaction cleared the box
  final bool isClear;

  /// How much this transaction added to [Keystore.deletedEntries]
  var deletedEntries = 0;

  /// The auto increment counter before the box was cleared
  var autoIncrement = -1;

  /// Not part of public API
  @visibleForTesting
  KeyTransaction({this.isClear = false});

  void _rememberHiveLists(Object? value) {
    if (value is HiveObjectMixin && value.hiveLists.isNotEmpty) {
      hiveLists[value] = Map.of(value.hiveLists);
    }
  }
}

/// Not part of public API
class Keystore<E> {
  final BoxBase<E> _box;

  final ChangeNotifier _notifier;

  final IndexableSkipList<dynamic, Frame> _store;

  /// Not part of public API
  @visibleForTesting
  final ListQueue<KeyTransaction<E>> transactions = ListQueue();

  var _deletedEntries = 0;
  var _autoIncrement = -1;

  /// The entries in [deletedEntries] that the running compaction removes
  var _compactedEntries = 0;

  /// The deleted frame with the highest integer key that HiveLists may refer to
  Frame? _lastDeleted;

  final KeyComparator _keyComparator;

  /// Not part of public API
  Keystore(this._box, this._notifier, KeyComparator? keyComparator)
      : _keyComparator = keyComparator ?? defaultKeyComparator,
        _store = IndexableSkipList(keyComparator ?? defaultKeyComparator);

  /// Not part of public API
  factory Keystore.debug({
    Iterable<Frame> frames = const [],
    BoxBase<E>? box,
    ChangeNotifier? notifier,
    KeyComparator keyComparator = defaultKeyComparator,
  }) {
    final keystore = Keystore<E>(
      box ?? BoxBaseImpl.nullImpl<E>(),
      notifier ?? ChangeNotifier(),
      keyComparator,
    );
    for (final frame in frames) {
      keystore.insert(frame);
    }
    return keystore;
  }

  /// Not part of public API
  int get deletedEntries => _deletedEntries;

  /// Not part of public API
  int get length => _store.length;

  /// Not part of public API
  Iterable<Frame> get frames => _store.values;

  /// The frames a compaction has to keep. This includes the old values of
  /// pending transactions, which are restored if the transaction fails or the
  /// app is killed.
  ///
  /// Has to be iterated once no write is running.
  Iterable<Frame> framesForCompaction() sync* {
    _compactedEntries = _deletedEntries;

    var lastKey = -1;
    for (final frame in _store.values) {
      final key = frame.key;
      if (key is int && key > lastKey && frame.offset != -1) lastKey = key;
      yield frame;
    }

    for (final transaction in transactions) {
      _compactedEntries -= transaction.deletedEntries;
      yield* transaction.deleted.values;
    }

    // Without this, the key would be used again after the box is reopened and
    // HiveLists that contained the object would contain the new one
    final lastDeleted = _lastDeleted;
    if (lastDeleted != null && (lastDeleted.key as int) > lastKey) {
      yield lastDeleted;
    } else {
      // It is not in the compacted file
      _lastDeleted = null;
    }
  }

  /// Subtracts the entries that a compaction of [framesForCompaction] removed
  void resetDeletedEntries() {
    _deletedEntries -= max(_compactedEntries, 0);
    _compactedEntries = 0;
  }

  /// Not part of public API
  int resetAutoIncrement() {
    final autoIncrement = _autoIncrement;
    _autoIncrement = -1;
    return autoIncrement;
  }

  /// Not part of public API
  int autoIncrement() {
    return ++_autoIncrement;
  }

  /// Not part of public API
  void updateAutoIncrement(int key) {
    if (key > _autoIncrement) {
      _autoIncrement = key;
    }
  }

  /// Not part of public API
  @pragma('vm:prefer-inline')
  @pragma('dart2js:tryInline')
  bool containsKey(dynamic key) {
    return _store.get(key) != null;
  }

  /// Not part of public API
  @pragma('vm:prefer-inline')
  @pragma('dart2js:tryInline')
  dynamic keyAt(int index) {
    return _store.getKeyAt(index);
  }

  /// Not part of public API
  @pragma('vm:prefer-inline')
  @pragma('dart2js:tryInline')
  Frame? get(dynamic key) {
    return _store.get(key);
  }

  /// Not part of public API
  @pragma('vm:prefer-inline')
  @pragma('dart2js:tryInline')
  Frame? getAt(int index) {
    return _store.getAt(index);
  }

  /// Not part of public API
  Iterable<dynamic> getKeys() {
    return _store.keys;
  }

  /// Not part of public API
  Iterable<E> getValues() {
    return _store.values.map((e) => e.value as E);
  }

  /// Not part of public API
  Iterable<E> getValuesBetween([dynamic startKey, dynamic endKey]) sync* {
    Iterable<Frame> iterable;
    if (startKey != null) {
      if (endKey != null && _keyComparator(startKey, endKey) > 0) endKey = null;
      iterable = _store.valuesFromKey(startKey);
    } else {
      iterable = _store.values;
    }

    for (final frame in iterable) {
      if (endKey != null && _keyComparator(frame.key, endKey) > 0) break;
      yield frame.value as E;
    }
  }

  /// Not part of public API
  Stream<BoxEvent> watch({dynamic key}) {
    return _notifier.watch(key: key);
  }

  /// Not part of public API
  Frame? insert(Frame frame, {bool notify = true, bool lazy = false}) {
    final value = frame.value;
    Frame? deletedFrame;

    final key = frame.key;
    if (!frame.deleted) {
      // Lazy boxes update the counter before the frame is written
      if (!lazy && key is int && key > _autoIncrement) {
        _autoIncrement = key;
      }

      if (!lazy && value is HiveObjectMixin) {
        final previous = _store.get(key)?.value;
        value.initStored(
          key,
          _box,
          previous: previous is HiveObjectMixin ? previous : null,
        );
      }

      deletedFrame = _store.insert(key, lazy ? frame.toLazy() : frame);
    } else {
      deletedFrame = _store.delete(key);

      // Compaction keeps this frame without the deleted one
      final isKept = !notify && deletedFrame == null;
      if (key is int && (isKept || deletedFrame?.value is HiveObjectMixin)) {
        if (isKept) updateAutoIncrement(key);
        if (key >= (_lastDeleted?.key as int? ?? 0)) _lastDeleted = frame;
      }
    }

    // The frame of a key that did not exist can be removed itself
    if (deletedFrame != null || frame.deleted) _deletedEntries++;

    final deletedValue = deletedFrame?.value;
    if (deletedValue is HiveObjectMixin && !identical(deletedValue, value)) {
      if (value is HiveObjectMixin) deletedValue.moveHiveListsTo(value);
      deletedValue.dispose();
    }

    if (notify && (!frame.deleted || deletedFrame != null)) {
      _notifier.notify(frame, deletedValue: deletedFrame?.value);
    }

    return deletedFrame;
  }

  /// Not part of public API
  bool beginTransaction(List<Frame> newFrames) {
    final transaction = KeyTransaction<E>();
    final deletedEntries = _deletedEntries;
    for (final frame in newFrames) {
      if (!frame.deleted) {
        transaction.added.add(frame.key);
      } else {
        transaction._rememberHiveLists(_store.get(frame.key)?.value);
      }

      final deletedFrame = insert(frame);
      if (deletedFrame != null) {
        transaction.deleted[frame.key] = deletedFrame;
      }
    }

    transaction.deletedEntries = _deletedEntries - deletedEntries;

    if (transaction.added.isNotEmpty || transaction.deleted.isNotEmpty) {
      transactions.add(transaction);
      return true;
    } else {
      return false;
    }
  }

  /// Clears the keystore in a transaction and returns the number of entries
  int beginClear() {
    final transaction = KeyTransaction<E>(isClear: true)
      ..deletedEntries = _deletedEntries
      ..autoIncrement = _autoIncrement;
    for (final frame in frames) {
      transaction.deleted[frame.key] = frame;
      transaction._rememberHiveLists(frame.value);
    }
    for (final pending in transactions) {
      pending.deletedEntries = 0;
    }

    final count = clear();
    transactions.add(transaction);
    return count;
  }

  /// Not part of public API
  void commitTransaction() {
    transactions.removeFirst();
  }

  KeyTransaction<E>? _findPendingTransaction(dynamic key) {
    for (final t in transactions) {
      if (t.isClear || t.deleted.containsKey(key) || t.added.contains(key)) {
        return t;
      }
    }
    return null;
  }

  /// Not part of public API
  void cancelTransaction() {
    final canceled = transactions.removeFirst();
    if (canceled.isClear) {
      _deletedEntries += canceled.deletedEntries;
      updateAutoIncrement(canceled.autoIncrement);
    } else {
      _deletedEntries -= canceled.deletedEntries;
    }

    for (final MapEntry(:key, value: frame) in canceled.deleted.entries) {
      final value = frame.value;
      final hiveLists = canceled.hiveLists[value];

      final next = _findPendingTransaction(key);
      if (next != null) {
        next.deleted[key] = frame;
        if (value is HiveObjectMixin && hiveLists != null) {
          next.hiveLists[value] = hiveLists;
        }
        if (canceled.isClear) {
          next.deletedEntries++;
          _deletedEntries++;
        }
        continue;
      }

      final replaced = _store.insert(frame.key, frame)?.value;
      if (value is HiveObjectMixin && value.box == null) {
        value.init(key, _box);
        if (hiveLists != null) value.restoreHiveLists(hiveLists);
      }
      if (replaced is HiveObjectMixin && !identical(replaced, value)) {
        if (value is HiveObjectMixin) replaced.moveHiveListsTo(value);
        replaced.dispose();
      }
      _notifier.notify(frame);
    }

    for (final key in canceled.added) {
      if (canceled.deleted.containsKey(key)) continue;

      final next = _findPendingTransaction(key);
      if (next != null) {
        next.deleted.remove(key);
        continue;
      }

      final deletedValue = _store.delete(key)?.value;
      if (deletedValue is HiveObjectMixin) deletedValue.dispose();
      _notifier.notify(Frame.deleted(key), deletedValue: deletedValue);
    }
  }

  /// Not part of public API
  int clear() {
    final frameList = frames.toList();

    _store.clear();

    for (final frame in frameList) {
      if (frame.value is HiveObjectMixin) {
        (frame.value as HiveObjectMixin).dispose();
      }
      _notifier.notify(Frame.deleted(frame.key), deletedValue: frame.value);
    }

    _deletedEntries = 0;
    _compactedEntries = 0;
    _lastDeleted = null;
    _autoIncrement = -1;
    return frameList.length;
  }

  /// Not part of public API
  Future close() {
    return _notifier.close();
  }
}
