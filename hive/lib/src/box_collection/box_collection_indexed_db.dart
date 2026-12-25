import 'dart:async';
import 'dart:convert';
import 'dart:js_interop';
import 'dart:js_interop_unsafe';

import 'package:hive_ce/hive_ce.dart';
import 'package:hive_ce/src/backend/js/native/database.dart';
import 'package:hive_ce/src/backend/js/native/encoded_value.dart';
import 'package:hive_ce/src/backend/js/native/utils.dart';
import 'package:hive_ce/src/box_collection/box_collection_stub.dart'
    as implementation;
import 'package:hive_ce/src/box_collection/stored_value.dart';
import 'package:hive_ce/src/registry/type_registry_impl.dart';
import 'package:web/web.dart';

/// represents a [BoxCollection] for raw use with indexed DB
class BoxCollection implements implementation.BoxCollection {
  final DatabaseConnection _connection;
  final HiveCipher? _cipher;
  @override
  final Set<String> boxNames;

  /// TODO: Document this!
  BoxCollection(IDBDatabase db, this.boxNames, [this._cipher])
      : _connection = DatabaseConnection(db);

  /// TODO: Document this!
  static Future<BoxCollection> open(
    String name,
    Set<String> boxNames, {
    String? path,
    HiveCipher? key,
  }) async {
    final db =
        await openDatabase(name, boxNames, cipher: key, autoIncrement: true);
    return BoxCollection(db, boxNames, key);
  }

  @override
  String get name => _connection.db.name;

  @override
  Future<CollectionBox<V>> openBox<V>(
    String name, {
    bool preload = false,
    implementation.CollectionBox<V> Function(String, BoxCollection)? boxCreator,
    V Function(Map<String, dynamic>)? fromJson,
  }) async {
    if (!boxNames.contains(name)) {
      throw Exception(
        'Box with name $name is not in the known box names of this collection.',
      );
    }
    final i = _openBoxes.indexWhere((box) => box.name == name);
    if (i != -1) {
      return _openBoxes[i] as CollectionBox<V>;
    }
    final opening = _openingBoxes[name];
    if (opening != null) {
      return await opening as CollectionBox<V>;
    }

    Future<CollectionBox<V>> create() async {
      final box = boxCreator?.call(name, this) as CollectionBox<V>? ??
          CollectionBox<V>(name, this, fromJson);
      await checkKey(
        (await _transaction([name], 'readonly')).objectStore(name),
        _cipher,
        TypeRegistryImpl.nullImpl,
      );
      if (preload) {
        box._cache.addAll(await box.getAllValues());
      }
      _openBoxes.add(box);
      return box;
    }

    final future = _openingBoxes[name] = create();
    try {
      return await future;
    } finally {
      _openingBoxes.remove(name)?.ignore();
    }
  }

  final List<CollectionBox> _openBoxes = [];

  final _openingBoxes = <String, Future<CollectionBox>>{};

  Future<IDBTransaction> _transaction(
    List<String> boxNames,
    IDBTransactionMode mode,
  ) async {
    if (_connection.isLost) await _connection.reopen();
    return _connection.db
        .transaction(boxNames.map((e) => e.toJS).toList().toJS, mode);
  }

  /// The transaction whose action is calling. Other code that writes in the
  /// meantime does not take part in it.
  _Transaction? get _currentTransaction {
    final transaction = Zone.current[this] as _Transaction?;
    return transaction != null && transaction.isActive ? transaction : null;
  }

  /// Runs [action], then stores everything it wrote at once. Completes when
  /// the writes are stored. If [action] throws or the writes cannot be stored,
  /// none of them is.
  @override
  Future<void> transaction(
    Future<void> Function() action, {
    List<String>? boxNames,
    bool readOnly = false,
  }) async {
    if (_currentTransaction != null) {
      await action();
      return;
    }
    final transaction = _Transaction();
    try {
      await runZoned(action, zoneValues: {this: transaction});
    } finally {
      transaction.isActive = false;
    }
    if (transaction.writes.isEmpty) return;
    await _store(transaction.writes, readOnly ? 'readonly' : 'readwrite');
  }

  /// Completes when [writes] are stored, or with an error when none of them is
  Future<void> _store(
    Map<CollectionBox, _BoxWrites> writes,
    IDBTransactionMode mode,
  ) async {
    for (final box in writes.keys) {
      box._pendingWrites++;
    }
    try {
      final txn =
          await _transaction([for (final box in writes.keys) box.name], mode);
      await txn.run(() {
        writes.forEach(
          (box, writes) => writes.requestIn(txn.objectStore(box.name)),
        );
      });
      writes.forEach((box, writes) => box._updateCache(writes));
    } finally {
      for (final box in writes.keys) {
        box._pendingWrites--;
      }
    }
  }

  @override
  void close() => _connection.close();

  @override
  Future<void> deleteFromDisk() async {
    for (final box in _openBoxes) {
      box._cache.clear();
      box._cachedKeys = null;
    }
    _openBoxes.clear();
    _connection.close();
    await deleteDatabase(name);
  }
}

class _Transaction {
  final writes = <CollectionBox, _BoxWrites>{};
  var isActive = true;
}

/// What a series of writes to one box amounts to
class _BoxWrites {
  /// Whether everything stored before is deleted
  var cleared = false;

  /// The new values by key, null for deleted keys
  final values = <String, ({Object value, JSAny? stored})?>{};

  void add(_BoxWrites later) {
    if (later.cleared) {
      cleared = true;
      values.clear();
    }
    values.addAll(later.values);
  }

  List<IDBRequest> requestIn(IDBObjectStore store) => [
        if (cleared) store.clear(),
        for (final MapEntry(:key, :value) in values.entries)
          value == null
              ? store.delete(key.toJS)
              : store.put(value.stored, key.toJS),
      ];
}

/// TODO: Document this!
class CollectionBox<V> implements implementation.CollectionBox<V> {
  @override
  final String name;
  @override
  final BoxCollection boxCollection;
  @override
  final V Function(Map<String, dynamic>)? fromJson;

  final Map<String, V?> _cache = {};
  Set<String>? _cachedKeys;

  /// While writes are under way, reads go to IndexedDB, which answers them in
  /// the order the calls were made
  var _pendingWrites = 0;

  var _plainValuesWarningPrinted = false;

  /// TODO: Document this!
  CollectionBox(this.name, this.boxCollection, this.fromJson);

  @override
  Future<List<String>> getAllKeys([IDBTransaction? txn]) async {
    final writes = _uncommittedWrites(txn);
    final keys = {
      if (!writes.cleared) ...await _readAllKeys(txn),
    };
    writes.values.forEach(
      (key, value) => value == null ? keys.remove(key) : keys.add(key),
    );
    return keys.toList();
  }

  Future<Iterable<String>> _readAllKeys(IDBTransaction? txn) async {
    final cachedKeys = _cachedKeys;
    if (cachedKeys != null && _pendingWrites == 0) return cachedKeys;
    final store = await _objectStore(txn);
    final result = await store.getAllKeys(null).asFuture<JSArray>();
    final keys = result.toDart.map((e) => (e as JSString).toDart).toSet();
    if (txn == null) _cachedKeys = keys;
    return keys;
  }

  @override
  Future<Map<String, V>> getAllValues([IDBTransaction? txn]) async {
    final writes = _uncommittedWrites(txn);
    final map = {
      if (!writes.cleared) ...await _readAllValues(txn),
    };
    writes.values.forEach(
      (key, value) =>
          value == null ? map.remove(key) : map[key] = value.value as V,
    );
    return map;
  }

  Future<Map<String, V>> _readAllValues(IDBTransaction? txn) async {
    final store = await _objectStore(txn);
    final map = <String, V>{};
    if (store.has('getAllKeys') && store.has('getAll')) {
      final keysFuture = store.getAllKeys(null).asFuture<JSArray>();
      final valuesFuture = store.getAll(null).asFuture<JSArray>();
      final results = await Future.wait([keysFuture, valuesFuture]);
      final keys = results[0].toDart;
      final values = results[1].toDart;
      for (var i = 0; i < keys.length; i++) {
        map[(keys[i] as JSString).toDart] = _decodeValue(values[i]) as V;
      }
      return map;
    }

    await for (final entry in store.iterate()) {
      map[(entry.key as JSString).toDart] = _decodeValue(entry.value) as V;
    }
    return map;
  }

  @override
  Future<V?> get(String key, [IDBTransaction? txn]) async =>
      (await getAll([key], txn)).single;

  @override
  Future<List<V?>> getAll(List<String> keys, [IDBTransaction? txn]) async {
    // Only used before the first await, so this needs no copy
    final writes = (txn == null
            ? boxCollection._currentTransaction?.writes[this]
            : null) ??
        _BoxWrites();
    final uncommitted = {
      for (final key in keys)
        if (writes.cleared || writes.values.containsKey(key))
          key: writes.values[key]?.value as V?,
    };
    final others = keys.where((key) => !uncommitted.containsKey(key)).toList();
    final values = {...await _readAll(others, txn), ...uncommitted};
    return [for (final key in keys) values[key]];
  }

  Future<Map<String, V?>> _readAll(
    List<String> keys,
    IDBTransaction? txn,
  ) async {
    if (_pendingWrites == 0 && keys.every(_cache.containsKey)) {
      return {for (final key in keys) key: _cache[key]};
    }
    final store = await _objectStore(txn);
    final list = await Future.wait(
      keys.map((e) => store.get(e.toJS).asFuture<JSAny?>()),
    );
    final values = {
      for (var i = 0; i < keys.length; i++) keys[i]: _decodeValue(list[i]),
    };
    if (txn == null) _cache.addAll(values);
    return values;
  }

  Future<IDBObjectStore> _objectStore(IDBTransaction? txn) async {
    txn ??= await boxCollection._transaction([name], 'readonly');
    return txn.objectStore(name);
  }

  /// A copy of what the transaction that is calling wrote so far
  _BoxWrites _uncommittedWrites(IDBTransaction? txn) {
    final writes = _BoxWrites();
    final transaction = boxCollection._currentTransaction;
    if (txn == null && transaction != null) {
      final uncommitted = transaction.writes[this];
      if (uncommitted != null) writes.add(uncommitted);
    }
    return writes;
  }

  V? _decodeValue(JSAny? val) {
    if (val == null) return null;
    final Object? value;
    final bytes = encodedBytesOf(val);
    final cipher = boxCollection._cipher;
    if (bytes != null) {
      // Values stored without a key are never encoded
      if (cipher == null) {
        throw HiveError(
          'The values in $name are encrypted. Open the collection with its'
          ' encryption key.',
        );
      }
      value = decodeBytes(bytes, cipher, TypeRegistryImpl.nullImpl);
    } else {
      // Up to 2.19.3 the key was ignored, so older values are not encrypted
      if (cipher != null && !_plainValuesWarningPrinted) {
        _plainValuesWarningPrinted = true;
        warnAboutPlainValues(boxCollection.name, name);
      }
      value = val.dartify();
    }
    final fromJson = this.fromJson;
    if (fromJson != null) {
      return fromJson((value as Map).cast<String, dynamic>());
    }
    return castStoredValue<V>(value);
  }

  JSAny? _encodeValue(V val) {
    JSAny? value;
    if (_isPrimitive(val)) {
      value = val.jsify();
    } else {
      if (fromJson == null) {
        throw HiveError(
          'Non-primitive CollectionBoxes must be provided a fromJson converter',
        );
      }
      try {
        value = (jsonDecode(jsonEncode(val)) as Map).jsify();
      } catch (_) {
        throw HiveError(
          'Failed to convert type $V to JSON. Non-primitive types must implement a toJson method to be stored in a CollectionBox.',
        );
      }
    }

    final cipher = boxCollection._cipher;
    if (cipher == null) return value;
    // Encrypt what a read without a key would give
    return encodeBytes(value.dartify(), cipher, TypeRegistryImpl.nullImpl);
  }

  @override
  Future<void> put(String key, V val, [Object? transaction]) async {
    IDBTransaction? txn;
    if ((transaction as JSAny?).isA<IDBTransaction>()) {
      txn = transaction as IDBTransaction;
    }
    if (val == null) {
      return await delete(key, txn);
    }
    final write = (value: val as Object, stored: _encodeValue(val));
    await _write(_BoxWrites()..values[key] = write, txn);
  }

  bool _isPrimitive(Object? val) {
    return val == null ||
        val is num ||
        val is bool ||
        val is String ||
        (val is Iterable && val.every(_isPrimitive)) ||
        (val is Map &&
            val.entries.every(
              (entry) => _isPrimitive(entry.key) && _isPrimitive(entry.value),
            ));
  }

  @override
  Future<void> delete(String key, [IDBTransaction? txn]) =>
      deleteAll([key], txn);

  @override
  Future<void> deleteAll(List<String> keys, [IDBTransaction? txn]) async {
    if (keys.isEmpty) return;

    final writes = _BoxWrites();
    for (final key in keys) {
      writes.values[key] = null;
    }
    await _write(writes, txn);
  }

  @override
  Future<void> clear([IDBTransaction? txn]) =>
      _write(_BoxWrites()..cleared = true, txn);

  Future<void> _write(_BoxWrites writes, IDBTransaction? txn) async {
    if (txn != null) {
      // The caller decides whether this is committed, so cache nothing
      _forget(writes);
      final requests = writes.requestIn(txn.objectStore(name));
      await Future.wait(requests.map((request) => request.asFuture<JSAny?>()));
      _forget(writes);
      return;
    }

    final transaction = boxCollection._currentTransaction;
    if (transaction != null) {
      transaction.writes.putIfAbsent(this, _BoxWrites.new).add(writes);
      return;
    }

    await boxCollection._store({this: writes}, 'readwrite');
  }

  void _forget(_BoxWrites writes) {
    if (writes.cleared) _cache.clear();
    writes.values.keys.forEach(_cache.remove);
    _cachedKeys = null;
  }

  void _updateCache(_BoxWrites writes) {
    if (writes.cleared) {
      _cache.clear();
      _cachedKeys = null;
    }
    writes.values.forEach((key, value) {
      _cache[key] = value?.value as V?;
      value == null ? _cachedKeys?.remove(key) : _cachedKeys?.add(key);
    });
  }

  @override
  Future<void> flush() => Future.value();
}
