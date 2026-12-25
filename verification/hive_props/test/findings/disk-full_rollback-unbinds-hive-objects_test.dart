// F1/M6: undoing a failed write restores the values but not the HiveObjects'
// links to the box: the kept object has lost its box and key, the rejected one
// still has them. Plain dart:io: the write fails while encoding.
@Tags(['finding'])
library;

import 'dart:io';

import 'package:hive_ce/hive_ce.dart';
import 'package:hive_props/harness.dart';
import 'package:test/test.dart';

class Note extends HiveObject {
  Note(this.text);
  String text;
}

class NoteAdapter extends TypeAdapter<Note> {
  bool fail = false;
  @override
  final typeId = 1;
  @override
  Note read(BinaryReader reader) => Note(reader.readString());
  @override
  void write(BinaryWriter writer, Note obj) {
    if (fail) throw const FileSystemException('stands in for a full disk');
    writer.writeString(obj.text);
  }
}

void main() {
  late Directory dir;
  setUp(() => dir = Directory.systemTemp.createTempSync('hive_props_'));
  tearDown(() => dir.deleteSync(recursive: true));

  test('the stored object still knows its box', () async {
    final (hive, box) = await openBox(dir.path, const BoxConfig());
    final adapter = NoteAdapter();
    hive.registerAdapter(adapter);
    final kept = Note('kept');
    await box.put('a', kept);
    adapter.fail = true;
    await expectLater(
        box.put('a', Note('new')), throwsA(isA<FileSystemException>()));
    adapter.fail = false;
    expect((box as Box).get('a'), same(kept));
    final bound = kept.isInBox;
    await hive.close();
    expect(bound, isTrue, reason: 'kept.save() and kept.delete() now throw');
  });

  test('a rejected object can be added again', () async {
    final (hive, box) = await openBox(dir.path, const BoxConfig());
    final adapter = NoteAdapter();
    hive.registerAdapter(adapter);
    final note = Note('new');
    adapter.fail = true;
    await expectLater(
        (box as Box).add(note), throwsA(isA<FileSystemException>()));
    adapter.fail = false;
    final bound = note.isInBox;
    Object? error;
    try {
      await box.add(note);
    } catch (e) {
      error = e;
    }
    await hive.close();
    expect((bound, error), (false, null));
  });
}
