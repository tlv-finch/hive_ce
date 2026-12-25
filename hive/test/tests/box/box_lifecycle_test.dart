@TestOn('vm')
library;

import 'dart:io';

import 'package:hive_ce/hive_ce.dart';
import 'package:hive_ce/src/binary/binary_writer_impl.dart';
import 'package:hive_ce/src/binary/frame.dart';
import 'package:hive_ce/src/hive_impl.dart';
import 'package:hive_ce/src/object/hive_list_impl.dart';
import 'package:path/path.dart' as path;
import 'package:test/test.dart';

import '../common.dart';

class _Item extends HiveObject {
  _Item(this.value);

  final Object? value;
}

class _ItemAdapter extends TypeAdapter<_Item> {
  @override
  final typeId = 0;

  @override
  _Item read(BinaryReader reader) => _Item(reader.read());

  @override
  void write(BinaryWriter writer, _Item obj) => writer.write(obj.value);
}

/// Can't be written because it has no adapter
class _Unknown {}

void main() {
  late Directory dir;
  late HiveImpl hive;

  setUp(() async {
    dir = await getTempDir();
    hive = HiveImpl()
      ..init(dir.path)
      ..registerAdapter(_ItemAdapter());
  });

  tearDown(() => hive.close());

  File file(String extension) => File(path.join(dir.path, 'box.$extension'));

  Future<BoxBase<E>> open<E>(bool lazy) =>
      lazy ? hive.openLazyBox<E>('box') : hive.openBox<E>('box');

  Future<Object?> get(BoxBase box, Object key) async =>
      box is LazyBox ? await box.get(key) : (box as Box).get(key);

  for (final lazy in [false, true]) {
    group(lazy ? '(lazy)' : '(not lazy)', () {
      test('open waits for a running close', () async {
        final box = await open<int>(lazy);
        final write = box.put('a', 1);
        final closing = box.close();
        final reopened = await open<int>(lazy);
        await Future.wait([write, closing]);

        expect(reopened, isNot(same(box)));
        expect(reopened.isOpen, true);
        expect(await get(reopened, 'a'), 1);
      });

      test('close does not wait for paused listeners', () async {
        final box = await open<int>(lazy);
        final subscription = box.watch().listen((_) {})..pause();
        await box.put('a', 1);
        await box.close();
        await subscription.cancel();
      });

      test('writes that are running while the box is closed succeed', () async {
        final box = await open<int>(lazy);
        await Future.wait([box.put('a', 1), box.clear(), box.close()]);
        expect((await open<int>(lazy)).isEmpty, true);
      });

      test('writes after clear are kept', () async {
        final box = await open<int>(lazy);
        await box.put('a', 1);
        await Future.wait([box.clear(), box.add(2)]);
        expect(box.keys, [0]);

        await box.close();
        final reopened = await open<int>(lazy);
        expect(reopened.keys, [0]);
        expect(await get(reopened, 0), 2);
      });

      test('a delete sees the put before it', () async {
        final box = await open<int>(lazy);
        await Future.wait([box.put('a', 1), box.delete('a')]);
        expect(box.isEmpty, true);

        await box.close();
        expect((await open<int>(lazy)).isEmpty, true);
      });

      test('compact removes deleted entries written while it waited', () async {
        final box = await open<int>(lazy);
        await box.put('a', 1);
        final length = file('hive').lengthSync();
        await box.put('a', 2);
        await Future.wait([
          box.compact(),
          for (var i = 0; i < 10; i++) box.put('a', i),
        ]);
        await box.compact();
        expect(file('hive').lengthSync(), length);
      });

      test('refuses all entries if a HiveObject is already stored', () async {
        final box = await open<Object>(lazy);
        final item = _Item(1);
        await box.put('a', item);
        await expectLater(
          (box as dynamic).putAll(<dynamic, Object>{'b': 1, 'c': item}),
          throwsHiveError(['two different keys']),
        );
        expect(box.keys, ['a']);

        await box.close();
        expect((await open<Object>(lazy)).keys, ['a']);
      });

      test('collections keep the type of the box', () async {
        Future<void> check<E>(E value) async {
          await (await open<E>(lazy)).put('a', value);
          await hive.close();
          expect(await get(await open<E>(lazy), 'a'), value);
          await hive.deleteBoxFromDisk('box');
        }

        await check<List<String>>(const []);
        await check<List<double>>(const []);
        await check<Set<String>>(const {});
        await check<Set<bool>>({true, false});
      });

      test('a damaged entry does not affect the ones after it', () async {
        var box = await open<Object>(lazy);
        final ends = [0];
        for (final key in ['a', 'b', 'c']) {
          await box.put(key, 'value $key');
          ends.add(file('hive').lengthSync());
        }
        await box.close();

        final bytes = file('hive').readAsBytesSync();
        file('hive').writeAsBytesSync([...bytes]..[ends[1] + 10] ^= 1);
        box = await open<Object>(lazy);
        expect(box.keys, ['a', 'c']);
        expect(await get(box, 'c'), 'value c');
        await box.close();

        // The entry is removed from the file
        expect(file('hive').readAsBytesSync(), [
          ...bytes.sublist(0, ends[1]),
          ...bytes.sublist(ends[2]),
        ]);
      });

      test('deleteFromDisk does not break a reopened box', () async {
        for (var delay = 0; delay < 10; delay++) {
          final box = await open<int>(lazy);
          await box.put('a', 1);
          await box.close();
          final reopening = open<int>(lazy);
          for (var i = 0; i < delay; i++) {
            await Future.delayed(Duration.zero);
          }
          try {
            await box.deleteFromDisk();
          } on HiveError catch (e) {
            expect(e.message, contains('opened again'));
          }
          await (await reopening).put('b', delay);
          await hive.close();
          expect(await get(await open<int>(lazy), 'b'), delay);
          await hive.close();
        }
      });

      test('deleteFromDisk works on a closed box', () async {
        final box = await open<int>(lazy);
        await box.put('a', 1);
        await box.close();
        file('hivec').writeAsStringSync('left over');
        await box.deleteFromDisk();
        expect(dir.listSync(), isEmpty);
      });

      test('an object that was replaced is not linked anymore', () async {
        final box = await open<_Item>(lazy);
        final item = _Item(1);
        await box.put('a', item);
        await box.put('a', _Item(2));
        expect(item.box, null);
        expect(item.isInBox, false);

        await box.put('b', item);
        expect(item.key, 'b');
      });

      test('a default value is not stored until it is saved', () async {
        final box = await open<_Item>(lazy);
        final item = _Item(1);
        if (box is LazyBox<_Item>) {
          await box.get('a', defaultValue: item);
        } else {
          (box as Box<_Item>).get('a', defaultValue: item);
        }
        expect(item.isInBox, false);

        await item.save();
        expect(item.isInBox, true);
        expect(box.keys, ['a']);
      });
    });
  }

  test('a failed put restores the previous object and its lists', () async {
    final box = await hive.openBox<_Item>('box');
    final item = _Item(1);
    await box.put('a', item);
    final list = HiveList<_Item>(box, objects: [item]);
    final failing = _Item(_Unknown());
    await expectLater(box.put('a', failing), throwsHiveError(['adapter']));

    expect(box.get('a'), same(item));
    expect(item.isInBox, true);
    expect(failing.isInBox, false);
    expect(list, [item]);
  });

  test('a failed put does not restore values that were cleared', () async {
    final box = await hive.openBox<Object>('box');
    await box.put('a', 1);
    final failed = expectLater(
      box.put('a', _Unknown()),
      throwsHiveError(['adapter']),
    );
    await Future.wait([failed, box.clear()]);
    expect(box.isEmpty, true);
  });

  test('a list contains the new object after an update', () async {
    final box = await hive.openBox<_Item>('box');
    await box.putAll({'a': _Item(1), 'b': _Item(2)});
    final list = HiveList<_Item>(box, objects: box.values.toList());
    await box.put('a', _Item(3));
    expect(list.map((e) => e.value), [3, 2]);
    await box.delete('b');
    expect(list.map((e) => e.value), [3]);
    list.dispose();
  });

  test('a list finds objects whose keys were stored again', () async {
    final box = await hive.openBox<_Item>('box');
    await box.putAll({'a': _Item(1), 'b': _Item(2)});
    await box.add(_Item(3));
    final list = HiveListImpl<_Item>.lazy('box', ['a', 'b', 0])
      ..debugHive = hive;
    await box.clear();
    await box.putAll({'a': _Item(10), 'b': _Item(20)});
    await box.add(_Item(30));
    // The key 0 now belongs to another object
    expect(list.map((e) => e.value), [10, 20]);
  });

  test('the key of a deleted object is not used again', () async {
    var box = await hive.openBox<_Item>('box');
    await box.addAll([_Item(1), _Item(2)]);
    await box.delete(1);
    await box.compact();
    await box.close();
    box = await hive.openBox<_Item>('box');
    expect(await box.add(_Item(3)), 2);
  });

  test('deleteBoxFromDisk deletes the box at the given path', () async {
    final otherDir = await getTempDir();
    final other = await hive.openBox<int>('box', path: otherDir.path);
    await other.close();
    await hive.openBox<int>('box');
    await hive.deleteBoxFromDisk('box', path: otherDir.path);
    expect(hive.isBoxOpen('box'), true);
    expect(otherDir.listSync(), isEmpty);
  });

  test('deleteBoxFromDisk recognizes other spellings of a path', () async {
    final box = await hive.openBox<int>('box');
    await hive.deleteBoxFromDisk('box', path: path.join(dir.path, '.'));
    expect(box.isOpen, false);
    expect(dir.listSync(), isEmpty);
  });

  test('compact twice after deleting an object that is not the last', () async {
    var box = await hive.openBox<_Item>(
      'box',
      compactionStrategy: (_, __) => false,
    );
    await box.addAll([for (var i = 0; i < 7; i++) _Item('value $i')]);
    await box.delete(5);
    await box.compact();
    await box.put(0, _Item('new'));
    await Future.wait([box.compact(), box.put(6, _Item('new'))]);
    await box.close();
    box = await hive.openBox<_Item>('box', crashRecovery: false);
    expect(
      box.values.map((e) => e.value),
      ['new', for (var i = 1; i < 5; i++) 'value $i', 'new'],
    );
  });

  test('a failed put keeps the original key', () async {
    final box = await hive.openBox<Object>(
      'box',
      keyComparator: (a, b) => a.toLowerCase().compareTo(b.toLowerCase()),
    );
    await box.put('A', 1);
    await expectLater(box.put('a', _Unknown()), throwsHiveError(['adapter']));
    expect(box.keys, ['A']);
  });

  test('a wrong key does not delete entries after ones without key crc',
      () async {
    final right = HiveAesCipher(List.filled(32, 1));
    final wrong = HiveAesCipher(List.filled(32, 2));
    final writer = BinaryWriterImpl(hive)
      ..writeFrame(Frame('a', 1), cipher: right, keyCrc: 0)
      ..writeFrame(Frame('b', 2), cipher: right)
      ..writeFrame(Frame('c', 3), cipher: right);
    file('hive').writeAsBytesSync(writer.toBytes());
    hive.setIsolated();
    await expectLater(
      hive.openBox('box', keyCrc: wrong.calculateKeyCrc()),
      throwsHiveError(['key is wrong']),
    );
    final box = await hive.openBox('box', keyCrc: right.calculateKeyCrc());
    expect(box.keys, ['a', 'b', 'c']);
  });

  test('close and deleteFromDisk without a lock file', () async {
    var box = await hive.openBox<int>('box');
    file('lock').deleteSync();
    await box.close();
    box = await hive.openBox<int>('box');
    file('lock').deleteSync();
    await box.deleteFromDisk();
    expect(dir.listSync(), isEmpty);
  });

  test('a wrong key does not delete the box', () async {
    final cipher = HiveAesCipher(List.filled(32, 1));
    var box = await hive.openBox<int>('box', encryptionCipher: cipher);
    await box.put('a', 1);
    await box.close();
    for (final wrong in [null, HiveAesCipher(List.filled(32, 2))]) {
      await expectLater(
        hive.openBox<int>('box', encryptionCipher: wrong),
        throwsHiveError(['cipher']),
      );
    }
    box = await hive.openBox<int>('box', encryptionCipher: cipher);
    expect(box.get('a'), 1);
  });

  test('a file that was never written opens as an empty box', () async {
    file('hive').writeAsBytesSync(List.filled(100, 0));
    expect((await hive.openBox<int>('box')).isEmpty, true);
  });

  test('BoxEvents of a put and a delete differ', () {
    expect(BoxEvent('a', 1, false), isNot(BoxEvent('a', 1, true)));
  });
}
