part of 'core.dart';

/// Renders a drawn value for a failure report, Dart-literal style where it
/// can: strings quoted, collections recursive.
String reprValue(Object? value) {
  if (value == null) return 'null';
  if (value is String) return jsonEncode(value);
  if (value is double) {
    if (value.isNaN) return 'double.nan';
    if (value.isInfinite) {
      return value > 0 ? 'double.infinity' : 'double.negativeInfinity';
    }
    return value.toString();
  }
  if (value is Uint8List) {
    return 'Uint8List.fromList(${reprValue(value.toList())})';
  }
  if (value is List) return '[${value.map(reprValue).join(', ')}]';
  if (value is Set) return '{${value.map(reprValue).join(', ')}}';
  if (value is Map) {
    return '{${value.entries.map((e) => '${reprValue(e.key)}: ${reprValue(e.value)}').join(', ')}}';
  }
  if (value is (Object?, Object?)) {
    return '(${reprValue(value.$1)}, ${reprValue(value.$2)})';
  }
  if (value is (Object?, Object?, Object?)) {
    return '(${reprValue(value.$1)}, ${reprValue(value.$2)}, ${reprValue(value.$3)})';
  }
  if (value is (Object?, Object?, Object?, Object?)) {
    return '(${reprValue(value.$1)}, ${reprValue(value.$2)}, ${reprValue(value.$3)}, ${reprValue(value.$4)})';
  }
  return value.toString();
}
