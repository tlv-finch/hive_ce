// O1/F1: on web, writeFrames encodes and issues one frame at a time. A value that
// cannot be encoded throws after the frames before it were stored; memory rolls
// back, storage does not. Fixed upstream in 2.25.0. For the same reason a value
// changed after putAll() was called is stored as changed.
// Run with: dart test -p chrome --run-skipped (CHROME_EXECUTABLE if elsewhere)
@Tags(['finding'])
@TestOn('browser')
library;

// ignore: implementation_imports
import 'package:hive_ce/src/hive_impl.dart';
import 'package:test/test.dart';

var _n = 0;
String fresh() => 'web_${DateTime.now().microsecondsSinceEpoch}_${_n++}';

void main() {
  test('a putAll that throws stores nothing', () async {
    final hive = HiveImpl();
    final name = fresh();
    var box = await hive.openBox<dynamic>(name);
    await box.put('a', 'old');
    await expectLater(
        box.putAll({'a': 'new', 'b': Object()}), throwsA(anything));
    expect(box.toMap(), {'a': 'old'});
    await box.close();
    box = await hive.openBox<dynamic>(name);
    expect(box.toMap(), {'a': 'old'}, reason: 'after reopening');
  });
}
