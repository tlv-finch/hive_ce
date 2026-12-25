// get() of one value must not send the whole box file between isolates.
@Tags(['finding'])
library;

import 'dart:io';
import 'dart:typed_data';

import 'package:hive_ce/src/hive_impl.dart';
import 'package:hive_ce/src/isolate/isolated_hive_impl/impl/isolated_hive_impl_vm.dart';
import 'package:hive_ce/src/util/logger.dart';
import 'package:isolate_channel/isolate_channel.dart';
import 'package:test/test.dart';

late Directory dir;
final _started = <IsolatedHiveImpl>[];

/// One Dart isolate's IsolatedHive: each has its own instance of this class,
/// and all talk to the Hive isolate by message, so two instances here behave
/// as two isolates do.
IsolatedHiveImpl hiveOfAnIsolate() {
  final hive = IsolatedHiveImpl();
  _started.add(hive);
  return hive;
}

void setUpAndDown() {
  setUp(() {
    Logger.level = LoggerLevel.error;
    dir = Directory.systemTemp.createTempSync('hive_isolated_');
  });
  tearDown(() async {
    for (final hive in _started) {
      try {
        hive.connection.close();
      } catch (_) {} // never connected
    }
    _started.clear();
    dir.deleteSync(recursive: true);
  });
}

void main() {
  setUpAndDown();

  test('bytes sent for one small value', () async {
    final hive = HiveImpl()..init(dir.path);
    final box = await hive.openBox('x');
    await box.putAll({for (var i = 0; i < 2000; i++) i: 'v' * 1000});
    await box.close();
    final isolated = hiveOfAnIsolate();
    await isolated.init(dir.path);
    await isolated.openBox('x');
    final sent = await IsolateMethodChannel('box', isolated.connection)
        .invokeMethod<Uint8List>('get', {'name': 'x', 'key': 7});
    expect(sent.length, lessThan(1100));
    expect(sent.buffer.lengthInBytes, lessThan(10000));
  });
}
