import 'dart:async';
import 'dart:isolate';
import 'dart:typed_data';

import 'package:hive_ce/hive_ce.dart';
import 'package:hive_ce/src/connect/inspectable_box.dart';
import 'package:hive_ce/src/isolate/isolated_box_impl/isolated_box_impl_vm.dart';
import 'package:isolate_channel/isolate_channel.dart';
import 'package:meta/meta.dart';

/// Class to handle method calls to the isolated box
@immutable
class IsolatedBoxHandler extends IsolateStreamHandler {
  // Views of larger buffers are copied if that saves more than this
  static const _maxSlackBytes = 4096;

  /// The wrapped box
  final BoxBase box;

  /// The crc of the key the box was opened with
  final int? keyCrc;

  /// Whether the values may not have been written with the key of [keyCrc]
  final bool unkeyed;

  /// The open handles to this box and the clients they belong to
  final handles = <Capability, Capability>{};

  final IsolateEventChannel _channel;

  /// Map of handles to subscriptions
  final _subscriptions = <Capability, (StreamSubscription, IsolateEventSink)>{};

  /// Constructor
  IsolatedBoxHandler(
    this.box,
    IsolateConnection connection, {
    this.keyCrc,
    this.unkeyed = false,
  }) : _channel = IsolateEventChannel('box_${box.name}', connection) {
    _channel.setStreamHandler(this);
  }

  @override
  void onListen(dynamic arguments, IsolateEventSink events) {
    final handle = arguments as Capability;
    if (_subscriptions.containsKey(handle)) return;
    if (!handles.containsKey(handle)) return events.endOfStream();

    final subscription = box
        .watch()
        .map(
          (e) => {
            'key': e.key,
            'value': _detach(e.value),
            'deleted': e.deleted,
          },
        )
        .listen(events.success);
    subscription.onError(
      (e) => events.error(
        code: 'box_watch_error',
        message: 'Error watching ${box.name}',
        details: e,
      ),
    );
    subscription.onDone(() => _endStream(handle));
    _subscriptions[handle] = (subscription, events);
  }

  @override
  void onCancel(dynamic arguments) =>
      _subscriptions.remove(arguments)?.$1.cancel();

  void _endStream(Capability handle) {
    final (subscription, events) =
        _subscriptions.remove(handle) ?? (null, null);
    subscription?.cancel();
    events?.endOfStream();
  }

  /// Release a [handle] to this box
  void release(Capability handle) {
    handles.remove(handle);
    _endStream(handle);
  }

  /// Release all handles and stop handling events
  void dispose() {
    handles.keys.toList().forEach(release);
    _channel.setStreamHandler(null);
  }

  /// Values loaded at open are views of the whole file, and sending a view
  /// sends the entire buffer behind it
  static dynamic _detach(dynamic value) {
    if (value is Uint8List &&
        value.buffer.lengthInBytes - value.length > _maxSlackBytes) {
      return Uint8List.fromList(value);
    }
    return value;
  }

  /// The method call handler for the box
  Future<dynamic> call(IsolateMethodCall call) async {
    switch (call.method) {
      case 'path':
        return box.path;
      case 'keys':
        return box.keys.toList();
      case 'length':
        return box.length;
      case 'isEmpty':
        return box.isEmpty;
      case 'isNotEmpty':
        return box.isNotEmpty;
      case 'keyAt':
        return box.keyAt(call.arguments['index']);
      case 'containsKey':
        return box.containsKey(call.arguments['key']);
      case 'put':
        await box.put(call.arguments['key'], call.arguments['value']);
      case 'putAt':
        await box.putAt(call.arguments['index'], call.arguments['value']);
      case 'putAll':
        await box.putAll(call.arguments['entries']);
      case 'add':
        return box.add(call.arguments['value']);
      case 'addAll':
        final keys = await box.addAll(call.arguments['values']);
        return keys.toList();
      case 'delete':
        await box.delete(call.arguments['key']);
      case 'deleteAt':
        await box.deleteAt(call.arguments['index']);
      case 'deleteAll':
        await box.deleteAll(call.arguments['keys']);
      case 'compact':
        await box.compact();
      case 'clear':
        return box.clear();
      case 'flush':
        await box.flush();
      case 'values':
        // This needs to be a list or it is unsendable
        return (box as Box).values.toList();
      case 'valuesBetween':
        // This needs to be a list or it is unsendable
        return (box as Box)
            .valuesBetween(
              startKey: call.arguments['startKey'],
              endKey: call.arguments['endKey'],
            )
            .toList();
      case 'get':
        if (box.lazy) {
          return (box as LazyBox).get(
            call.arguments['key'],
            defaultValue: IsolatedBoxBaseImpl.defaultValuePlaceholder,
          );
        } else {
          return _detach(
            (box as Box).get(
              call.arguments['key'],
              defaultValue: IsolatedBoxBaseImpl.defaultValuePlaceholder,
            ),
          );
        }
      case 'getAt':
        if (box.lazy) {
          return (box as LazyBox).getAt(call.arguments['index']);
        } else {
          return _detach((box as Box).getAt(call.arguments['index']));
        }
      case 'toMap':
        return (box as Box).toMap();
      case 'getFrames':
        final frames = await (box as InspectableBox).getFrames();
        return frames.map((e) => e.toJson()).toList();
      default:
        return call.notImplemented();
    }
  }
}
