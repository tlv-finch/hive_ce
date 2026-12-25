import 'dart:async';
import 'dart:collection';
import 'dart:math';
import 'dart:typed_data';

import 'package:hive_ce/hive_ce.dart';
import 'package:hive_ce/src/backend/storage_backend_memory.dart';
import 'package:hive_ce/src/box/box_base_impl.dart';
import 'package:hive_ce/src/box/box_impl.dart';
import 'package:hive_ce/src/box/default_compaction_strategy.dart';
import 'package:hive_ce/src/box/default_key_comparator.dart';
import 'package:hive_ce/src/box/lazy_box_impl.dart';
import 'package:hive_ce/src/connect/hive_connect.dart';
import 'package:hive_ce/src/isolate/isolate_debug_name/isolate_debug_name.dart';
import 'package:hive_ce/src/isolate/isolated_hive_impl/hive_isolate_name.dart';
import 'package:hive_ce/src/registry/type_registry_impl.dart';
import 'package:hive_ce/src/util/extensions.dart';
import 'package:hive_ce/src/util/logger.dart';
import 'package:hive_ce/src/util/type_utils.dart';
import 'package:meta/meta.dart';

import 'package:hive_ce/src/backend/storage_backend.dart';

/// Not part of public API
class HiveImpl extends TypeRegistryImpl implements HiveInterface {
  static final BackendManagerInterface _defaultBackendManager =
      BackendManager.select();

  final _boxes = HashMap<String, BoxBaseImpl>();
  final _openingBoxes = HashMap<String, Future>();

  /// Boxes that are being closed or deleted. These futures never fail.
  final _closingBoxes = HashMap<String, Future<void>>();

  /// The path and collection of each open box
  final _boxLocations = HashMap<String, (String?, String?)>();
  BackendManagerInterface? _managerOverride;
  final _secureRandom = Random.secure();

  /// Whether this Hive instance is isolated
  var _isolated = false;

  /// Set [_isolated] to true
  void setIsolated() => _isolated = true;

  /// Not part of public API
  @visibleForTesting
  String? homePath;

  /// either returns the preferred [BackendManagerInterface] or the
  /// platform default fallback
  BackendManagerInterface get _manager =>
      _managerOverride ?? _defaultBackendManager;

  @override
  void init(
    String? path, {
    HiveStorageBackendPreference backendPreference =
        HiveStorageBackendPreference.native,
  }) {
    if (Logger.unsafeIsolateWarning &&
        !{'main', hiveIsolateName}.contains(isolateDebugName) &&
        // Do not print this warning if this code is running in a test
        !isolateDebugName.startsWith('test_suite')) {
      Logger.w(HiveWarning.unsafeIsolate);
    }
    homePath = path;
    _managerOverride = BackendManager.select(backendPreference);
  }

  Future<BoxBase<E>> _openBox<E>(
    String name,
    bool lazy,
    HiveCipher? cipher,
    int? keyCrc,
    KeyComparator comparator,
    CompactionStrategy compaction,
    bool recovery,
    String? path,
    Uint8List? bytes,
    String? collection,
  ) async {
    assert(path == null || bytes == null);
    assert(
      name.length <= 255 && name.isAscii,
      'Box names need to be ASCII Strings with a max length of 255.',
    );
    typedMapOrIterableCheck<E>();

    name = name.toLowerCase();
    while (!isBoxOpen(name)) {
      final pending = _openingBoxes[name] ?? _closingBoxes[name];
      if (pending == null) break;
      await pending;
    }
    if (isBoxOpen(name)) {
      if (lazy) {
        return lazyBox(name);
      } else {
        return box(name);
      }
    } else {
      final completer = Completer();
      _openingBoxes[name] = completer.future;

      final location = (path ?? homePath, collection);
      BoxBaseImpl<E>? newBox;
      try {
        StorageBackend backend;
        if (bytes != null) {
          backend = StorageBackendMemory(bytes, cipher, keyCrc);
        } else {
          backend = await _manager.open(
            name,
            path ?? homePath,
            recovery,
            cipher,
            keyCrc,
            collection,
          );
        }

        if (lazy) {
          newBox = LazyBoxImpl<E>(
            this,
            name,
            comparator,
            compaction,
            backend,
            isolated: _isolated,
          );
        } else {
          newBox = BoxImpl<E>(
            this,
            name,
            comparator,
            compaction,
            backend,
            isolated: _isolated,
          );
        }

        await newBox.initialize();
        _boxes[name] = newBox;
        _boxLocations[name] = location;

        completer.complete();

        if (!_isolated) HiveConnect.registerBox(newBox);

        return newBox;
      } catch (error, stackTrace) {
        try {
          await newBox?.close();
        } catch (_) {
          // Keep the original error
        }
        completer.completeError(error, stackTrace);
        rethrow;
      } finally {
        _openingBoxes.remove(name)?.ignore();
      }
    }
  }

  @override
  Future<Box<E>> openBox<E>(
    String name, {
    HiveCipher? encryptionCipher,
    int? keyCrc,
    KeyComparator keyComparator = defaultKeyComparator,
    CompactionStrategy compactionStrategy = defaultCompactionStrategy,
    bool crashRecovery = true,
    String? path,
    Uint8List? bytes,
    String? collection,
    @Deprecated('Use encryptionCipher instead') List<int>? encryptionKey,
  }) async {
    if (encryptionKey != null) {
      encryptionCipher = HiveAesCipher(encryptionKey);
    }
    return await _openBox<E>(
      name,
      false,
      encryptionCipher,
      keyCrc,
      keyComparator,
      compactionStrategy,
      crashRecovery,
      path,
      bytes,
      collection,
    ) as Box<E>;
  }

  @override
  Future<LazyBox<E>> openLazyBox<E>(
    String name, {
    HiveCipher? encryptionCipher,
    int? keyCrc,
    KeyComparator keyComparator = defaultKeyComparator,
    CompactionStrategy compactionStrategy = defaultCompactionStrategy,
    bool crashRecovery = true,
    String? path,
    String? collection,
    @Deprecated('Use encryptionCipher instead') List<int>? encryptionKey,
  }) async {
    if (encryptionKey != null) {
      encryptionCipher = HiveAesCipher(encryptionKey);
    }
    return await _openBox<E>(
      name,
      true,
      encryptionCipher,
      keyCrc,
      keyComparator,
      compactionStrategy,
      crashRecovery,
      path,
      null,
      collection,
    ) as LazyBox<E>;
  }

  BoxBase<E> _getBoxInternal<E>(String name, [bool? lazy]) {
    final lowerCaseName = name.toLowerCase();
    final box = _boxes[lowerCaseName];
    if (box != null) {
      if ((lazy == null || box.lazy == lazy) && box.valueType == E) {
        return box as BoxBase<E>;
      } else {
        final typeName = box is LazyBox
            ? 'LazyBox<${box.valueType}>'
            : 'Box<${box.valueType}>';
        throw HiveError('The box "$lowerCaseName" is already open '
            'and of type $typeName.');
      }
    } else {
      throw HiveError('Box not found. Did you forget to call Hive.openBox()?');
    }
  }

  /// Not part of public API
  BoxBase? getBoxWithoutCheckInternal(String name) {
    final lowerCaseName = name.toLowerCase();
    return _boxes[lowerCaseName];
  }

  @override
  Box<E> box<E>(String name) => _getBoxInternal<E>(name, false) as Box<E>;

  @override
  LazyBox<E> lazyBox<E>(String name) =>
      _getBoxInternal<E>(name, true) as LazyBox<E>;

  @override
  bool isBoxOpen(String name) {
    return _boxes.containsKey(name.toLowerCase());
  }

  @override
  Future<void> close() => _forAllBoxes((box) => box.close());

  Future<void> _forAllBoxes(Future<void> Function(BoxBaseImpl box) action) {
    return Future.wait([
      ..._closingBoxes.values,
      for (final box in _boxes.values.toList()) action(box),
      for (final MapEntry(key: name, value: opening)
          in _openingBoxes.entries.toList())
        opening.then(
          (_) async {
            final box = _boxes[name];
            if (box != null) await action(box);
          },
          onError: (_) {}, // Reported by openBox()
        ),
    ]);
  }

  /// Not part of public API
  void unregisterBox(String name, BoxBaseImpl box) {
    name = name.toLowerCase();
    // Another box can have been opened with this name
    if (!identical(_boxes[name], box)) return;
    _boxes.remove(name);
    _boxLocations.remove(name);
  }

  /// Not part of public API
  bool isOpening(String name) => _openingBoxes.containsKey(name);

  /// Makes opening or deleting the box [name] wait for [closing]
  void trackClosing(String name, Future<void> closing) {
    // Let the caller of close() continue first
    FutureOr<void> done([_]) => Future.microtask(() {});
    final tracked = Future.wait([
      closing.then(done, onError: done),
      if (_closingBoxes[name] case final previous?) previous,
    ]);
    _closingBoxes[name] = tracked;
    tracked.whenComplete(() {
      if (identical(_closingBoxes[name], tracked)) _closingBoxes.remove(name);
    });
  }

  @override
  Future<void> deleteBoxFromDisk(
    String name, {
    String? path,
    String? collection,
  }) async {
    final lowerCaseName = name.toLowerCase();
    while (true) {
      final pending =
          _openingBoxes[lowerCaseName] ?? _closingBoxes[lowerCaseName];
      if (pending == null) break;
      try {
        await pending;
      } catch (_) {
        // Reported by openBox()
      }
    }

    final box = _boxes[lowerCaseName];
    if (box != null && isOpenAt(lowerCaseName, path, collection)) {
      await box.deleteFromDisk();
    } else {
      final deleting =
          _manager.deleteBox(lowerCaseName, path ?? homePath, collection);
      trackClosing(lowerCaseName, deleting);
      await deleting;
    }
  }

  /// Whether the open box [name] is the one at [path]
  bool isOpenAt(String name, String? path, String? collection) {
    if (path == null && collection == null) return true;
    final (boxPath, boxCollection) = _boxLocations[name]!;
    return collection == boxCollection &&
        BackendManager.isSamePath(path ?? homePath, boxPath);
  }

  @override
  Future<void> deleteFromDisk() => _forAllBoxes((box) => box.deleteFromDisk());

  @override
  List<int> generateSecureKey() {
    return _secureRandom.nextBytes(32);
  }

  @override
  Future<bool> boxExists(
    String name, {
    String? path,
    String? collection,
  }) async {
    final lowerCaseName = name.toLowerCase();
    return await _manager.boxExists(
      lowerCaseName,
      path ?? homePath,
      collection,
    );
  }
}
