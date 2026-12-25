import 'package:hive_ce/src/registry/type_adapter.dart';

/// TypeRegistries contain the [TypeAdapter]s associated with a typeId.
///
/// TypeIds have to be unique and must not change.
abstract class TypeRegistry {
  /// Register a [TypeAdapter] to announce it to Hive.
  ///
  /// Tries to register [adapter] to registry. If another adapter with same
  /// typeId had been already registered an exception will thrown or the adapter
  /// will be overridden if [override] set to `true`. Please note that internal
  /// adapters are registered and maintained by hive itself. Use [internal]
  /// parameter only if you want to override an existing adapter implementation.
  void registerAdapter<T>(
    TypeAdapter<T> adapter, {
    bool internal = false,
    bool override = false,
  });

  /// Returns true if a [TypeAdapter] is registered
  bool isAdapterRegistered(int typeId);

  /// Read values with this [typeId] as null instead of failing because there is
  /// no adapter for them
  ///
  /// This only works for values that are stored directly in a box. The size of an
  /// object is not stored, so if one is ignored inside of a list, a map or
  /// another object, everything after it is misread. Keep the adapter
  /// registered for a type that was stored that way.
  ///
  /// If [T] is given, writing a [T] that has no adapter stores null.
  void ignoreTypeId<T>(int typeId);
}
