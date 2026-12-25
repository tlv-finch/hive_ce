import 'dart:async';
import 'dart:isolate';
import 'dart:typed_data';

import 'package:hive_ce/hive_ce.dart';
import 'package:hive_ce/src/binary/binary_reader_impl.dart';
import 'package:hive_ce/src/binary/binary_writer_impl.dart';
import 'package:hive_ce/src/connect/hive_connect.dart';
import 'package:hive_ce/src/connect/hive_connect_api.dart';
import 'package:hive_ce/src/connect/inspectable_box.dart';
import 'package:hive_ce/src/isolate/handler/isolated_hive_handler.dart';
import 'package:hive_ce/src/isolate/isolated_hive_impl/impl/isolated_hive_impl_vm.dart';
import 'package:hive_ce/src/util/type_utils.dart';
import 'package:isolate_channel/isolate_channel.dart';

/// Isolated implementation of [BoxBase]
///
/// Most methods are async due to isolate communication
abstract class IsolatedBoxBaseImpl<E>
    implements IsolatedBoxBase<E>, InspectableBox {
  /// Value to inform the get method to return the default value
  static const defaultValuePlaceholder = '_hive_ce.defaultValue';

  final IsolatedHiveImpl _hive;
  final HiveCipher? _cipher;
  final IsolateMethodChannel _channel;
  final IsolateEventChannel _eventChannel;
  Stream? _events;
  Stream<BoxEvent>? _stream;

  /// Identifies this object to the Hive isolate
  ///
  /// Not part of public API
  final handle = Capability();

  var _open = true;
  var _deleting = false;
  Future<void>? _closing;

  /// Constructor
  IsolatedBoxBaseImpl(
    this._hive,
    this.name,
    this._cipher,
    IsolateConnection connection,
    this._channel,
  ) : _eventChannel = IsolateEventChannel('box_$name', connection);

  /// Not part of public API
  Type get valueType => E;

  /// The box may still be open in the Hive isolate for others, so calls to a
  /// closed box have to fail here
  Future<T> _invoke<T>(String method, [Map<String, dynamic>? arguments]) async {
    if (!_open) throw noBoxHandler(name);
    return await _hive
        .invoke<T>(_channel, method, {'name': name, ...?arguments});
  }

  @override
  final String name;

  @override
  bool get isOpen => _open;

  @override
  Future<String?> get path => _invoke('path');

  @override
  Future<List> get keys => _invoke('keys');

  @override
  Future<int> get length => _invoke('length');

  @override
  Future<bool> get isEmpty => _invoke('isEmpty');

  @override
  Future<bool> get isNotEmpty => _invoke('isNotEmpty');

  @override
  Future keyAt(int index) => _invoke('keyAt', {'index': index});

  @override
  Stream<BoxEvent> watch({dynamic key}) {
    if (!_open) throw noBoxHandler(name);
    final events = _events ??= _eventChannel.receiveBroadcastStream(handle);
    final stream = _stream ??= events.map(
      (event) => BoxEvent(
        event['key'],
        _readValue(event['value']),
        event['deleted'],
      ),
    );
    return stream.where((event) => key == null || event.key == key);
  }

  @override
  Future<bool> containsKey(dynamic key) => _invoke('containsKey', {'key': key});

  @override
  Future<void> put(dynamic key, E value) =>
      _invoke('put', {'key': key, 'value': _writeValue(value)});

  @override
  Future<void> putAt(int index, E value) =>
      _invoke('putAt', {'index': index, 'value': _writeValue(value)});

  @override
  Future<void> putAll(Map<dynamic, E> entries) => _invoke(
        'putAll',
        {
          'entries':
              entries.map((key, value) => MapEntry(key, _writeValue(value))),
        },
      );

  @override
  Future<int> add(E value) => _invoke('add', {'value': _writeValue(value)});

  @override
  Future<List<int>> addAll(Iterable<E> values) =>
      _invoke('addAll', {'values': values.map(_writeValue).toList()});

  @override
  Future<void> delete(dynamic key) => _invoke('delete', {'key': key});

  @override
  Future<void> deleteAt(int index) => _invoke('deleteAt', {'index': index});

  @override
  Future<void> deleteAll(Iterable keys) =>
      _invoke('deleteAll', {'keys': keys.toList()});

  @override
  Future<void> compact() => _invoke('compact');

  @override
  Future<int> clear() => _invoke('clear');

  @override
  Future<void> close() {
    if (!_open) return _closing ?? Future.value();
    return _closing = _close('closeBox');
  }

  @override
  Future<void> deleteFromDisk() {
    if (!_open && (_closing == null || _deleting)) {
      return _closing ?? Future.value();
    }
    _deleting = true;
    return _closing = _close('deleteBox');
  }

  Future<void> _close(String method) async {
    markClosed();
    // The port of the stream is only closed by the end of the stream, which is
    // not received without a listener
    _events?.listen(null, onError: (_) {});
    try {
      await _hive.closeBox(this, method);
    } finally {
      _closing = null;
    }
  }

  /// Not part of public API
  void markClosed() {
    if (!_open) return;
    _open = false;
    _hive.unregisterBox(this);
    HiveConnect.unregisterBox(this);
  }

  @override
  Future<void> flush() => _invoke('flush');

  @override
  Future<E?> get(dynamic key, {E? defaultValue}) async {
    final result = await _invoke('get', {'key': key});
    if (result == defaultValuePlaceholder) return defaultValue;
    return _readValue(result);
  }

  @override
  Future<E?> getAt(int index) async {
    final bytes = await _invoke('getAt', {'index': index});
    return _readValue(bytes);
  }

  Uint8List _writeValue(E value) {
    final writer = BinaryWriterImpl(_hive);
    if (_cipher != null) {
      writer.writeEncrypted(value, _cipher);
    } else {
      writer.write(value);
    }
    return writer.toBytes();
  }

  E? _readValue(Uint8List? bytes) {
    if (bytes == null) return null;
    final reader = BinaryReaderImpl(bytes, _hive);
    final Object? value;
    if (_cipher != null) {
      value = reader.readEncrypted(_cipher);
    } else {
      value = reader.read();
    }
    return restoreCollectionType<E>(value) as E?;
  }

  /// Whether the box has values, and none of them was written with the cipher
  ///
  /// Not part of public API
  Future<bool> hasOnlyForeignValues() async {
    final length = await this.length;
    if (length == 0) return false;
    if (!_isForeign(await _invoke('getAt', {'index': 0}))) return false;

    if (!lazy) {
      final values = await _invoke<List>('values');
      return values.cast<Uint8List?>().every(_isForeign);
    }
    for (var i = 1; i < length; i++) {
      if (!_isForeign(await _invoke('getAt', {'index': i}))) return false;
    }
    return true;
  }

  /// Whether [bytes] were certainly not written with the cipher
  bool _isForeign(Uint8List? bytes) {
    if (bytes == null) return false;

    final Uint8List decrypted;
    try {
      final out = Uint8List(bytes.length);
      final length = _cipher!.decrypt(bytes, 0, bytes.length, out, 0);
      decrypted = Uint8List.sublistView(out, 0, length);
    } catch (_) {
      return true;
    }

    // Other bytes can look like valid padding by chance. Values of types with
    // no adapter cannot be parsed, so failing to parse alone proves nothing.
    return !_isValue(decrypted) && _isValue(bytes);
  }

  bool _isValue(Uint8List bytes) {
    try {
      final reader = BinaryReaderImpl(bytes, _hive)..read();
      return reader.availableBytes == 0;
    } catch (_) {
      return false;
    }
  }

  @override
  TypeRegistry get typeRegistry => _hive;

  @override
  Future<Iterable<InspectorFrame>> getFrames() async {
    final result = (await _invoke<List>('getFrames')).cast<Map>();
    return result
        .map((e) => e.cast<String, dynamic>())
        .map(InspectorFrame.fromJson)
        .map((e) => e.copyWith(value: _readValue(e.value as Uint8List?)));
  }
}

/// Isolated implementation of [Box]
class IsolatedBoxImpl<E> extends IsolatedBoxBaseImpl<E>
    implements IsolatedBox<E> {
  /// Constructor
  IsolatedBoxImpl(
    super._registry,
    super.name,
    super._cipher,
    super.connection,
    super._channel,
  );

  @override
  final lazy = false;

  @override
  Future<Iterable<E>> get values async {
    final bytes = (await _invoke<List>('values')).cast<Uint8List>();
    return bytes.map(_readValue).cast<E>();
  }

  @override
  Future<Iterable<E>> valuesBetween({dynamic startKey, dynamic endKey}) async {
    final bytes = await _invoke<List>(
      'valuesBetween',
      {'startKey': startKey, 'endKey': endKey},
    );
    return bytes.cast<Uint8List>().map(_readValue).cast<E>();
  }

  @override
  Future<Map<dynamic, E>> toMap() async {
    final bytes = (await _invoke<Map>('toMap')).cast<dynamic, Uint8List>();
    return bytes.map((key, value) => MapEntry(key, _readValue(value) as E));
  }
}

/// Isolated implementation of [LazyBoxBase]
class IsolatedLazyBoxImpl<E> extends IsolatedBoxBaseImpl<E>
    implements IsolatedLazyBox<E> {
  /// Constructor
  IsolatedLazyBoxImpl(
    super._registry,
    super.name,
    super._cipher,
    super.connection,
    super._channel,
  );

  @override
  final lazy = true;
}
