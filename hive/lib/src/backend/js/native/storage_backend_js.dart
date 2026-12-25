import 'dart:async';
import 'dart:js_interop';
import 'dart:js_interop_unsafe';
import 'dart:typed_data';

import 'package:hive_ce/hive_ce.dart';
import 'package:hive_ce/src/backend/js/native/database.dart';
import 'package:hive_ce/src/backend/js/native/encoded_value.dart';
import 'package:hive_ce/src/backend/js/native/utils.dart';
import 'package:hive_ce/src/backend/storage_backend.dart';
import 'package:hive_ce/src/binary/frame.dart';
import 'package:hive_ce/src/box/keystore.dart';
import 'package:hive_ce/src/registry/type_registry_impl.dart';
import 'package:hive_ce/src/util/logger.dart';
import 'package:meta/meta.dart';
import 'package:web/web.dart';

/// Handles all IndexedDB related tasks
class StorageBackendJs extends StorageBackend implements SharedStorageBackend {
  /// If this is a WASM environment
  @visibleForTesting
  static const isWasm = bool.fromEnvironment('dart.tool.dart2wasm');

  final DatabaseConnection _connection;
  final HiveCipher? _cipher;

  /// TODO: Document this!
  final String objectStoreName;

  TypeRegistry _registry;

  Keystore? _keystore;

  /// Not part of public API
  StorageBackendJs(
    IDBDatabase db,
    this._cipher,
    this.objectStoreName, [
    this._registry = TypeRegistryImpl.nullImpl,
  ]) : _connection = DatabaseConnection(db);

  @override
  String? get path => null;

  @override
  var supportsCompaction = false;

  /// Not part of public API
  @visibleForTesting
  JSAny? encodeValue(Frame frame) {
    final value = frame.value;
    if (_cipher == null) {
      if (value == null) {
        return null;
      } else if (value is Uint8List) {
        if (!isEncoded(value)) {
          // The list may be a view, so copy when it does not span its buffer
          final bytes = value.lengthInBytes == value.buffer.lengthInBytes
              ? value
              : Uint8List.fromList(value);
          return bytes.buffer.toJS;
        }
      } else if (value is double || value is bool || value is String) {
        // Ints and lists need type IDs to survive the round trip through JS
        return value.jsify();
      }
    }

    return encodeBytes(value, _cipher, _registry);
  }

  /// Not part of public API
  @visibleForTesting
  Object? decodeValue(JSAny? value) {
    if (value.isA<JSArrayBuffer>()) {
      final bytes = Uint8List.view((value as JSArrayBuffer).toDart);
      return isEncoded(bytes) ? decodeBytes(bytes, _cipher, _registry) : bytes;
    } else {
      return value.dartify();
    }
  }

  /// Not part of public API
  @visibleForTesting
  IDBObjectStore getStore(bool write) {
    return _connection.db
        .transaction(objectStoreName.toJS, write ? 'readwrite' : 'readonly')
        .objectStore(objectStoreName);
  }

  Future<void> _ensureConnected() async {
    if (_connection.isLost) await _connection.reopen();
  }

  /// Not part of public API
  @visibleForTesting
  Future<List<Object>> getKeys({bool cursor = false}) async {
    return await _readKeys(getStore(false), cursor: cursor);
  }

  Future<List<Object>> _readKeys(
    IDBObjectStore store, {
    bool cursor = false,
  }) async {
    if (store.has('getAllKeys') && !cursor) {
      final result = await store.getAllKeys(null).asFuture<JSArray>();
      return result.toDart
          .map((e) {
            if (e.isA<JSNumber>()) {
              e as JSNumber;
              return e.toDartInt;
            } else if (e.isA<JSString>()) {
              e as JSString;
              return e.toDart;
            }
          })
          .whereType<Object>()
          .toList();
    } else {
      return await store
          .iterate()
          .map((e) => e.key.dartify())
          .where((e) => e is Object)
          .cast<Object>()
          .toList();
    }
  }

  /// Not part of public API
  @visibleForTesting
  Future<Iterable<Object?>> getValues({bool cursor = false}) async {
    return await _readValues(getStore(false), cursor: cursor);
  }

  Future<Iterable<Object?>> _readValues(
    IDBObjectStore store, {
    bool cursor = false,
  }) async {
    if (store.has('getAll') && !cursor) {
      final result = await store.getAll(null).asFuture<JSArray>();
      return result.toDart.map(decodeValue);
    } else {
      return await store.iterate().map((e) => decodeValue(e.value)).toList();
    }
  }

  @override
  Future<int> initialize(
    TypeRegistry registry,
    Keystore keystore,
    bool lazy, {
    bool isolated = false,
  }) async {
    _registry = registry;
    _keystore = keystore;
    await _ensureConnected();
    await checkKey(getStore(false), _cipher, registry);
    await _ensureConnected();
    if (!lazy) {
      // One transaction, so that no other tab can write in between
      final store = getStore(false);
      final keysFuture = _readKeys(store);
      final valuesFuture = _readValues(store);
      final [keys as List<Object>, values] =
          await Future.wait([keysFuture, valuesFuture]);
      var i = 0;
      for (final value in values) {
        final key = keys[i++];
        keystore.insert(Frame(key, value), notify: false);
      }
    } else {
      for (final key in await getKeys()) {
        keystore.insert(Frame.lazy(key), notify: false);
      }
    }

    return 0;
  }

  @override
  Future<Object?> readValue(Frame frame, {bool verbatim = false}) async {
    await _ensureConnected();
    final value = await getStore(false).get(frame.key.jsify()).asFuture();
    return decodeValue(value);
  }

  List<JSAny?> _encodeValues(List<Frame> frames) => [
        for (final frame in frames) frame.deleted ? null : encodeValue(frame),
      ];

  /// Lets a write that could not be encoded fail after the ones before it
  Future<void> _waitForWrites() {
    final store = getStore(true);
    // External JS interop members cannot be torn off.
    // ignore: unnecessary_lambdas
    return store.transaction.run(() => store.count());
  }

  @override
  Future<void> writeFrames(List<Frame> frames, {bool verbatim = false}) async {
    if (frames.isEmpty) return;

    await _ensureConnected();
    // Writes have to start before the box is closed, so do not await more
    final List<JSAny?> values;
    try {
      values = _encodeValues(frames);
    } catch (_) {
      await _waitForWrites();
      rethrow;
    }
    final store = getStore(true);
    await store.transaction.run(() {
      for (final (i, frame) in frames.indexed) {
        final key = frame.key.jsify();
        frame.deleted ? store.delete(key) : store.put(values[i], key);
      }
    });
  }

  @override
  Future<void> writeNewFrames(
    List<Frame> frames, {
    bool verbatim = false,
  }) async {
    if (frames.isEmpty) return;

    await _ensureConnected();
    // Writes have to start before the box is closed, so do not await more
    final List<JSAny?> values;
    try {
      values = _encodeValues(frames);
    } catch (_) {
      await _waitForWrites();
      rethrow;
    }
    final store = getStore(true);
    var taken = false;
    try {
      await store.transaction.run(() {
        for (final (i, frame) in frames.indexed) {
          final request = store.add(values[i], frame.key.jsify());
          request.onerror = (Event e) {
            if (request.error?.name == 'ConstraintError') taken = true;
          }.toJS;
        }
      });
    } catch (_) {
      if (taken) throw KeyTakenException();
      rethrow;
    }
  }

  @override
  Future<void> skipStoredKeys() async {
    await _ensureConnected();
    for (final key in await getKeys()) {
      if (key is int) _keystore?.updateAutoIncrement(key);
    }
  }

  @override
  Future<List<Frame>> compact(Iterable<Frame> frames) {
    throw UnsupportedError('Not supported');
  }

  @override
  Future<void> clear() async {
    await _ensureConnected();
    final store = getStore(true);
    // External JS interop members cannot be torn off.
    // ignore: unnecessary_lambdas
    await store.transaction.run(() => store.clear());
  }

  @override
  Future<void> close() {
    _connection.close();
    return Future.value();
  }

  @override
  Future<void> deleteFromDisk() async {
    final databaseName = _connection.db.name;
    Logger.d('Delete $databaseName // $objectStoreName from disk');

    _connection.close();
    await deleteObjectStore(databaseName, objectStoreName);
  }

  @override
  Future<void> flush() => Future.value();
}
