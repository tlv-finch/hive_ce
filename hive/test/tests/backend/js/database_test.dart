@TestOn('browser')
library;

import 'dart:js_interop';
import 'dart:typed_data';

import 'package:hive_ce/hive_ce.dart';
import 'package:hive_ce/src/backend/js/native/backend_manager.dart';
import 'package:hive_ce/src/backend/js/native/storage_backend_js.dart';
import 'package:hive_ce/src/backend/js/native/utils.dart';
import 'package:hive_ce/src/backend/storage_backend.dart' hide BackendManager;
import 'package:hive_ce/src/binary/frame.dart';
import 'package:hive_ce/src/box/keystore.dart';
import 'package:hive_ce/src/hive_impl.dart';
import 'package:hive_ce/src/registry/type_registry_impl.dart';
import 'package:test/test.dart';
import 'package:web/web.dart';

var _testId = 0;

String _uniqueName() =>
    'database-${DateTime.timestamp().microsecondsSinceEpoch}-${_testId++}';

final _key = HiveAesCipher(List.filled(32, 1));
final _otherKey = HiveAesCipher(List.filled(32, 2));

/// Creates a database as Hive up to 2.19.3 did
Future<IDBDatabase> _openRaw(
  String name, [
  Map<Object, JSAny?> content = const {},
]) async {
  final request = window.self.indexedDB.open(name, 1);
  request.onupgradeneeded = (IDBVersionChangeEvent e) {
    (request.result as IDBDatabase).createObjectStore('box');
  }.toJS;
  final db = await request.asFuture<IDBDatabase>();
  final store = db.transaction('box'.toJS, 'readwrite').objectStore('box');
  await store.transaction.run(
    () => content.forEach((key, value) => store.put(value, key.jsify())),
  );
  return db;
}

/// What Hive up to 2.19.3 stores for [value]
JSAny? _encode(Object? value, [HiveCipher? cipher]) =>
    StorageBackendJs(_nullDatabase, cipher, 'box', TypeRegistryImpl())
        .encodeValue(Frame('key', value));

late final IDBDatabase _nullDatabase;

Future<StorageBackendJs> _openBackend(String name, [Keystore? keystore]) async {
  final backend = await BackendManager()
      .open(name, null, false, null, null, null) as StorageBackendJs;
  await backend.initialize(
    TypeRegistryImpl.nullImpl,
    keystore ?? Keystore.debug(),
    false,
  );
  return backend;
}

void main() async {
  _nullDatabase = await _openRaw(_uniqueName());

  group('collections', () {
    test('boxes are added while others are open', () async {
      final hive = HiveImpl();
      final name = _uniqueName();
      final boxes = await Future.wait([
        for (final box in ['a', 'b', 'c'])
          hive.openBox<dynamic>(box, collection: name),
      ]);
      for (final box in boxes) {
        await box.put('key', box.name);
      }
      await hive.close();

      for (final box in ['a', 'b', 'c']) {
        final reopened = await hive.openBox<dynamic>(box, collection: name);
        expect(reopened.toMap(), {'key': box});
      }
      await hive.close();
    });

    test('deleting a box keeps the others and the version', () async {
      final hive = HiveImpl();
      final name = _uniqueName();
      (await BoxCollection.open(name, {'a', 'b'})).close();
      final a = await hive.openBox<dynamic>('a', collection: name);
      final b = await hive.openBox<dynamic>('b', collection: name);
      await a.put('key', 1);
      await b.put('key', 2);
      await a.deleteFromDisk();
      expect((await hive.openBox<dynamic>('a', collection: name)).keys, []);
      expect(b.get('key'), 2);
      await hive.close();

      await hive.deleteBoxFromDisk('b', collection: name);
      expect((await hive.openBox<dynamic>('b', collection: name)).keys, []);
      await hive.close();
      final db = await window.self.indexedDB.open(name).asFuture<IDBDatabase>();
      expect(db.version, 1);
      db.close();
    });

    test('deleting an unknown box creates and deletes nothing', () async {
      final hive = HiveImpl();
      final name = _uniqueName();
      await hive.deleteBoxFromDisk('a', collection: name);
      expect(await hive.boxExists('a', collection: name), false);

      final a = await hive.openBox<dynamic>('a', collection: name);
      await a.put('key', 1);
      await a.close();
      await hive.deleteBoxFromDisk('b', collection: name);
      expect(await hive.boxExists('a', collection: name), true);
    });
  });

  group('other connections', () {
    test('a box deleted elsewhere refuses writes', () async {
      final name = _uniqueName();
      final box = await HiveImpl().openBox<dynamic>(name);
      final lazyBox = await HiveImpl().openLazyBox<dynamic>(name);
      await box.put('key', 1);
      await HiveImpl().deleteBoxFromDisk(name);

      await expectLater(box.put('key', 2), throwsA(isA<HiveError>()));
      expect(box.get('key'), 1);
      await expectLater(lazyBox.put('key', 2), throwsA(isA<HiveError>()));
      await expectLater(box.clear(), throwsA(isA<HiveError>()));
      expect(await HiveImpl().boxExists(name), false);

      // Also if it exists again
      final again = await HiveImpl().openBox<dynamic>(name);
      await expectLater(box.put('key', 2), throwsA(isA<HiveError>()));
      expect(again.keys, isEmpty);
      await box.deleteFromDisk();
    });

    test('a write under way survives a version change', () async {
      final name = _uniqueName();
      final hive = HiveImpl();
      final box = await hive.openBox<dynamic>('a', collection: name);
      final writes = [for (var i = 0; i < 20; i++) box.put(i, i)];
      await HiveImpl().openBox<dynamic>('b', collection: name);
      await Future.wait([...writes, box.put(5, 'last')]);
      expect(
        (await HiveImpl().openBox<dynamic>('a', collection: name)).toMap(),
        {for (var i = 0; i < 20; i++) i: i == 5 ? 'last' : i},
      );
    });

    test('a connection that does not give way causes an error', () async {
      final name = _uniqueName();
      final db = await _openRaw(name);
      await expectLater(
        HiveImpl().deleteBoxFromDisk(name),
        throwsA(isA<HiveError>()),
      );
      db.close();
      // The browser still deletes it
      expect(await HiveImpl().boxExists(name), false);
    });

    test('.writeNewFrames() does not overwrite', () async {
      final name = _uniqueName();
      final keystore = Keystore.debug();
      final backend = await _openBackend(name, keystore);
      final other = await _openBackend(name);
      await other.writeFrames([Frame(0, 'a'), Frame(7, 'b'), Frame('x', 'c')]);

      await expectLater(
        backend.writeNewFrames([Frame(3, 'd'), Frame(0, 'd')]),
        throwsA(isA<KeyTakenException>()),
      );
      await backend.skipStoredKeys();
      expect(keystore.autoIncrement(), 8);
      expect(await backend.getKeys(), [0, 7, 'x']);
      await backend.writeNewFrames([Frame(8, 'd')]);
      expect(await other.getValues(), ['a', 'b', 'd', 'c']);
    });
  });

  group('a box', () {
    for (final lazy in [true, false]) {
      test('finishes its writes when it is closed, lazy: $lazy', () async {
        final name = _uniqueName();
        final hive = HiveImpl();
        final box = lazy
            ? await hive.openLazyBox<dynamic>(name)
            : await hive.openBox<dynamic>(name);
        await Future.wait([box.put('a', 1), box.add(2), box.close()]);
        final reopened = await HiveImpl().openBox<dynamic>(name);
        expect(reopened.toMap(), {0: 2, 'a': 1});
      });
    }

    test('only undoes the write that failed', () async {
      final name = _uniqueName();
      final box = await HiveImpl().openBox<dynamic>(name);
      await box.put('old', 1);
      await Future.wait([
        box.clear(),
        box.put('good', 1),
        // There is no adapter
        expectLater(box.put('bad', _Thing()), throwsA(isA<HiveError>())),
        expectLater(box.add(_Thing()), throwsA(isA<HiveError>())),
      ]);
      expect(box.toMap(), {'good': 1});
      expect(
        (await HiveImpl().openBox<dynamic>(name)).toMap(),
        {'good': 1},
      );
    });
  });

  group('encryption key', () {
    test('existing encrypted databases still open', () async {
      final name = _uniqueName();
      final db = await _openRaw(name, {
        'a': _encode('hello', _key),
        'b': _encode({'c': 1}, _key),
      });
      db.close();

      for (final wrong in [_otherKey, null]) {
        final hive = HiveImpl();
        await expectLater(
          hive.openBox<dynamic>(name, encryptionCipher: wrong),
          throwsA(anything),
        );
      }
      await expectLater(
        HiveImpl().openLazyBox<dynamic>(name, encryptionCipher: _otherKey),
        throwsA(isA<HiveError>()),
      );

      final box =
          await HiveImpl().openBox<dynamic>(name, encryptionCipher: _key);
      expect(box.toMap(), {
        'a': 'hello',
        'b': {'c': 1},
      });
      final lazyBox =
          await HiveImpl().openLazyBox<dynamic>(name, encryptionCipher: _key);
      expect(await lazyBox.get('a'), 'hello');
    });

    test('a lazy box with some values of another key still opens', () async {
      final name = _uniqueName();
      final db = await _openRaw(name, {
        for (var i = 0; i < 20; i++) i: _encode('hello', _otherKey),
        'last': _encode('hello', _key),
      });
      db.close();
      final box =
          await HiveImpl().openLazyBox<dynamic>(name, encryptionCipher: _key);
      expect(await box.get('last'), 'hello');
    });

    test('can change once the box is empty', () async {
      final name = _uniqueName();
      final hive = HiveImpl()..registerAdapter(_ThingAdapter());
      var box = await hive.openBox<dynamic>(name, encryptionCipher: _otherKey);
      await box.put('a', 1);
      await box.clear();
      await box.close();
      box = await hive.openBox<dynamic>(name, encryptionCipher: _key);
      await box.put('a', _Thing());
      await box.close();

      // The value can't be read without an adapter
      final lazyBox =
          await HiveImpl().openLazyBox<dynamic>(name, encryptionCipher: _key);
      expect(lazyBox.keys, ['a']);
    });

    test('a lazy box opens before its adapters are registered', () async {
      final name = _uniqueName();
      final writer = HiveImpl()..registerAdapter(_ThingAdapter());
      for (final cipher in [null, _key]) {
        final box = await writer.openBox<dynamic>(
          '$name${cipher == null}',
          encryptionCipher: cipher,
        );
        await box.putAll({for (var i = 0; i < 5; i++) i: _Thing()});

        final reader = HiveImpl();
        final lazyBox = await reader.openLazyBox<dynamic>(
          '$name${cipher == null}',
          encryptionCipher: cipher,
        );
        reader.registerAdapter(_ThingAdapter());
        expect(await lazyBox.get(0), isA<_Thing>());
      }
    });

    test('a box that gained a key later keeps its old values', () async {
      final name = _uniqueName();
      final db = await _openRaw(name, {
        'a': 'old'.toJS,
        'b': _encode({'c': 1}),
      });
      db.close();
      final box =
          await HiveImpl().openLazyBox<dynamic>(name, encryptionCipher: _key);
      expect(await box.get('a'), 'old');
    });

    test('an emptied box can change its key', () async {
      final name = _uniqueName();
      for (final cipher in [_key, _otherKey, null, _key]) {
        final hive = HiveImpl();
        for (var i = 0; i < 2; i++) {
          final box =
              await hive.openLazyBox<dynamic>(name, encryptionCipher: cipher);
          await box.put('a', 'hello');
          expect(await box.get('a'), 'hello');
          await box.close();
        }
        final box =
            await hive.openLazyBox<dynamic>(name, encryptionCipher: cipher);
        await box.clear();
        await box.close();
      }
    });
  });

  test('typed lists and views survive a reopen', () async {
    final name = _uniqueName();
    final values = [
      <String>['a'],
      <double>[1.5],
      <bool>[true],
      Uint8List.sublistView(Uint8List.fromList([1, 2, 3]), 1),
    ];
    final box = await HiveImpl().openBox<dynamic>(name);
    await box.addAll(values);
    final reopened = await HiveImpl().openBox<dynamic>(name);
    expect(reopened.values, values);
    expect(reopened.getAt(0), isA<List<String>>());
    expect(reopened.getAt(1), isA<List<double>>());
    expect(reopened.getAt(2), isA<List<bool>>());
  });
}

class _Thing {}

class _ThingAdapter extends TypeAdapter<_Thing> {
  @override
  final typeId = 5;

  // Leaves bytes unread, which adapters may do
  @override
  _Thing read(BinaryReader reader) => _Thing();

  @override
  void write(BinaryWriter writer, _Thing obj) => writer.writeString('thing');
}
