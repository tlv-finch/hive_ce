import 'package:hive_ce/src/util/debug_utils.dart';

const _allowedIterableTypes = {
  '<int>',
  '<double>',
  '<bool>',
  '<String>',
  '<dynamic>',
};

/// Check if E is a typed map or iterable
void typedMapOrIterableCheck<E>() {
  if (!kDebugMode) return;

  final type = E.toString();
  if (type.startsWith('Map<') && type != 'Map<dynamic, dynamic>') {
    throw AssertionError(
      'Cannot open a box of type $type. It is not possible to read typed Maps. Use Map.cast<RK, RV>() after reading.',
    );
  } else if ({'Iterable<', 'List<', 'Set<'}.any(type.startsWith) &&
      !_allowedIterableTypes.any(type.endsWith)) {
    throw AssertionError(
      'Cannot open a box of type $type. It is not possible to read Iterables of custom types. Use Iterable.cast<R>() after reading.',
    );
  }
}

/// Returns [value] as an [E] if it is a collection that was read with another
/// type, otherwise returns it unchanged
///
/// The binary format can't express the type of a `Set<bool>`. An empty list that
/// was created with `const []` is stored as a `List<int>`, whatever its type.
Object? restoreCollectionType<E>(Object? value) {
  if (value is E) return value;
  if (value is List && value.isEmpty) {
    for (final list in [<int>[], <double>[], <bool>[], <String>[]]) {
      if (list is E) return list;
    }
  } else if (value is Set) {
    if (value.isEmpty) {
      for (final set in [<int>{}, <double>{}, <bool>{}, <String>{}]) {
        if (set is E) return set;
      }
    } else if (<bool>{} is E && value.every((e) => e is bool)) {
      return <bool>{...value.cast<bool>()};
    }
  }
  return value;
}
