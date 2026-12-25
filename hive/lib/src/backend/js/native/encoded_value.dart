import 'dart:async';
import 'dart:js_interop';
import 'dart:typed_data';

import 'package:hive_ce/hive_ce.dart';
import 'package:hive_ce/src/adapters/big_int_adapter.dart';
import 'package:hive_ce/src/adapters/date_time_adapter.dart';
import 'package:hive_ce/src/adapters/duration_adapter.dart';
import 'package:hive_ce/src/binary/binary_reader_impl.dart';
import 'package:hive_ce/src/binary/binary_writer_impl.dart';
import 'package:hive_ce/src/binary/frame.dart';
import 'package:hive_ce/src/registry/type_registry_impl.dart';
import 'package:hive_ce/src/util/logger.dart';
import 'package:web/web.dart';

/// Marks the values which Hive encoded itself
const _bytePrefix = [0x90, 0xA9];

/// Whether [bytes] start like a value written by [encodeBytes]
bool isEncoded(Uint8List bytes) {
  return bytes.length >= _bytePrefix.length &&
      bytes[0] == _bytePrefix[0] &&
      bytes[1] == _bytePrefix[1];
}

/// The bytes of a stored [value] written by [encodeBytes], otherwise null
Uint8List? encodedBytesOf(JSAny? value) {
  if (!value.isA<JSArrayBuffer>()) return null;
  final bytes = Uint8List.view((value as JSArrayBuffer).toDart);
  return isEncoded(bytes) ? bytes : null;
}

/// Encodes [value] in Hive's binary format, encrypted if there is a [cipher]
JSArrayBuffer encodeBytes(
  Object? value,
  HiveCipher? cipher,
  TypeRegistry registry,
) {
  final writer = BinaryWriterImpl(registry);
  writer.writeByteList(_bytePrefix, writeLength: false);

  if (cipher == null) {
    writer.write(value);
  } else {
    writer.writeEncrypted(value, cipher);
  }

  final bytes = writer.toBytes();
  final sublist = bytes.sublist(0, bytes.length);
  return sublist.buffer.toJS;
}

/// Decodes [bytes] written by [encodeBytes]
Object? decodeBytes(
  Uint8List bytes,
  HiveCipher? cipher,
  TypeRegistry registry,
) =>
    cipher == null
        ? _decodePlain(bytes, registry, offset: _bytePrefix.length)
        : _decodePlain(_decrypt(bytes, cipher), registry);

Uint8List _decrypt(Uint8List bytes, HiveCipher cipher) {
  final length = bytes.length - _bytePrefix.length;
  final out = Uint8List(length);
  final outLength = cipher.decrypt(bytes, _bytePrefix.length, length, out, 0);
  return Uint8List.sublistView(out, 0, outLength);
}

Object? _decodePlain(Uint8List bytes, TypeRegistry registry, {int offset = 0}) {
  final reader = BinaryReaderImpl(bytes, registry)..skip(offset);
  final typeId = reader.peekBytes(1).first;
  // Do not try to allocate whatever length the wrong key happens to give
  if (_hasLength(typeId) && reader.availableBytes >= 5) {
    final length = ByteData.sublistView(reader.peekBytes(5), 1)
        .getUint32(0, Endian.little);
    if (length > reader.availableBytes - 5) {
      throw HiveError('A value is longer than its data. Wrong encryption key?');
    }
  }

  final value = reader.read();
  if (reader.availableBytes > 0 && _hasExactLength(typeId, registry)) {
    throw HiveError('Unexpected data after a value. Wrong encryption key?');
  }
  return value;
}

/// Whether values of type [typeId] start with the number of their elements,
/// each of which takes at least one byte
bool _hasLength(int typeId) =>
    typeId >= FrameValueType.stringT && typeId <= FrameValueType.stringSetT ||
    typeId == FrameValueType.setT;

/// Whether reading a value of type [typeId] always consumes all of it. Adapters
/// of the app do not have to.
bool _hasExactLength(int typeId, TypeRegistry registry) {
  switch (typeId) {
    case FrameValueType.listT:
    case FrameValueType.mapT:
    case FrameValueType.setT:
      return false;
    case FrameValueType.dateTime:
    case FrameValueType.dateTimeWithTimezone:
    case FrameValueType.bigInt:
    case FrameValueType.duration:
      final adapter =
          (registry as TypeRegistryImpl).findAdapterForTypeId(typeId)?.adapter;
      return adapter is DateTimeAdapter ||
          adapter is DateTimeWithTimezoneAdapter ||
          adapter is BigIntAdapter ||
          adapter is DurationAdapter;
    default:
      return typeId <= FrameValueType.setT;
  }
}

/// Prefix of the name of an index which never contains anything. Its name
/// holds the CRC of the key an object store was created with. Older versions
/// of Hive ignore indexes.
const _keyCrcIndex = 'hive_key_crc_';

/// Notes in a new object store that it belongs to [cipher]
void markEncrypted(IDBObjectStore store, HiveCipher cipher) {
  store.createIndex(
    '$_keyCrcIndex${cipher.calculateKeyCrc()}',
    'hive_key_crc'.toJS,
  );
}

int? _markedKeyCrc(IDBObjectStore store) {
  final names = store.indexNames;
  for (var i = 0; i < names.length; i++) {
    final name = names.item(i)!;
    if (name.startsWith(_keyCrcIndex)) {
      return int.tryParse(name.substring(_keyCrcIndex.length));
    }
  }
  return null;
}

/// Throws if the values in [store] were not written with [cipher], or were
/// written with a key and there is no [cipher].
///
/// A single value that can be read is enough to accept the key, since a store
/// may hold values of several keys. Values which can neither be read nor be
/// blamed on the key, like those without a registered adapter, count in favour
/// of the key.
Future<void> checkKey(
  IDBObjectStore store,
  HiveCipher? cipher,
  TypeRegistry registry,
) async {
  final markedCrc = _markedKeyCrc(store);
  // Data written without a key cannot be told from data whose key is missing
  if (cipher == null && markedCrc == null) return;
  final marked = markedCrc != null && markedCrc != cipher?.calculateKeyCrc();

  final completer = Completer<bool>();
  var plain = 0;
  var failed = 0;
  var unclear = 0;

  /// Whether the key fits, or null to look at more values
  bool? check(JSAny? value) {
    final bytes = encodedBytesOf(value);
    if (bytes == null) {
      if (cipher == null) return true;
      // Still readable, so a box that gained a key later has to open
      plain++;
      return marked && (plain < 10 || failed > 0) ? null : true;
    }
    final Uint8List decrypted;
    try {
      decrypted = cipher == null ? bytes : _decrypt(bytes, cipher);
    } catch (_) {
      failed++;
      return null;
    }
    try {
      _decodePlain(
        decrypted,
        registry,
        offset: cipher == null ? _bytePrefix.length : 0,
      );
      return true;
    } catch (_) {
      unclear++;
      return !marked && unclear - failed >= 3 ? true : null;
    }
  }

  final request = store.openCursor();
  request.onsuccess = (Event e) {
    final cursor = request.result as IDBCursorWithValue?;
    final fits = cursor == null
        ? (marked
            // The key can have been changed while the store was empty
            ? failed == 0 && (cipher != null || unclear == 0)
            : failed <= unclear)
        : check(cursor.value);
    if (fits == null) {
      cursor!.continue_();
    } else {
      completer.complete(fits);
    }
  }.toJS;
  request.onerror = (Event e) {
    completer.completeError(
      request.error ?? StateError('IDBRequest failed without an error'),
    );
  }.toJS;

  final databaseName = store.transaction.db.name;
  if (!await completer.future) {
    throw HiveError(
      cipher == null
          ? 'The values in ${store.name} of the database $databaseName are encrypted.'
              ' Open it with its encryption key.'
          : 'The values in ${store.name} of the database $databaseName were'
              ' written with another encryption key.',
    );
  }
  if (plain > 0) warnAboutPlainValues(databaseName, store.name);
}

/// Tells the developer that a store opened with a key has unencrypted values
void warnAboutPlainValues(String databaseName, String storeName) {
  Logger.w(
    'WARNING: $storeName of the database $databaseName was opened with an'
    ' encryption key but holds values that were stored without encryption. They stay readable, and unencrypted'
    ' until they are written again.',
  );
}
