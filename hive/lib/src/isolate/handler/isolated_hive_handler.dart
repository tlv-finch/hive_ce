import 'dart:async';
import 'dart:io';
import 'dart:isolate';

import 'package:hive_ce/hive_ce.dart';
import 'package:hive_ce/src/backend/vm/read_write_sync.dart';
import 'package:hive_ce/src/binary/binary_reader_impl.dart';
import 'package:hive_ce/src/box/default_compaction_strategy.dart';
import 'package:hive_ce/src/box/default_key_comparator.dart';
import 'package:hive_ce/src/hive_impl.dart';
import 'package:hive_ce/src/isolate/handler/isolated_box_handler.dart';
import 'package:hive_ce/src/registry/type_registry_impl.dart';
import 'package:hive_ce/src/util/logger.dart';
import 'package:isolate_channel/isolate_channel.dart';

/// Handles method calls to Hive in the Hive isolate
///
/// Each isolate using IsolatedHive is a client. A client holds at most one
/// handle to a box, and a box is closed when its last handle is released.
class IsolatedHiveHandler {
  /// Code of the exceptions that clients rethrow as a [HiveError]
  static const hiveErrorCode = 'hive_error';

  final IsolateConnection _connection;

  final _boxes = <String, IsolatedBoxHandler>{};

  /// Opening, closing and deleting a box take turns
  final _locks = <String, ReadWriteSync>{};

  /// The clients and the ports that receive a message when they exit
  final _clients = <Capability, ReceivePort>{};

  /// Constructor
  IsolatedHiveHandler(this._connection);

  Future<T> _locked<T>(String name, Future<T> Function() task) =>
      (_locks[name] ??= ReadWriteSync()).syncReadWrite(task);

  /// Method call handler for box methods
  Future<dynamic> handleBoxMethodCall(IsolateMethodCall call) async {
    final name = call.arguments['name'];
    final handler = _boxes[name];
    if (handler == null) return noBoxHandler(name);
    return await handler(call);
  }

  /// Method call handler for Hive methods
  Future<dynamic> handleHiveMethodCall(IsolateMethodCall call) async {
    switch (call.method) {
      case 'connect':
        return _addClient(call.arguments);
      case 'init':
        Hive.init(call.arguments['path']);
        (Hive as HiveImpl).setIsolated();
        final loggerLevel = call.arguments['logger_level'];
        Logger.level = LoggerLevel.values.byName(loggerLevel);
      case 'openBox':
        final name = call.arguments['name'];
        return await _locked(name, () => _openBox(name, call.arguments));
      case 'closeBox':
        final name = call.arguments['name'];
        await _locked(name, () => _release(name, call.arguments['handle']));
      case 'deleteBox':
        final name = call.arguments['name'];
        return await _locked(name, () async {
          final handler = _boxes[name];
          if (handler == null ||
              !handler.handles.containsKey(call.arguments['handle'])) {
            return noBoxHandler(name);
          }
          await _deleteOpenBox(name, handler);
        });
      case 'deleteBoxFromDisk':
        final name = call.arguments['name'];
        await _locked(name, () async {
          final handler = _boxes[name];
          final path = call.arguments['path'];
          if (handler != null &&
              (Hive as HiveImpl).isOpenAt(name, path, null)) {
            await _deleteOpenBox(name, handler);
          } else {
            await Hive.deleteBoxFromDisk(name, path: path);
          }
        });
      case 'boxExists':
        return await Hive.boxExists(
          call.arguments['name'],
          path: call.arguments['path'],
        );
      default:
        return call.notImplemented();
    }
  }

  /// Returns the port to notify when the isolate of the [client] exits
  SendPort _addClient(Capability client) {
    final port = _clients[client] ??= ReceivePort()
      ..listen((_) => _removeClient(client));
    return port.sendPort;
  }

  /// Releases what a [client] had open when its isolate exited
  Future<void> _removeClient(Capability client) async {
    _clients.remove(client)?.close();
    for (final name in _boxes.keys.toList()) {
      try {
        await _locked(name, () async {
          final handles = _boxes[name]?.handles.entries.toList() ?? [];
          for (final MapEntry(:key, :value) in handles) {
            if (value == client) await _release(name, key);
          }
        });
      } catch (e) {
        Logger.w('Failed to close box $name of an isolate that exited: $e');
      }
    }
  }

  /// Returns whether the values may not have been written with the given key
  Future<dynamic> _openBox(String name, dynamic arguments) async {
    final lazy = arguments['lazy'];
    final keyCrc = arguments['keyCrc'];
    final client = arguments['client'];
    final handle = arguments['handle'];

    final existing = _boxes[name];
    if (existing != null) {
      // Ensure this is a valid `openBox` call
      if (lazy) {
        Hive.lazyBox(name);
      } else {
        Hive.box(name);
      }
      if (existing.keyCrc != keyCrc) {
        return IsolateException(
          code: hiveErrorCode,
          message: 'The box "$name" is already open in another isolate with '
              '${existing.keyCrc == null ? 'no' : 'a different'} '
              'encryption key.',
        );
      }
      existing.handles[handle] = client;
      return existing.unkeyed;
    }

    final keyComparator = arguments['keyComparator'] ?? defaultKeyComparator;
    final compactionStrategy =
        arguments['compactionStrategy'] ?? defaultCompactionStrategy;
    final crashRecovery = arguments['crashRecovery'];
    final path = arguments['path'];
    final bytes = arguments['bytes'];
    final collection = arguments['collection'];

    final BoxBase box;
    if (lazy) {
      box = await (Hive as HiveImpl).openLazyBox(
        name,
        keyCrc: keyCrc,
        keyComparator: keyComparator,
        compactionStrategy: compactionStrategy,
        crashRecovery: crashRecovery,
        path: path,
        collection: collection,
      );
    } else {
      box = await (Hive as HiveImpl).openBox(
        name,
        keyCrc: keyCrc,
        keyComparator: keyComparator,
        compactionStrategy: compactionStrategy,
        crashRecovery: crashRecovery,
        path: path,
        bytes: bytes,
        collection: collection,
      );
    }

    final handler = IsolatedBoxHandler(
      box,
      _connection,
      keyCrc: keyCrc,
      unkeyed: await _isUnkeyed(box.path, keyCrc),
    );
    _boxes[name] = handler;
    handler.handles[handle] = client;

    // The client may have exited in the meantime
    if (!_clients.containsKey(client)) await _release(name, handle);

    return handler.unkeyed;
  }

  /// Whether the first frame has no [keyCrc] in its checksum
  ///
  /// That is the case for boxes written without a key, and for encrypted boxes
  /// written by IsolatedHive before it used the key crc
  Future<bool> _isUnkeyed(String? path, int? keyCrc) async {
    if (path == null || keyCrc == null || keyCrc == 0) return false;

    final raf = await File(path).open();
    try {
      final header = await raf.read(4);
      if (header.length < 4) return false;
      final length =
          BinaryReaderImpl(header, TypeRegistryImpl.nullImpl).readUint32();
      await raf.setPosition(0);
      final frame = await raf.read(length);
      return BinaryReaderImpl(frame, TypeRegistryImpl.nullImpl)
              .readFrame(lazy: true) !=
          null;
    } finally {
      await raf.close();
    }
  }

  /// Releases one [handle], and closes the box if it was the last one
  Future<void> _release(String name, Capability handle) async {
    final handler = _boxes[name];
    if (handler == null || !handler.handles.containsKey(handle)) return;

    if (handler.handles.length > 1) {
      handler.release(handle);
      return;
    }

    try {
      await handler.box.close();
    } finally {
      _boxes.remove(name);
      handler.dispose();
    }
  }

  /// Deletes an open box, and tells all clients that their handles are closed
  Future<void> _deleteOpenBox(String name, IsolatedBoxHandler handler) async {
    final handles = handler.handles.keys.toList();
    try {
      await handler.box.deleteFromDisk();
    } finally {
      _boxes.remove(name);
      handler.dispose();
      _connection.invoke('hive', 'boxDeleted', handles);
    }
  }
}

/// The response to calls for a box that is not open
IsolateException noBoxHandler(String name) => IsolateException(
      code: 'no_box_handler',
      message: 'No box handler found for box: $name',
      details: 'Box may have been closed',
    );
