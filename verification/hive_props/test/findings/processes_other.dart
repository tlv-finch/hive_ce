/// A second process holding box `b`, told what to do line by line.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:hive_ce/hive_ce.dart';
import 'package:hive_ce/src/util/logger.dart';

class Other {
  Other._(this.process) {
    _lines = StreamIterator(process.stdout
        .transform(utf8.decoder)
        .transform(const LineSplitter())
        .where((l) => l.startsWith('@')));
  }
  final Process process;
  late final StreamIterator<String> _lines;

  static Future<Other> start(String dir) async {
    final config = (await _packageConfig());
    final here = File('test/findings/processes_other.dart').absolute.path;
    return Other._(await Process.start(
        Platform.resolvedExecutable, ['--packages=$config', here, dir]));
  }

  static Future<String> _packageConfig() async =>
      File('.dart_tool/package_config.json').absolute.path;

  void send(String command) => process.stdin.writeln(command);

  /// Null when it succeeded, else the error.
  Future<String?> reply() async {
    if (!await _lines.moveNext()) throw StateError('the other process died');
    final line = _lines.current.substring(1);
    return line == 'ok' ? null : line;
  }

  Future<String?> call(String command) {
    send(command);
    return reply();
  }

  Future<void> kill() async {
    process.kill(ProcessSignal.sigkill);
    await process.exitCode;
  }
}

/// open | put KEY JSON | fill N SIZE | compact | flush | close
Future<void> main(List<String> args) async {
  Logger.level = LoggerLevel.error;
  Hive.init(args.single);
  late Box<dynamic> box;
  await for (final line
      in stdin.transform(utf8.decoder).transform(const LineSplitter())) {
    final c = line.split(' ');
    try {
      switch (c[0]) {
        case 'open':
          box = await Hive.openBox<dynamic>('b',
              compactionStrategy: (_, __) => false);
        case 'put':
          await box.put(c[1], jsonDecode(c[2]));
        case 'fill':
          await box.putAll({
            for (var i = 0; i < int.parse(c[1]); i++)
              'k$i': 'x' * int.parse(c[2]),
          });
        case 'compact':
          await box.compact();
        case 'flush':
          await box.flush();
        case 'close':
          await box.close();
      }
      stdout.writeln('@ok');
    } catch (e) {
      stdout.writeln('@${'$e'.split('\n').first}');
    }
  }
}
