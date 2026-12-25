// C4. write() (binary_writer_impl.dart:329, :332) tests `is List`, `is Set` and
// `is Map` before it looks for an adapter, so an adapter registered for a class
// that implements one of them is never used to write.
@Tags(['finding'])
library;

import 'dart:collection';
import 'dart:io';

import 'package:hive_ce/hive_ce.dart';
import 'package:hive_ce/src/hive_impl.dart';
import 'package:test/test.dart';

class Playlist extends ListBase<String> {
  Playlist(this.title, this.songs);
  final String title;
  final List<String> songs;
  @override
  int get length => songs.length;
  @override
  set length(int n) => songs.length = n;
  @override
  String operator [](int i) => songs[i];
  @override
  void operator []=(int i, String s) => songs[i] = s;
}

class PlaylistAdapter extends TypeAdapter<Playlist> {
  @override
  final typeId = 1;
  @override
  Playlist read(BinaryReader reader) =>
      Playlist(reader.readString(), reader.readStringList());
  @override
  void write(BinaryWriter writer, Playlist obj) => writer
    ..writeString(obj.title)
    ..writeStringList(obj.songs);
}

void main() {
  test('a List subclass with an adapter reads back as itself', () async {
    final dir = Directory.systemTemp.createTempSync('codec_list');
    addTearDown(() => dir.deleteSync(recursive: true));
    HiveImpl start() => HiveImpl()
      ..init(dir.path)
      ..registerAdapter(PlaylistAdapter());
    var hive = start();
    await (await hive.openBox<dynamic>('b')).put('k', Playlist('run', ['a']));
    await hive.close();
    hive = start();
    final got = (await hive.openBox<dynamic>('b')).get('k');
    await hive.close();
    expect(got, isA<Playlist>().having((p) => p.title, 'title', 'run'));
  });
}
