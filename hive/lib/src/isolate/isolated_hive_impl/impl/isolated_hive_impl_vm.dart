import 'dart:async';
import 'dart:isolate';
import 'dart:typed_data';

import 'package:hive_ce/hive_ce.dart';
import 'package:hive_ce/src/connect/hive_connect.dart';
import 'package:hive_ce/src/isolate/handler/isolate_entry_point.dart';
import 'package:hive_ce/src/isolate/handler/isolated_hive_handler.dart';
import 'package:hive_ce/src/isolate/isolated_box_impl/isolated_box_impl_vm.dart';
import 'package:hive_ce/src/isolate/isolated_hive_impl/hive_isolate.dart';
import 'package:hive_ce/src/isolate/isolated_hive_impl/hive_isolate_name.dart';
import 'package:hive_ce/src/registry/type_registry_impl.dart';
import 'package:hive_ce/src/util/debug_utils.dart';
import 'package:hive_ce/src/util/logger.dart';
import 'package:hive_ce/src/util/type_utils.dart';
import 'package:isolate_channel/isolate_channel.dart';

/// Handles Hive operations in an isolate
class IsolatedHiveImpl extends TypeRegistryImpl
    implements IsolatedHiveInterface, HiveIsolate {
  /// How often to wait a second for a registered Hive isolate to respond
  ///
  /// A port does not tell whether its isolate is gone or busy, and starting a
  /// second Hive isolate while the first is alive can lose data. Only debug mode
  /// does so, because a hot restart can leave a stale port behind.
  ///
  /// This is not one long timeout because that could expire while the app is
  /// suspended, before the Hive isolate had a chance to respond.
  static final _connectAttempts = kDebugMode ? 2 : 60;

  /// Identifies this object to the Hive isolate
  final _client = Capability();

  IsolateNameServer? _isolateNameServer;
  String? _homePath;

  /// Whether [init] has succeeded once
  var _initialized = false;

  /// Whether calls can be sent to the Hive isolate
  var _ready = false;

  /// Completes when connected to the Hive isolate
  Future<void>? _connected;
  IsolateConnection? _connection;

  /// The port this object registered with the [_isolateNameServer]
  SendPort? _registeredPort;

  /// A registered port that did not respond in debug mode
  SendPort? _stalePort;

  /// Whether another isolate registered a Hive isolate while this one spawned
  var _lostRace = false;

  late IsolateMethodChannel _hiveChannel;
  late IsolateMethodChannel _boxChannel;

  final _boxes = <String, IsolatedBoxBaseImpl>{};
  final _openingBoxes = <String, Future>{};

  /// All boxes the Hive isolate has open for this client
  final _handles = <Capability, IsolatedBoxBaseImpl>{};

  /// Operations that still need the Hive isolate
  final _calls = <Future>{};

  @override
  IsolateConnection get connection => _connection!;

  late Future<IsolateConnection> Function() _spawnHiveIsolate =
      () => spawnIsolate(
            isolateEntryPoint,
            debugName: hiveIsolateName,
            onConnect: onConnect,
            onExit: onExit,
          );

  @override
  void onConnect(SendPort send) {
    final ins = _isolateNameServer;
    if (ins == null) return;

    final current = ins.lookupPortByName(hiveIsolateName);
    if (current == null || current == _stalePort) {
      ins.registerPortWithName(send, hiveIsolateName);
    }

    final registered = ins.lookupPortByName(hiveIsolateName);
    if (registered == send) {
      _registeredPort = send;
    } else {
      _lostRace = registered != null && registered != _stalePort;
    }
  }

  @override
  void onExit() => _removePort(_registeredPort);

  /// Remove the mapping of [port] unless another one has replaced it
  void _removePort(SendPort? port) {
    if (port == null) return;
    if (_isolateNameServer?.lookupPortByName(hiveIsolateName) == port) {
      _isolateNameServer?.removePortNameMapping(hiveIsolateName);
    }
  }

  @override
  set spawnHiveIsolate(Future<IsolateConnection> Function() spawnHiveIsolate) =>
      _spawnHiveIsolate = spawnHiveIsolate;

  @override
  Future<void> init(
    String? path, {
    IsolateNameServer? isolateNameServer,
  }) =>
      _track(() => _init(path, isolateNameServer));

  Future<void> _init(String? path, IsolateNameServer? isolateNameServer) async {
    _homePath = path;

    if (_connected != null) {
      await _connected;
      return _sendInit();
    }

    _isolateNameServer = isolateNameServer;
    if (Logger.noIsolateNameServerWarning && _isolateNameServer == null) {
      Logger.w(HiveWarning.noIsolateNameServer);
    }
    await _connect();
    _initialized = true;
  }

  Future<void> _sendInit() => _hiveChannel.invokeMethod(
        'init',
        {'path': _homePath, 'logger_level': Logger.level.name},
      );

  /// Connect to the Hive isolate if there is no connection
  Future<void> _connect() => _connected ??= () async {
        try {
          final connection = _connection ??= await _findOrSpawnHiveIsolate();

          _hiveChannel = IsolateMethodChannel('hive', connection)
            ..setMethodCallHandler(_handleMethodCall);
          _boxChannel = IsolateMethodChannel('box', connection);

          // The Hive isolate closes the boxes of isolates that have exited
          final exitPort =
              await _hiveChannel.invokeMethod<SendPort?>('connect', _client);
          if (exitPort != null) Isolate.current.addOnExitListener(exitPort);

          await _sendInit();
          _ready = true;
        } catch (_) {
          _connected = null;
          rethrow;
        }
      }();

  Future<IsolateConnection> _findOrSpawnHiveIsolate() async {
    while (true) {
      final send =
          _isolateNameServer?.lookupPortByName(hiveIsolateName) as SendPort?;
      if (send != null && send != _stalePort) {
        final connection = await _connectTo(send);
        if (connection != null) return connection;
        if (!kDebugMode) {
          throw HiveError(
            'The Hive isolate does not respond. It is either busy or gone.'
            ' If trying again does not help, restart the app.',
          );
        }

        _stalePort = send;
        _removePort(send);
        // Another isolate may have registered a new Hive isolate by now
        continue;
      }

      _lostRace = false;
      final connection = await _spawnHiveIsolate();
      if (!_lostRace) return connection;
      connection.close();
    }
  }

  /// Returns null if there is no response
  Future<IsolateConnection?> _connectTo(SendPort send) async {
    final connecting = connectToIsolate(send);
    for (var i = 0; i < _connectAttempts; i++) {
      try {
        return await connecting.timeout(const Duration(seconds: 1));
      } on TimeoutException {
        // Keep waiting
      }
    }
    connecting.then((connection) => connection.close()).ignore();
    return null;
  }

  /// Handle calls from the Hive isolate
  void _handleMethodCall(IsolateMethodCall call) {
    if (call.method != 'boxDeleted') return;
    for (final handle in call.arguments) {
      _handles.remove(handle)?.markClosed();
    }
  }

  Future<T> _track<T>(Future<T> Function() operation) async {
    final call = operation();
    _calls.add(call);
    try {
      return await call;
    } finally {
      _calls.remove(call);
    }
  }

  /// Not part of public API
  Future<T> invoke<T>(
    IsolateMethodChannel channel,
    String method,
    Map<String, dynamic> arguments,
  ) =>
      _track(() => channel.invokeMethod<T>(method, arguments));

  Future<T> _invokeHive<T>(String method, Map<String, dynamic> arguments) =>
      _track(() async {
        if (!_ready) await _reconnect();
        return await _hiveChannel.invokeMethod<T>(method, arguments);
      });

  Future<IsolatedBoxBase<E>> _openBox<E>(
    String name,
    bool lazy,
    HiveCipher? cipher,
    KeyComparator? comparator,
    CompactionStrategy? compaction,
    bool recovery,
    String? path,
    Uint8List? bytes,
    String? collection,
  ) async {
    if (!_ready) await _reconnect();
    final connection = this.connection;

    typedMapOrIterableCheck<E>();

    name = name.toLowerCase();
    if (isBoxOpen(name)) {
      if (lazy) {
        return lazyBox(name);
      } else {
        return box(name);
      }
    } else {
      if (_openingBoxes.containsKey(name)) {
        await _openingBoxes[name];
        if (lazy) {
          return lazyBox(name);
        } else {
          return box(name);
        }
      }

      final completer = Completer();
      _openingBoxes[name] = completer.future;

      try {
        final params = {
          'name': name,
          'lazy': lazy,
          'keyCrc': cipher?.calculateKeyCrc(),
          'keyComparator': comparator,
          'compactionStrategy': compaction,
          'crashRecovery': recovery,
          // The home path of the Hive isolate is the one of the last init call
          // of any isolate
          'path': bytes == null ? path ?? _homePath : path,
          'bytes': bytes,
          'collection': collection,
        };

        final newBox = lazy
            ? IsolatedLazyBoxImpl<E>(
                this,
                name,
                cipher,
                connection,
                _boxChannel,
              )
            : IsolatedBoxImpl<E>(
                this,
                name,
                cipher,
                connection,
                _boxChannel,
              );

        final unkeyed = await _invokeHive<bool?>(
          'openBox',
          {...params, 'client': _client, 'handle': newBox.handle},
        );
        _handles[newBox.handle] = newBox;

        if (cipher != null && unkeyed == true) {
          try {
            if (await newBox.hasOnlyForeignValues()) {
              throw HiveError('The box "$name" was not written with the given '
                  'encryption key.');
            }
          } catch (_) {
            await newBox.close();
            rethrow;
          }
        }

        _boxes[name] = newBox;

        completer.complete();

        HiveConnect.registerBox(newBox);

        return newBox;
      } catch (e, stackTrace) {
        final error =
            e is IsolateException && e.code == IsolatedHiveHandler.hiveErrorCode
                ? HiveError(e.message!)
                : e;
        completer.completeError(error, stackTrace);
        Error.throwWithStackTrace(error, stackTrace);
      } finally {
        _openingBoxes.remove(name)?.ignore();
      }
    }
  }

  @override
  Future<IsolatedBox<E>> openBox<E>(
    String name, {
    HiveCipher? encryptionCipher,
    KeyComparator? keyComparator,
    CompactionStrategy? compactionStrategy,
    bool crashRecovery = true,
    String? path,
    Uint8List? bytes,
    String? collection,
  }) async =>
      await _track(
        () => _openBox<E>(
          name,
          false,
          encryptionCipher,
          keyComparator,
          compactionStrategy,
          crashRecovery,
          path,
          bytes,
          collection,
        ),
      ) as IsolatedBox<E>;

  @override
  Future<IsolatedLazyBox<E>> openLazyBox<E>(
    String name, {
    HiveCipher? encryptionCipher,
    KeyComparator? keyComparator,
    CompactionStrategy? compactionStrategy,
    bool crashRecovery = true,
    String? path,
    String? collection,
  }) async =>
      await _track(
        () => _openBox<E>(
          name,
          true,
          encryptionCipher,
          keyComparator,
          compactionStrategy,
          crashRecovery,
          path,
          null,
          collection,
        ),
      ) as IsolatedLazyBox<E>;

  IsolatedBoxBase<E> _getBoxInternal<E>(String name, bool lazy) {
    final lowerCaseName = name.toLowerCase();
    final box = _boxes[lowerCaseName];
    if (box != null) {
      if (box.lazy == lazy && box.valueType == E) {
        return box as IsolatedBoxBase<E>;
      } else {
        final typeName = box is IsolatedLazyBox
            ? 'IsolatedLazyBox<${box.valueType}>'
            : 'IsolatedBox<${box.valueType}>';
        throw HiveError('The box "$lowerCaseName" is already open '
            'and of type $typeName.');
      }
    } else {
      throw HiveError(
        'Box not found. Did you forget to call IsolatedHive.openBox()?',
      );
    }
  }

  @override
  IsolatedBox<E> box<E>(String name) =>
      _getBoxInternal<E>(name, false) as IsolatedBox<E>;

  @override
  IsolatedLazyBox<E> lazyBox<E>(String name) =>
      _getBoxInternal<E>(name, true) as IsolatedLazyBox<E>;

  @override
  bool isBoxOpen(String name) => _boxes.containsKey(name.toLowerCase());

  @override
  Future<void> close() async {
    try {
      await Future.wait(_handles.values.toList().map((box) => box.close()));
    } finally {
      // Other isolates can only use the Hive isolate through the name server
      if (_isolateNameServer == null) await _shutdown();
    }
  }

  /// End the Hive isolate if it is not in use
  Future<void> _shutdown() async {
    await Future.wait([
      for (final call in _calls) call.then((_) {}, onError: (_) {}),
    ]);
    final connection = _connection;
    if (connection == null || _handles.isNotEmpty || _calls.isNotEmpty) return;
    _ready = false;
    _connection = null;
    _connected = null;
    connection.close();
  }

  /// Wait for [init], or connect again if [close] has ended the Hive isolate
  Future<void> _reconnect() async {
    if (!_initialized && _connected == null) {
      throw HiveError('IsolatedHive is not initialized');
    }
    await _connect();
  }

  /// Not part of public API
  Future<void> closeBox(IsolatedBoxBaseImpl box, String method) async {
    try {
      await _invokeHive(method, {'name': box.name, 'handle': box.handle});
    } finally {
      _handles.remove(box.handle);
    }
  }

  /// Not part of public API
  void unregisterBox(IsolatedBoxBaseImpl box) {
    if (_boxes[box.name] == box) _boxes.remove(box.name);
  }

  @override
  Future<void> deleteBoxFromDisk(String name, {String? path}) async {
    final lowerCaseName = name.toLowerCase();
    final box = _boxes[lowerCaseName];
    if (box != null && path == null) {
      await box.deleteFromDisk();
    } else {
      await _invokeHive(
        'deleteBoxFromDisk',
        {'name': lowerCaseName, 'path': path ?? _homePath},
      );
    }
  }

  @override
  Future<void> deleteFromDisk() {
    final deleteFutures = _boxes.values.toList().map((box) {
      return box.deleteFromDisk();
    });

    return Future.wait(deleteFutures);
  }

  @override
  Future<bool> boxExists(String name, {String? path}) => _invokeHive(
        'boxExists',
        {'name': name.toLowerCase(), 'path': path ?? _homePath},
      );
}
