@TestOn('browser')
library;

import 'dart:async';
import 'dart:js_interop';

import 'package:hive_ce/hive_ce.dart' hide BoxCollection, CollectionBox;
import 'package:hive_ce/src/backend/js/native/utils.dart';
import 'package:hive_ce/src/box_collection/box_collection_indexed_db.dart';
import 'package:test/test.dart';
import 'package:web/web.dart';

var _testId = 0;

String _uniqueName() =>
    'collection-${DateTime.timestamp().microsecondsSinceEpoch}-${_testId++}';

final _key = HiveAesCipher(List.filled(32, 1));
final _otherKey = HiveAesCipher(List.filled(32, 2));

Future<BoxCollection> _open(String name, {HiveCipher? key}) async {
  final collection = await BoxCollection.open(name, {'x', 'y'}, key: key);
  addTearDown(collection.close);
  return collection;
}

void main() {
  group('.transaction()', () {
    test('stores nothing if the action throws', () async {
      final name = _uniqueName();
      final collection = await _open(name);
      final box = await collection.openBox<int>('x');
      await box.put('a', 1);
      await expectLater(
        collection.transaction(() async {
          await box.put('a', 2);
          await box.put('b', 2);
          throw StateError('test');
        }),
        throwsStateError,
      );
      expect(await box.getAllValues(), {'a': 1});
      expect(await box.get('a'), 1);
      final reopened = await (await _open(name)).openBox<int>('x');
      expect(await reopened.getAllValues(), {'a': 1});
    });

    test('reads its own writes', () async {
      final box = await (await _open(_uniqueName())).openBox<int>('x');
      await box.put('a', 1);
      await box.put('b', 1);
      await box.boxCollection.transaction(() async {
        await box.put('c', 2);
        await box.delete('a');
        expect(await box.getAllKeys(), ['b', 'c']);
        expect(await box.getAllValues(), {'b': 1, 'c': 2});
        expect(await box.getAll(['a', 'b', 'c', 'b']), [null, 1, 2, 1]);
        await box.clear();
        expect(await box.getAllKeys(), isEmpty);
        expect(await box.get('b'), null);
      });
      expect(await box.getAllValues(), isEmpty);
      expect(await box.getAllKeys(), isEmpty);
    });

    test('writes boxes which boxNames lacks', () async {
      final name = _uniqueName();
      final collection = await _open(name);
      final y = await collection.openBox<int>('y');
      await collection.transaction(() => y.put('a', 1), boxNames: ['x']);
      final reopened = await (await _open(name)).openBox<int>('y');
      expect(await reopened.get('a'), 1);
    });

    test('fails to write if it is read only', () async {
      final collection = await _open(_uniqueName());
      final box = await collection.openBox<int>('x');
      await expectLater(
        collection.transaction(() => box.put('a', 1), readOnly: true),
        throwsA(anything),
      );
      expect(await box.get('a'), null);
    });

    test('code it started may write after it ended', () async {
      final collection = await _open(_uniqueName());
      final box = await collection.openBox<int>('x');
      final ended = Completer<void>();
      late Future<void> later;
      await collection.transaction(() async {
        later = ended.future.then((_) => box.put('a', 1));
        await box.get('a');
      });
      ended.complete();
      await later;
      expect(await box.getAllValues(), {'a': 1});
    });
  });

  test('calls take effect in order without awaiting them', () async {
    final box = await (await _open(_uniqueName())).openBox<int>('x');
    await box.put('a', 0);
    final first = box.put('a', 1);
    final read1 = box.get('a');
    final second = box.put('a', 2);
    final read2 = box.getAll(['a']);
    final cleared = box.clear();
    final keys = box.getAllKeys();
    final third = box.put('b', 3);
    expect(await read1, 1);
    expect(await read2, [2]);
    expect(await keys, isEmpty);
    await Future.wait([first, second, cleared, third]);
    expect(await box.get('a'), null);
    expect(await box.getAllKeys(), ['b']);
  });

  test('a transaction of the caller', () async {
    final name = _uniqueName();
    final box = await (await _open(name)).openBox<int>('x');
    await box.put('a', 1);
    final db = await window.self.indexedDB.open(name).asFuture<IDBDatabase>();
    // External JS interop members cannot be torn off.
    // ignore: unnecessary_lambdas
    addTearDown(() => db.close());
    final txn = db.transaction('x'.toJS, 'readwrite');
    await box.put('a', 2, txn);
    expect(await box.get('a', txn), 2);
    txn.abort();
    expect(await box.get('a'), 1);
  });

  test('works on after another connection added a box', () async {
    final name = _uniqueName();
    final box = await (await _open(name)).openBox<int>('x');
    await box.put('a', 1);
    final grown = await BoxCollection.open(name, {'x', 'y', 'z'});
    addTearDown(grown.close);
    await box.put('b', 2);
    expect(await (await grown.openBox<int>('x')).getAllValues(), {
      'a': 1,
      'b': 2,
    });
  });

  test('refuses writes after another connection deleted it', () async {
    final name = _uniqueName();
    final box = await (await _open(name)).openBox<int>('x');
    await box.put('a', 1);
    await (await _open(name)).deleteFromDisk();
    await expectLater(box.put('a', 2), throwsA(isA<HiveError>()));
    expect(
      await (await (await _open(name)).openBox<int>('x')).getAllKeys(),
      isEmpty,
    );
  });

  group('with a key', () {
    test('stores nothing in the clear', () async {
      final name = _uniqueName();
      final collection = await _open(name, key: _key);
      final values = {
        'a': 'secret',
        'b': 1,
        'c': [
          1.5,
          true,
          {'d': null},
        ],
      };
      final box = await collection.openBox<Object>('x');
      await collection.transaction(() async {
        for (final MapEntry(:key, :value) in values.entries) {
          await box.put(key, value);
        }
      });

      final db = await window.self.indexedDB.open(name).asFuture<IDBDatabase>();
      final raw = await db
          .transaction('x'.toJS, 'readonly')
          .objectStore('x')
          .getAll(null)
          .asFuture<JSArray>();
      db.close();
      expect(raw.toDart.every((e) => e.isA<JSArrayBuffer>()), true);

      final reopened = await _open(name, key: _key);
      final reopenedBox = await reopened.openBox<Object>('x');
      expect(await reopenedBox.getAllValues(), values);

      for (final key in [_otherKey, null]) {
        final wrong = await _open(name, key: key);
        await expectLater(
          wrong.openBox<Object>('x'),
          throwsA(isA<HiveError>()),
        );
      }
    });

    test('still reads values stored in the clear', () async {
      final name = _uniqueName();
      final before = await (await _open(name)).openBox<String>('x');
      await before.put('old', 'plain');
      for (var i = 0; i < 2; i++) {
        final box = await (await _open(name, key: _key)).openBox<String>('x');
        expect(await box.get('old'), 'plain');
        await box.put('new', 'secret');
        expect(await box.getAllValues(), {'new': 'secret', 'old': 'plain'});
      }
      final withoutKey = await (await _open(name)).openBox<String>('x');
      await expectLater(withoutKey.get('new'), throwsA(isA<HiveError>()));
    });
  });

  test('typed values can be read back', () async {
    final name = _uniqueName();
    Future<void> check<V extends Object>(V value) async {
      for (final key in [null, _key]) {
        final suffix = '$name$V${key == null}';
        final box = await (await _open(suffix, key: key)).openBox<V>('x');
        await box.put('a', value);
        final reopened = await (await _open(suffix, key: key)).openBox<V>('x');
        expect(await reopened.get('a'), value, reason: '$V');
        expect(await reopened.getAllValues(), {'a': value}, reason: '$V');
      }
    }

    await check<List<String>>(['a']);
    await check<List<String?>>(['a', null]);
    await check<List<num>>([1, 1.5]);
    await check<List<double>>([1, 1.5]);
    await check<Map<String, int>>({'a': 1});
    await check<Map<String, dynamic>>({'a': 1, 'b': null});
    await check<Map<String, List<Map<String, int>>>>({
      'a': [
        {'b': 1},
      ],
    });
  });

  test('a value of another type throws', () async {
    final name = _uniqueName();
    final box = await (await _open(name)).openBox<List<dynamic>>('x');
    await box.put('a', ['a', 1]);
    final typed = await (await _open(name)).openBox<List<String>>('x');
    await expectLater(typed.get('a'), throwsA(isA<TypeError>()));
  });
}
