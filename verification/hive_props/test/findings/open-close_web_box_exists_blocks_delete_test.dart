// W3/K4: on web, boxExists opens the database and never closes it, so a later
// deleteBoxFromDisk (and every open after that) waits forever.
// Run with: dart test -p chrome (CHROME_EXECUTABLE if Chrome is elsewhere)
@Tags(['finding'])
@TestOn('browser')
library;

// ignore: implementation_imports
import 'package:hive_ce/src/hive_impl.dart';
import 'package:test/test.dart';

const limit = Duration(seconds: 3);

void main() {
  test('a box can be deleted after asking whether it exists', () async {
    final hive = HiveImpl();
    final box = await hive.openBox<dynamic>('exists_then_delete');
    await box.close();
    expect(await hive.boxExists('exists_then_delete'), isTrue);
    await hive.deleteBoxFromDisk('exists_then_delete').timeout(limit);
  });
}
