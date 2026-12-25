import 'dart:typed_data';

import 'package:hive_ce/hive_ce.dart';
import 'package:test/test.dart';

void main() {
  group('HiveAesCipher', () {
    test('uses the offsets', () {
      final cipher = HiveAesCipher(List.filled(32, 1));
      final input = Uint8List.fromList(List.generate(50, (i) => i));
      final encrypted = Uint8List(100);
      final decrypted = Uint8List(100);

      final length = cipher.encrypt(input, 5, 40, encrypted, 3);
      expect(encrypted.sublist(0, 3), [0, 0, 0]);

      final outLength = cipher.decrypt(encrypted, 3, length, decrypted, 7);
      expect(outLength, 40);
      expect(decrypted.sublist(0, 7), List.filled(7, 0));
      expect(decrypted.sublist(7, 47), input.sublist(5, 45));
    });
  });
}
