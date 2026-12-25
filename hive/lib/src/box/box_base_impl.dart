import 'package:hive_ce/hive_ce.dart';
import 'package:hive_ce/src/backend/storage_backend.dart';
import 'package:hive_ce/src/binary/frame.dart';
import 'package:hive_ce/src/box/change_notifier.dart';
import 'package:hive_ce/src/box/keystore.dart';
import 'package:hive_ce/src/connect/hive_connect.dart';
import 'package:hive_ce/src/connect/hive_connect_api.dart';
import 'package:hive_ce/src/connect/inspectable_box.dart';
import 'package:hive_ce/src/hive_impl.dart';
import 'package:hive_ce/src/object/hive_object.dart';
import 'package:hive_ce/src/util/logger.dart';
import 'package:hive_ce/src/util/type_utils.dart';
import 'package:meta/meta.dart';

/// Not part of public API
abstract class BoxBaseImpl<E> implements BoxBase<E>, InspectableBox {
  /// TODO: Document this!
  static BoxBase<E> nullImpl<E>() => _NullBoxBase<E>();

  @override
  final String name;

  /// Not part of public API
  @visibleForTesting
  final HiveImpl hive;

  final CompactionStrategy _compactionStrategy;

  /// Not part of public API
  @protected
  final StorageBackend backend;

  /// Not part of public API
  ///
  /// Not `late final` for testing
  @protected
  @visibleForTesting
  late Keystore<E> keystore;

  /// Whether this box is isolated
  final bool isolated;

  var _open = true;

  Future<void>? _closing;

  Future<void>? _deleting;

  /// The compaction that has not started yet
  Future<void>? _scheduledCompaction;

  /// Not part of public API
  BoxBaseImpl(
    this.hive,
    this.name,
    KeyComparator? keyComparator,
    this._compactionStrategy,
    this.backend, {
    this.isolated = false,
  }) {
    keystore = Keystore(this, ChangeNotifier(), keyComparator);
  }

  /// Not part of public API
  Type get valueType => E;

  @override
  bool get isOpen => _open;

  @override
  String? get path => backend.path;

  @override
  Iterable<dynamic> get keys {
    checkOpen();
    return keystore.getKeys();
  }

  @override
  int get length {
    checkOpen();
    return keystore.length;
  }

  @override
  bool get isEmpty => length == 0;

  @override
  bool get isNotEmpty => length > 0;

  /// Checks that all objects in [frames] can be stored, so that a write is
  /// refused before a part of it happened
  @protected
  void checkHiveObjects(List<Frame> frames) {
    Map<HiveObjectMixin, dynamic>? keys;
    for (final frame in frames) {
      final value = frame.value;
      if (value is! HiveObjectMixin) continue;
      value.checkInit(frame.key, this);
      keys ??= Map.identity();
      if (keys.containsKey(value)) {
        throw HiveError('The same instance of a HiveObject cannot be stored '
            'with two different keys ("${keys[value]}" and "${frame.key}").');
      }
      keys[value] = frame.key;
    }
  }

  /// Not part of public API
  @protected
  void checkOpen() {
    if (!_open) {
      throw HiveError('Box has already been closed.');
    }
  }

  @override
  Stream<BoxEvent> watch({dynamic key}) {
    checkOpen();
    return keystore.watch(key: key);
  }

  @override
  dynamic keyAt(int index) {
    checkOpen();
    return keystore.keyAt(index);
  }

  /// Not part of public API
  Future<void> initialize() async {
    await backend.initialize(
      hive,
      keystore,
      lazy,
      isolated: isolated,
    );
    if (lazy || isolated) return;
    for (final frame in keystore.frames) {
      final value = frame.value;
      if (value is! E) frame.value = restoreCollectionType<E>(value);
    }
  }

  @override
  bool containsKey(dynamic key) {
    checkOpen();
    return keystore.containsKey(key);
  }

  @override
  Future<void> put(dynamic key, E value) => putAll({key: value});

  @override
  Future<void> delete(dynamic key) => deleteAll([key]);

  @override
  Future<int> add(E value) async {
    if (backend is SharedStorageBackend) return (await addAll([value])).single;
    final entries = _withNewKeys([value]);
    await putAll(entries);
    return entries.keys.single;
  }

  @override
  Future<Iterable<int>> addAll(Iterable<E> values) async {
    final backend = this.backend;
    if (backend is! SharedStorageBackend) {
      final entries = _withNewKeys(values);
      await putAll(entries);
      return entries.keys;
    }

    values = values.toList();
    while (true) {
      final entries = _withNewKeys(values);
      try {
        await putEntries(entries, onlyNew: true);
        return entries.keys;
      } on KeyTakenException {
        await (backend as SharedStorageBackend).skipStoredKeys();
      }
    }
  }

  Map<int, E> _withNewKeys(Iterable<E> values) {
    final entries = <int, E>{};
    for (final value in values) {
      entries[keystore.autoIncrement()] = value;
      if (value is HiveObjectMixin && value.box == null) value.markAdded();
    }
    return entries;
  }

  /// Implementation of [putAll]. If [onlyNew], throws a [KeyTakenException] if
  /// one of the keys is stored already.
  @protected
  Future<void> putEntries(
    Map<dynamic, dynamic> kvPairs, {
    bool onlyNew = false,
  });

  /// Not part of public API
  @protected
  Future<void> writeFrames(List<Frame> frames, {bool onlyNew = false}) =>
      onlyNew
          ? (backend as SharedStorageBackend)
              .writeNewFrames(frames, verbatim: isolated)
          : backend.writeFrames(frames, verbatim: isolated);

  @override
  Future<void> putAt(int index, E value) {
    return putAll({keystore.keyAt(index): value});
  }

  @override
  Future<void> deleteAt(int index) {
    return delete(keystore.keyAt(index));
  }

  @override
  Future<void> compact() async {
    checkOpen();

    if (!backend.supportsCompaction) return;
    if (keystore.deletedEntries == 0) return;

    await (_scheduledCompaction ??= _compact());
  }

  Future<void> _compact() async {
    try {
      await backend.compact(_framesForCompaction());
    } catch (_) {
      _scheduledCompaction = null;
      rethrow;
    }
    keystore.resetDeletedEntries();
  }

  Iterable<Frame> _framesForCompaction() sync* {
    _scheduledCompaction = null;
    yield* keystore.framesForCompaction();
  }

  /// Not part of public API
  @protected
  Future<void> performCompactionIfNeeded() async {
    if (!_open) return;
    if (!_compactionStrategy(keystore.length, keystore.deletedEntries)) return;

    try {
      await compact();
    } catch (e) {
      // The write that triggered the compaction was successful
      Logger.w('Could not compact box "$name": $e');
    }
  }

  @override
  Future<void> close() => _closing ??= _close(backend.close);

  Future<void> _close(Future<void> Function() closeBackend) {
    _open = false;
    hive.unregisterBox(name, this);
    HiveConnect.unregisterBox(this);

    final closing = Future.sync(() async {
      await keystore.close();
      await closeBackend();
    });
    hive.trackClosing(name, closing);
    return closing;
  }

  @override
  Future<void> deleteFromDisk() => _deleting ??= _deleteFromDisk();

  Future<void> _deleteFromDisk() async {
    try {
      if (_open) {
        await (_closing = _close(backend.deleteFromDisk));
      } else {
        if (hive.isOpening(name)) {
          throw HiveError('The box "$name" is being opened again.');
        }
        final deleting = _deleteClosed();
        hive.trackClosing(name, deleting);
        await deleting;
      }
    } catch (_) {
      _deleting = null;
      rethrow;
    }
  }

  Future<void> _deleteClosed() async {
    try {
      await _closing;
    } catch (_) {
      // Reported by close()
    }
    if (hive.getBoxWithoutCheckInternal(name) != null) {
      throw HiveError('The box "$name" has been opened again.');
    }
    await backend.deleteFromDisk();
  }

  @override
  TypeRegistry get typeRegistry => hive;

  @override
  Future<Iterable<InspectorFrame>> getFrames() async =>
      keystore.frames.map(InspectorFrame.fromFrame);
}

class _NullBoxBase<E> implements BoxBase<E> {
  @override
  Never add(E value) => throw UnimplementedError();

  @override
  Never addAll(Iterable<E> values) => throw UnimplementedError();

  @override
  Never clear() => throw UnimplementedError();

  @override
  Never close() => throw UnimplementedError();

  @override
  Never compact() => throw UnimplementedError();

  @override
  Never containsKey(key) => throw UnimplementedError();

  @override
  Never delete(key) => throw UnimplementedError();

  @override
  Never deleteAll(Iterable keys) => throw UnimplementedError();

  @override
  Never deleteAt(int index) => throw UnimplementedError();

  @override
  Never deleteFromDisk() => throw UnimplementedError();

  @override
  Never get isEmpty => throw UnimplementedError();

  @override
  Never get isNotEmpty => throw UnimplementedError();

  @override
  Never get isOpen => throw UnimplementedError();

  @override
  Never keyAt(int index) => throw UnimplementedError();

  @override
  Never get keys => throw UnimplementedError();

  @override
  Never get lazy => throw UnimplementedError();

  @override
  Never get length => throw UnimplementedError();

  @override
  Never get name => throw UnimplementedError();

  @override
  Never get path => throw UnimplementedError();

  @override
  Never put(key, E value) => throw UnimplementedError();

  @override
  Never putAll(Map<dynamic, E> entries) => throw UnimplementedError();

  @override
  Never putAt(int index, E value) => throw UnimplementedError();

  @override
  Never watch({key}) => throw UnimplementedError();

  @override
  Never flush() => throw UnimplementedError();
}
