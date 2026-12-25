/// Converts a [value] read from IndexedDB, whose lists and maps have lost their
/// type arguments, to [V]. Throws a [TypeError] if that is not possible.
V castStoredValue<V>(Object? value) {
  if (value is V) return value;
  if (value is num || value is List || value is Map) {
    for (final type in _types) {
      if (type.isSubtypeOf<V>()) return type.cast(value) as V;
    }
  }
  return value as V;
}

/// The types which values are converted to, wider ones first: a `List<int>` is
/// also a `List<num>`, but not every `List<num>` is a `List<int>`
final _types = () {
  final scalars = <_StoredType<Object?>>[
    const _StoredType<Object?>(_castScalar),
    const _StoredType<Object>(_castScalar),
    const _StoredType<num?>(_castScalar),
    const _StoredType<num>(_castScalar),
    const _StoredType<int?>(_castInt),
    const _StoredType<int>(_castInt),
    const _StoredType<double?>(_castDouble),
    const _StoredType<double>(_castDouble),
    const _StoredType<String?>(_castScalar),
    const _StoredType<String>(_castScalar),
    const _StoredType<bool?>(_castScalar),
    const _StoredType<bool>(_castScalar),
  ];
  final types = [...scalars];
  var inner = scalars;
  for (var depth = 0; depth < 3; depth++) {
    inner = [
      for (final type in inner) ...[type.list, type.map],
    ];
    types.addAll(inner);
  }
  return types;
}();

T _castScalar<T>(Object? value) => value as T;

// WASM reads all numbers as double
T _castInt<T>(Object? value) =>
    (value is double && value == value.truncateToDouble()
        ? value.toInt()
        : value) as T;

T _castDouble<T>(Object? value) =>
    (value is int ? value.toDouble() : value) as T;

class _StoredType<T> {
  final T Function(Object? value) cast;

  const _StoredType(this.cast);

  bool isSubtypeOf<V>() => <T>[] is List<V>;

  _StoredType<List<T>> get list => _StoredType(
        (value) => [for (final element in value as List) cast(element)],
      );

  _StoredType<Map<String, T>> get map => _StoredType(
        (value) => {
          for (final entry in (value as Map).entries)
            entry.key as String: cast(entry.value),
        },
      );
}
