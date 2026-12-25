// HiveAesCipher ignores the input offset of encrypt and the output offset of
// decrypt, which HiveCipher asks every cipher to honour.
@Tags(['finding'])
library;

import 'dart:typed_data';

import 'package:hive_ce/hive_ce.dart';
import 'package:test/test.dart';

void main() {
  final cipher = HiveAesCipher(List.filled(32, 1));

  test('encrypt starts at inpOff', () {
    final out = Uint8List(64), back = Uint8List(64);
    final n = cipher.encrypt(Uint8List.fromList([1, 2, 3, 4]), 2, 2, out, 0);
    final m = cipher.decrypt(out, 0, n, back, 0);
    expect(back.sublist(0, m), [3, 4]);
  });

  test('decrypt writes at outOff', () {
    final out = Uint8List(64), back = Uint8List(64);
    final n = cipher.encrypt(Uint8List.fromList([1, 2]), 0, 2, out, 0);
    final m = cipher.decrypt(out, 0, n, back, 8);
    expect(back.sublist(8, 8 + m), [1, 2]);
  });
}
