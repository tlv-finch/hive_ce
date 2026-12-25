// C4. ignoreTypeId(id) without a type argument registers an adapter for
// `dynamic` (type_registry_impl.dart:234), which findAdapterForValue (:123)
// accepts for any value. Objects with no exact adapter are then written as
// nothing at all, and the put succeeds.
@Tags(['finding'])
library;

import 'dart:io';

import 'package:hive_ce/hive_ce.dart';
import 'package:hive_ce/src/hive_impl.dart';
import 'package:test/test.dart';

class User {
  User(this.name);
  final String name;
}

/// As freezed generates: the runtime type is not the adapter's type.
class _UserImpl extends User {
  _UserImpl(super.name);
}

class UserAdapter extends TypeAdapter<User> {
  @override
  final typeId = 4;
  @override
  User read(BinaryReader reader) => _UserImpl(reader.readString());
  @override
  void write(BinaryWriter writer, User obj) => writer.writeString(obj.name);
}

void main() {
  late Directory dir;
  setUp(() => dir = Directory.systemTemp.createTempSync('codec_swallow'));
  tearDown(() => dir.deleteSync(recursive: true));

  test('a type with an adapter is still stored after ignoreTypeId', () async {
    HiveImpl start() => HiveImpl()
      ..init(dir.path)
      ..ignoreTypeId(3)
      ..registerAdapter(UserAdapter());
    var hive = start();
    await (await hive.openBox<dynamic>('b')).put('k', _UserImpl('ann'));
    await hive.close();
    hive = start();
    final got = (await hive.openBox<dynamic>('b')).get('k');
    await hive.close();
    expect(got, isA<User>());
  });

  test('a type with no adapter is still refused after ignoreTypeId', () async {
    final hive = HiveImpl()
      ..init(dir.path)
      ..ignoreTypeId(3);
    final box = await hive.openBox<dynamic>('b');
    Object? error;
    try {
      await box.put('k', User('ann'));
    } catch (e) {
      error = e;
    }
    await hive.close();
    expect(error, isA<HiveError>());
  });
}
