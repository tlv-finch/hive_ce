import 'package:meta/meta_meta.dart';
import 'package:meta/meta.dart';

/// Annotate all fields you want to persist with [HiveField].
@Target({
  TargetKind.field,
  TargetKind.getter,
  TargetKind.setter,
  TargetKind.enumValue,
  TargetKind.parameter,
})
@immutable
class HiveField {
  /// The index of this field.
  final int index;

  /// The default value of this field for class hive types.
  ///
  /// This value takes precedence over constructor parameter default values.
  ///
  /// It is also used if `null` was stored, even if the field is nullable. Do not
  /// set a default value, here or in the constructor, for a field where `null`
  /// has a meaning of its own.
  ///
  /// An enum value that the running code does not know, for example because a
  /// newer version of the app stored it, is read as the default value. Without
  /// one it is read as the first value of the enum. Storing it again replaces
  /// the original value, so it is best to have a value like `unknown`.
  ///
  /// In enum hive types set `true` to use this enum value as default value
  /// instead of null in null-safety.
  ///
  /// ```dart
  /// @HiveType(typeId: 1)
  /// enum MyEnum {
  ///   @HiveField(0)
  ///   apple,
  ///
  ///   @HiveField(1, defaultValue: true)
  ///   pear
  /// }
  /// ```
  final dynamic defaultValue;

  /// TODO: Document this!
  const HiveField(this.index, {this.defaultValue});
}
