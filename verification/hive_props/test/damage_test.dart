// D5: what one damaged record may take with it.
import 'dart:io';
import 'dart:typed_data';

import 'package:hegel/test.dart';
import 'package:hive_props/harness.dart';
import 'package:hive_props/values.dart';
import 'package:test/test.dart' hide same;

void main() {
  hegelTest('D5 damage in one record loses no other record', (tc) async {
    final config = tc.draw(BoxConfig.any(), name: 'config');
    final dir = Directory.systemTemp.createTempSync('damage_');
    final file = File('${dir.path}/b.hive');
    try {
      final log = <FrameChange>[];
      final ends = <int>[];
      final (hive, box) = await openBox(dir.path, config);
      try {
        final steps = tc.draw(integers(min: 2, max: 10), name: 'steps');
        for (var i = 0; i < steps; i++) {
          final present = box.keys.toList().cast<Object>();
          if (present.isNotEmpty && tc.draw(booleans(), name: 'delete')) {
            final key = tc.draw(sampledFrom(present), name: 'key');
            await box.delete(key);
            log.add((key, null));
          } else {
            final key = tc.draw(smallKeys(), name: 'key');
            final value = tc.draw(values(), name: 'value');
            await box.put(key, value);
            log.add((key, (value,)));
          }
          ends.add(file.lengthSync());
        }
      } finally {
        await hive.close();
      }

      final hit = tc.draw(integers(min: 0, max: ends.length - 1), name: 'hit');
      final start = hit == 0 ? 0 : ends[hit - 1];
      final length = ends[hit] - start;
      final bytes = file.readAsBytesSync();
      final record = Uint8List.sublistView(bytes, start, ends[hit]);
      final from = tc.draw(integers(min: 0, max: length - 1), name: 'from');
      final List<int> damaged;
      switch (tc.draw(sampledFrom(['scramble', 'zero', 'torn']), name: 'how')) {
        case 'scramble':
          final masks = tc.draw(
              lists(integers(min: 1, max: 255), minSize: 1, maxSize: 20),
              name: 'masks');
          damaged = [...record];
          for (var i = 0; i < masks.length && from + i < length; i++) {
            damaged[from + i] ^= masks[i];
          }
        case 'zero':
          damaged = [...record.take(from), ...Uint8List(length - from)];
        default: // a write that failed half way, with others after it
          damaged = [...record.take(from)];
      }
      file.writeAsBytesSync([
        ...bytes.take(start),
        ...damaged,
        ...bytes.skip(ends[hit]),
      ]);

      // The checksum can end in zeros.
      if (same(damaged, record)) return;
      final model = <Object, Object?>{};
      for (final (i, (key, write)) in log.indexed) {
        if (i == hit) continue;
        write == null ? model.remove(key) : model[key] = write.$1;
      }

      // The second time the damage is gone, so recovery is not needed.
      for (final crashRecovery in [true, false]) {
        final (hive, box) =
            await openBox(dir.path, config, crashRecovery: crashRecovery);
        try {
          expect(await boxDifference(box, model), isNull);
          await box.put('new', crashRecovery);
          model['new'] = crashRecovery;
        } finally {
          await hive.close();
        }
      }
    } finally {
      dir.deleteSync(recursive: true);
    }
  });
}
