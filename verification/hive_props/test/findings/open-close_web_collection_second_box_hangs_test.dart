// W3: on web, opening a second box in one collection needs a database upgrade,
// which is blocked by the connection the same open just made.
// Run with: dart test -p chrome (CHROME_EXECUTABLE if Chrome is elsewhere)
@Tags(['finding'])
@TestOn('browser')
library;

// ignore: implementation_imports
import 'package:hive_ce/src/hive_impl.dart';
import 'package:test/test.dart';

const limit = Duration(seconds: 3);

void main() {
  test('two boxes can share a collection', () async {
    final hive = HiveImpl();
    final a = await hive.openBox<dynamic>('a', collection: 'two_boxes');
    await a.close();
    await hive.openBox<dynamic>('b', collection: 'two_boxes').timeout(limit);
  });
}
