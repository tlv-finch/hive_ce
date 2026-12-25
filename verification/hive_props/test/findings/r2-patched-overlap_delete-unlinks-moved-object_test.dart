@Tags(['finding'])
library;

import 'dart:io';

import 'package:hive_ce/hive_ce.dart';
import 'package:hive_ce/src/hive_impl.dart';
import 'package:test/test.dart';

class Note extends HiveObject {
  Note(this.text);
  final String text;
}

class NoteAdapter extends TypeAdapter<Note> {
  @override
  final typeId = 1;
  @override
  Note read(BinaryReader reader) => Note(reader.readString());
  @override
  void write(BinaryWriter writer, Note obj) => writer.writeString(obj.text);
}

/// HiveObject.delete() looks at the object's box again after waiting for the
/// disk. If the object has been stored in a lazy box meanwhile, delete()
/// unlinks it from that box, which still holds it.
void main() {
  late Directory dir;
  late HiveImpl hive;

  setUp(() {
    dir = Directory.systemTemp.createTempSync('hive_finding');
    hive = HiveImpl()
      ..init(dir.path)
      ..registerAdapter(NoteAdapter());
  });
  tearDown(() async {
    await hive.close();
    dir.deleteSync(recursive: true);
  });

  test('M6 an object moved from an eager box to a lazy one knows its new box',
      () async {
    final inbox = await hive.openBox<dynamic>('inbox');
    final archive = await hive.openLazyBox<Note>('archive');
    final note = Note('hello');
    await inbox.put(1, note);

    // Earlier work in the inbox keeps the delete waiting.
    final earlier = [
      for (var i = 0; i < 200; i++) inbox.put('x$i', 'y' * 1000),
    ];
    final deleted = note.delete();
    var deleteDone = false;
    deleted.then((_) => deleteDone = true).ignore();
    expect(note.box, isNull, reason: 'already out of the inbox');
    await archive.put(7, note);
    expect(note.box, same(archive));
    expect(deleteDone, isFalse, reason: 'the overlap this test needs');
    await deleted;
    await Future.wait(earlier);

    expect((await archive.get(7))?.text, 'hello');
    expect(note.box, same(archive));
    expect(note.key, 7);
    await note.save(); // throws: "This object is currently not in a box."
  });

  test('M6 an object put back into its lazy box during its delete stays linked',
      () async {
    // Compacts after the delete, so delete() ends after the put does.
    final box = await hive.openLazyBox<Note>('b',
        compactionStrategy: (entries, deleted) => deleted > 0);
    final note = Note('hello');
    await box.put(1, note);
    final deleted = note.delete();
    await Future.wait([deleted, box.put(1, note)]);

    expect((await box.get(1))?.text, 'hello');
    expect(note.box, same(box));
  });
}
