@TestOn('vm')
library;

import 'dart:async';
import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data';

import 'package:hive_ce/hive_ce.dart';
import 'package:hive_ce/src/hive_impl.dart';
import 'package:hive_ce/src/isolate/handler/isolate_entry_point.dart';
import 'package:hive_ce/src/isolate/isolated_hive_impl/hive_isolate_name.dart';
import 'package:hive_ce/src/isolate/isolated_hive_impl/impl/isolated_hive_impl_vm.dart';
import 'package:hive_ce/src/util/logger.dart';
import 'package:isolate_channel/isolate_channel.dart';
import 'package:test/test.dart';

import '../../integration/isolate_test.dart';
import '../common.dart';

/// Keeps the first mapping, like the name server of Flutter
class _StrictIns extends TestIns {
  @override
  bool registerPortWithName(dynamic port, String name) =>
      lookupPortByName(name) == null && super.registerPortWithName(port, name);
}

/// Runs in another isolate, which exits without closing the box
Future<void> _openAndExit(String path, IsolateNameServer ins) =>
    Isolate.run(() async {
      final hive = IsolatedHiveImpl();
      await hive.init(path, isolateNameServer: ins);
      await (await hive.openBox<int>('box')).put('key', 1);
    });

Future<void> _settle() => Future.delayed(const Duration(milliseconds: 100));

void main() {
  late String path;
  late IsolateNameServer ins;

  setUp(() async {
    Logger.level = LoggerLevel.error;
    path = (await getTempDir()).path;
    ins = _StrictIns();
  });

  /// Each instance is a client like the IsolatedHive of another isolate
  Future<IsolatedHiveImpl> createClient({String? directory}) async {
    final hive = IsolatedHiveImpl();
    addTearDown(hive.close);
    await hive.init(directory ?? path, isolateNameServer: ins);
    return hive;
  }

  // The lock file is emptied when the box is closed
  bool isLocked(String name) {
    final file = File('$path/$name.lock');
    return file.existsSync() && file.lengthSync() > 0;
  }

  group('closing', () {
    test('keeps the box open for other clients', () async {
      final a = await createClient();
      final b = await createClient();
      final boxA = await a.openBox<int>('box');
      final boxB = await b.openBox<int>('box');

      final eventsA = <int?>[];
      final doneA = Completer<void>();
      boxA.watch().listen(
            (e) => eventsA.add(e.value as int?),
            onDone: doneA.complete,
          );
      final eventsB = <int?>[];
      boxB.watch().listen((e) => eventsB.add(e.value as int?));

      await boxA.put('key', 1);
      await boxA.close();
      await doneA.future;
      expect(boxA.isOpen, isFalse);
      expect(a.isBoxOpen('box'), isFalse);
      await expectLater(boxA.get('key'), throwsIsolatedHiveError(['closed']));
      await expectLater(
        boxA.put('key', 5),
        throwsIsolatedHiveError(['closed']),
      );

      expect(boxB.isOpen, isTrue);
      expect(await boxB.get('key'), 1);
      await boxB.put('key', 2);
      await _settle();
      expect(eventsA, [1]);
      expect(eventsB, [1, 2]);
      expect(isLocked('box'), isTrue);

      final again = await a.openBox<int>('box');
      expect(await again.get('key'), 2);
      await boxB.close();
      expect(isLocked('box'), isTrue);
      await again.close();
      expect(isLocked('box'), isFalse);
    });

    test('ends the only handle of a client that opened twice', () async {
      final hive = await createClient();
      final box = await hive.openBox('box');
      expect(await hive.openBox('box'), same(box));
      await box.close();
      expect(isLocked('box'), isFalse);
    });

    test('happens when the isolate of the last client exits', () async {
      final hive = await createClient();
      await _openAndExit(path, ins);

      for (var i = 0; i < 100 && isLocked('box'); i++) {
        await _settle();
      }
      expect(isLocked('box'), isFalse);
      expect(await (await hive.openBox<int>('box')).get('key'), 1);
    });

    test('does not affect a box opened in the meantime', () async {
      final hive = await createClient();
      final box = await hive.openBox('box');
      final writes = [
        for (var i = 0; i < 100; i++) box.put(i, 'value' * 1000),
      ];
      final first = hive.close();
      final second = box.close();
      final again = await hive.openBox('box');
      await Future.wait([first, second, ...writes]);

      expect(again, isNot(same(box)));
      expect(await again.length, 100);
      await again.put('key', 1);
      expect(await again.get('key'), 1);
    });

    test('and opening in another client take turns', () async {
      final a = await createClient();
      final b = await createClient();
      final boxA = await a.openBox('box');
      await boxA.put('key', 1);
      final closing = boxA.close();
      final boxB = await b.openBox('box');
      await closing;
      expect(await boxB.get('key'), 1);
    });

    test('is over even if it fails', () async {
      final hive = await createClient();
      final box = await hive.openBox('box');
      await box.put('key', 1);
      File('$path/box.lock').deleteSync();
      await box.close().catchError((_) {});
      expect(box.isOpen, isFalse);
      expect(await (await hive.openBox('box')).get('key'), 1);
    });

    test('ends the Hive isolate if no other isolate can use it', () async {
      final hive = IsolatedHiveImpl();
      addTearDown(hive.close);
      final exited = Completer<void>();
      hive.spawnHiveIsolate = () => spawnIsolate(
            isolateEntryPoint,
            debugName: hiveIsolateName,
            onExit: () {
              if (!exited.isCompleted) exited.complete();
            },
          );
      await hive.init(path);
      final write = (await hive.openBox('box')).put('key', 1);
      await hive.close();
      await write;
      await exited.future;

      // As before, there is no need to initialize again
      expect(await hive.boxExists('box'), isTrue);
      expect(await (await hive.openBox('box')).get('key'), 1);
    });
  });

  test('deleting a box closes it in all clients', () async {
    final a = await createClient();
    final b = await createClient();
    for (final delete in [
      () => a.deleteBoxFromDisk('box'),
      () async => (await a.openBox('box')).deleteFromDisk(),
    ]) {
      final boxB = await b.openBox('box');
      await boxB.put('key', 1);
      final done = Completer<void>();
      boxB.watch().listen((_) {}, onDone: done.complete);
      await _settle();

      await delete();
      await done.future;
      expect(File('$path/box.hive').existsSync(), isFalse);
      expect(boxB.isOpen, isFalse);
      expect(b.isBoxOpen('box'), isFalse);

      expect(await (await a.openBox('box')).isEmpty, isTrue);
      expect(await (await b.openBox('box')).isEmpty, isTrue);
      await a.close();
      await b.close();
    }
  });

  test('deleting a box keeps the one with this name at another path', () async {
    final directories = [
      for (final name in ['a', 'b']) '$path/$name',
    ];
    final hive = await createClient(directory: directories[0]);
    final other = await hive.openBox('box', path: directories[1]);
    await other.put('key', 1);
    await other.close();
    final box = await hive.openBox('box');
    await box.put('key', 1);

    await hive.deleteBoxFromDisk('box', path: directories[1]);
    expect(File('${directories[1]}/box.hive').existsSync(), isFalse);
    expect(box.isOpen, isTrue);
    expect(await box.get('key'), 1);

    await hive.deleteBoxFromDisk('box', path: '${directories[0]}/.');
    expect(File('${directories[0]}/box.hive').existsSync(), isFalse);
    expect(box.isOpen, isFalse);
  });

  group('.init()', () {
    test('at the same time results in one Hive isolate', () async {
      final a = IsolatedHiveImpl();
      final b = IsolatedHiveImpl();
      addTearDown(a.close);
      addTearDown(b.close);
      await Future.wait([
        a.init(path, isolateNameServer: ins),
        b.init(path, isolateNameServer: ins),
      ]);
      final boxA = await a.openBox('box');
      final boxB = await b.openBox('box');
      await boxA.put('a', 1);
      await boxB.put('b', 2);
      expect(await boxA.toMap(), {'a': 1, 'b': 2});
      expect(await boxB.toMap(), {'a': 1, 'b': 2});

      // The exit of the surplus isolate must not remove the mapping
      await _settle();
      final c = await createClient();
      expect(await (await c.openBox('box')).length, 2);
    });

    test('works with a name server that replaces mappings', () async {
      ins = TestIns();
      final [a, b] = await Future.wait([createClient(), createClient()]);
      await (await a.openBox('box')).put('a', 1);
      expect(await (await b.openBox('box')).get('a'), 1);
    });

    test('can overlap with other calls', () async {
      final hive = IsolatedHiveImpl();
      addTearDown(hive.close);
      final inits = [
        for (var i = 0; i < 2; i++) hive.init(path, isolateNameServer: ins),
      ];
      final box = await hive.openBox('box');
      await Future.wait(inits);
      expect(await box.path, '$path/box.hive');
    });

    test('does not change the path for other clients', () async {
      final a = await createClient();
      final b = await createClient(directory: '$path/other');
      expect(await (await a.openBox('a')).path, '$path/a.hive');
      expect(await (await b.openBox('b')).path, '$path/other/b.hive');
      expect(await a.boxExists('b'), isFalse);
      expect(await b.boxExists('b'), isTrue);
    });
  });

  test('uninitialized', () async {
    final hive = IsolatedHiveImpl();
    await expectLater(hive.openBox('box'), throwsHiveError(['initialized']));
    await expectLater(hive.boxExists('box'), throwsHiveError(['initialized']));
    await hive.close();
  });

  group('encryption', () {
    final cipher = HiveAesCipher(List.filled(32, 1));
    final otherCipher = HiveAesCipher(List.filled(32, 2));

    test('has to match a box that is already open', () async {
      final a = await createClient();
      final b = await createClient();
      final boxA = await a.openBox('box', encryptionCipher: cipher);
      await boxA.put('key', 1);
      await a.openBox('plain');

      await expectLater(b.openBox('box'), throwsHiveError(['different']));
      await expectLater(
        b.openBox('box', encryptionCipher: otherCipher),
        throwsHiveError(['different']),
      );
      await expectLater(
        b.openBox('plain', encryptionCipher: cipher),
        throwsHiveError(['no encryption key']),
      );
      expect(b.isBoxOpen('box'), isFalse);

      final boxB = await b.openBox('box', encryptionCipher: cipher);
      expect(await boxB.get('key'), 1);
    });

    for (final lazy in [false, true]) {
      Future<IsolatedBoxBase> open(
        IsolatedHiveImpl hive,
        HiveCipher? encryptionCipher,
      ) =>
          lazy
              ? hive.openLazyBox('box', encryptionCipher: encryptionCipher)
              : hive.openBox('box', encryptionCipher: encryptionCipher);

      test('is refused for an unencrypted box, lazy: $lazy', () async {
        // Enough values for some to look like valid padding by chance
        final plain = await (HiveImpl()..init(path)).openBox('box');
        await plain.putAll({for (var i = 0; i < 1000; i++) i: 'value $i' * 9});
        await plain.close();
        final file = File('$path/box.hive');
        final bytes = file.readAsBytesSync();

        final hive = await createClient();
        await expectLater(
          open(hive, cipher),
          throwsHiveError(['not written with the given encryption key']),
        );
        expect(file.readAsBytesSync(), bytes);
        expect(isLocked('box'), isFalse);
        expect(await (await open(hive, null)).get(7), 'value 7' * 9);
      });

      test('is accepted if any value can be read, lazy: $lazy', () async {
        final plain = await (HiveImpl()..init(path)).openBox('plain');
        await plain.put('a', 'plain');
        await plain.close();
        final encrypted = await (HiveImpl()..init(path))
            .openBox('encrypted', encryptionCipher: cipher);
        await encrypted.put('b', 'encrypted');
        await encrypted.close();
        File('$path/box.hive').writeAsBytesSync([
          ...File('$path/plain.hive').readAsBytesSync(),
          ...File('$path/encrypted.hive').readAsBytesSync(),
        ]);

        final box = await open(await createClient(), cipher);
        expect(await box.get('b'), 'encrypted');
      });

      test('is accepted for an empty box, lazy: $lazy', () async {
        final hive = await createClient();
        final plain = await open(hive, null);
        await plain.put('key', 1);
        await plain.delete('key');
        await plain.close();
        final box = await open(hive, cipher);
        await box.put('key', 2);
        expect(await box.get('key'), 2);
      });
    }
  });

  group('.watch()', () {
    test('delivers events once after listening again', () async {
      final hive = await createClient();
      final box = await hive.openBox('box');
      await box.watch().listen((_) {}).cancel();
      final events = [];
      box.watch().listen((e) => events.add(e.value));
      await box.put('key', 1);
      await _settle();
      expect(events, [1]);
    });

    test('delivers events once after simultaneous opens', () async {
      final a = await createClient();
      final b = await createClient();
      final [box, _] = await Future.wait([a.openBox('box'), b.openBox('box')]);
      final events = [];
      box.watch().listen((e) => events.add(e.value));
      await box.put('key', 1);
      await _settle();
      expect(events, [1]);
    });

    test('works after reopening the box', () async {
      final hive = await createClient();
      await (await hive.openBox('box')).close();
      final box = await hive.openBox('box');
      expect(box.watch().map((e) => e.value), emits(1));
      await _settle();
      await box.put('key', 1);
    });
  });

  test('closing ends a stream without listeners', () async {
    final hive = await createClient();
    final box = await hive.openBox('box');
    final stream = box.watch();
    await stream.listen((_) {}).cancel();
    await box.close();
    // An open stream would keep the isolate alive
    expect(await stream.toList(), isEmpty);
  });

  test('reading a value does not send the whole file', () async {
    final hive = await createClient();
    final box = await hive.openBox('box');
    await box.putAll({for (var i = 0; i < 100; i++) i: 'value' * 1000});
    await box.close();
    await hive.openBox('box');

    final channel = IsolateMethodChannel('box', hive.connection);
    for (final (method, arguments) in [
      ('get', {'name': 'box', 'key': 7}),
      ('getAt', {'name': 'box', 'index': 7}),
    ]) {
      final value = await channel.invokeMethod<Uint8List>(method, arguments);
      expect(value.buffer.lengthInBytes, lessThan(10000));
    }
  });
}
