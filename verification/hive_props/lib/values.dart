/// Generators for Hive keys and values, and the equality the properties use.
library;

import 'dart:typed_data';

import 'package:hegel/hegel.dart';

/// The largest integer Hive's float64 encoding holds exactly.
const maxSafeInt = 9007199254740992;

/// Few enough keys that operations collide.
Generator<Object> smallKeys() => oneOf<Object>([
      integers(min: 0, max: 5),
      sampledFrom(['a', 'b', 'c', '']),
    ]);

/// Every key `Frame.assertKey` accepts.
Generator<Object> anyKeys() => oneOf<Object>([
      integers(min: 0, max: 0xFFFFFFFF),
      text(maxSize: 255).filter((s) => s.length <= 255 && wellFormed(s)),
    ]);

/// Whether [s] has no lone surrogate (UTF-8 cannot hold one).
bool wellFormed(String s) => !s.runes.any((r) => r >= 0xD800 && r <= 0xDFFF);

Generator<String> strings({int maxSize = 20}) =>
    text(maxSize: maxSize).filter(wellFormed);

Generator<int> safeInts() => integers(min: -maxSafeInt, max: maxSafeInt);

/// Values Hive stores natively, inside the range it documents as exact.
Generator<Object?> scalars() => oneOf<Object?>([
      just(null),
      booleans(),
      safeInts(),
      floats(),
      strings(),
    ]);

Generator<Object?> values({int depth = 2}) {
  if (depth == 0) return scalars();
  final inner = values(depth: depth - 1);
  return oneOf<Object?>([
    scalars(),
    binary(maxSize: 40).map(Uint8List.fromList),
    lists(safeInts(), maxSize: 5),
    lists(floats(), maxSize: 5),
    lists(booleans(), maxSize: 5),
    lists(strings(), maxSize: 5),
    lists(inner, maxSize: 4).map((l) => <Object?>[...l]),
    maps(strings(maxSize: 5), inner, maxSize: 4)
        .map((m) => <Object?, Object?>{...m}),
    lists(safeInts(), maxSize: 5).map((l) => l.toSet()),
    lists(strings(), maxSize: 5).map((l) => l.toSet()),
  ]);
}

/// Deep equality that tells int from double and -0.0 from 0.0, and holds for
/// NaN.
bool same(Object? a, Object? b) {
  if (a is double && b is double) {
    return a.isNaN ? b.isNaN : a == b && a.isNegative == b.isNegative;
  }
  if (a is int || b is int) return a is int && b is int && a == b;
  if (a is Uint8List != b is Uint8List) return false;
  if (a is List && b is List) return _sameSeq(a, b);
  if (a is Set && b is Set) return _sameSeq(a.toList(), b.toList());
  if (a is Map && b is Map) {
    return _sameSeq(a.keys.toList(), b.keys.toList()) &&
        _sameSeq(a.values.toList(), b.values.toList());
  }
  return a == b;
}

bool _sameSeq(List<Object?> a, List<Object?> b) {
  if (a.length != b.length) return false;
  for (var i = 0; i < a.length; i++) {
    if (!same(a[i], b[i])) return false;
  }
  return true;
}
