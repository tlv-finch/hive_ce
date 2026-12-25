import 'package:hive_ce/hive_ce.dart';
import 'package:hive_ce/src/binary/frame.dart';
import 'package:hive_ce/src/box/box_base_impl.dart';
import 'package:hive_ce/src/object/hive_object.dart';
import 'package:hive_ce/src/util/type_utils.dart';

/// Not part of public API
class LazyBoxImpl<E> extends BoxBaseImpl<E> implements LazyBox<E> {
  /// Not part of public API
  LazyBoxImpl(
    super.hive,
    super.name,
    super.keyComparator,
    super.compactionStrategy,
    super.backend, {
    super.isolated = false,
  });

  @override
  final lazy = true;

  /// The number of writes that are not in the keystore yet
  var _pendingWrites = 0;

  /// The links of the objects that have been read or stored, by key
  final _links = <dynamic, HiveObjectLink>{};

  void _unlink(dynamic key) => _links.remove(key)?.isValid = false;

  @override
  Future<E?> get(dynamic key, {E? defaultValue}) async {
    checkOpen();

    Frame? frame;
    while ((frame = keystore.get(key)) != null) {
      final Object? value;
      try {
        value = await backend.readValue(frame!, verbatim: isolated);
      } catch (_) {
        if (identical(frame, keystore.get(key))) rethrow;
        continue;
      }
      // The entry was changed before it was read, so this could be the value of
      // another one
      if (!identical(frame, keystore.get(key))) continue;

      if (value is HiveObjectMixin) {
        value.init(key, this, _links[key] ??= HiveObjectLink());
      }
      return restoreCollectionType<E>(value) as E?;
    }

    if (defaultValue != null && defaultValue is HiveObjectMixin) {
      defaultValue.initDefault(key, this);
    }
    return defaultValue;
  }

  @override
  Future<E?> getAt(int index) {
    return get(keystore.keyAt(index));
  }

  @override
  Future<void> putAll(Map<dynamic, dynamic> kvPairs) => putEntries(kvPairs);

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
    if (frames.isEmpty) return;

    for (final frame in frames) {
      final key = frame.key;
      if (key is int) keystore.updateAutoIncrement(key);
    }
    await writeFrames(frames, onlyNew: onlyNew);

    for (final frame in frames) {
      final value = frame.value;
      // Saving an object keeps the others that were read from the same key
      if (value is! HiveObjectMixin || value.box != this) {
        _unlink(frame.key);
      }
      // The object can have been stored in another box in the meantime
      if (value is HiveObjectMixin && value.box == null) {
        value.init(frame.key, this, _links[frame.key] ??= HiveObjectLink());
      }
      keystore.insert(frame, lazy: true);
    }

    await performCompactionIfNeeded();
  }

  @override
  Future<void> deleteAll(Iterable<dynamic> keys) async {
    checkOpen();

    final frames = <Frame>[];
    for (final key in keys) {
      // Unfinished writes may have added the key
      if (_pendingWrites > 0 || keystore.containsKey(key)) {
        frames.add(Frame.deleted(key));
      }
    }

    if (frames.isEmpty) return;
    await writeFrames(frames);

    for (final frame in frames) {
      _unlink(frame.key);
      keystore.insert(frame);
    }

    await performCompactionIfNeeded();
  }

  @override
  Future<void> writeFrames(List<Frame> frames, {bool onlyNew = false}) async {
    _pendingWrites++;
    try {
      await super.writeFrames(frames, onlyNew: onlyNew);
    } finally {
      _pendingWrites--;
    }
  }

  @override
  Future<int> clear() async {
    checkOpen();

    // Keys that are added from now on are written after the clear
    final autoIncrement = keystore.resetAutoIncrement();
    try {
      await backend.clear();
    } catch (_) {
      keystore.updateAutoIncrement(autoIncrement);
      rethrow;
    }

    _links.keys.toList().forEach(_unlink);
    final nextAutoIncrement = keystore.resetAutoIncrement();
    final count = keystore.clear();
    keystore.updateAutoIncrement(nextAutoIncrement);
    return count;
  }

  @override
  Future<void> flush() async {
    await backend.flush();
  }
}
