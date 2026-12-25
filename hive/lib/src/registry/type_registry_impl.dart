import 'dart:math' as math;
import 'dart:typed_data';

import 'package:hive_ce/hive_ce.dart';
import 'package:hive_ce/src/adapters/big_int_adapter.dart';
import 'package:hive_ce/src/adapters/date_time_adapter.dart';
import 'package:hive_ce/src/adapters/duration_adapter.dart';
import 'package:hive_ce/src/adapters/ignored_type_adapter.dart';
import 'package:hive_ce/src/util/logger.dart';
import 'package:meta/meta.dart';

/// Not part of public API
///
/// Needed to codegen the TypeRegistry mock
@visibleForTesting
@immutable
class ResolvedAdapter<T> {
  /// The [TypeAdapter] for type [T]
  final TypeAdapter adapter;

  /// The [adapter]'s [typeId]
  final int typeId;

  /// A wrapper for a [TypeAdapter] and its [typeId]
  const ResolvedAdapter(this.adapter, this.typeId);

  /// Checks if the given value's [runtimeType] is of type [T]
  bool matchesRuntimeType(dynamic value) => value.runtimeType == T;

  /// Checks if the given value is of type [T]
  bool matchesType(dynamic value) => value is T;

  /// Checks if the given type is of type [T]
  bool isForType<U>() => T == U;

  /// Checks if every [T] is also of [other]'s type
  bool isSubtypeOf(ResolvedAdapter other) => other._isListOfType(<T>[]);

  bool _isListOfType(List list) => list is List<T>;

  /// If [T] is a class that is a [List], [Set] or [Map], but not one of the
  /// types that Hive stores by itself
  bool get isForCollection =>
      (<T>[] is List<Iterable?> || <T>[] is List<Map?>) &&
      <Never>[] is! T &&
      <Never>{} is! T &&
      <Never, Never>{} is! T &&
      Uint8List(0) is! T;

  /// If this is an ignored type ID without a type, which must not be used to
  /// write anything
  bool get isUntypedIgnore =>
      adapter is IgnoredTypeAdapter && matchesType(const Object());
}

class _NullTypeRegistry implements TypeRegistryImpl {
  const _NullTypeRegistry();

  @override
  Never get _typeAdapters => throw UnimplementedError();

  @override
  Never findAdapterForTypeId(int typeId) => throw UnimplementedError();

  @override
  Never findAdapterForValue(value) => throw UnimplementedError();

  @override
  Null findAdapterForCollection(value) => null;

  @override
  Never get _collectionAdapters => throw UnimplementedError();

  @override
  Never _findMostSpecificAdapter(value, adapters) => throw UnimplementedError();

  @override
  ResolvedAdapter? findAdapterForType<T>() => throw UnimplementedError();

  @override
  Never ignoreTypeId<T>(int typeId) => throw UnimplementedError();

  @override
  Never isAdapterRegistered(int typeId, {bool internal = false}) =>
      throw UnimplementedError();

  @override
  Never registerAdapter<T>(
    TypeAdapter<T> adapter, {
    bool internal = false,
    bool override = false,
  }) =>
      throw UnimplementedError();

  @override
  Never resetAdapters() => throw UnimplementedError();
}

/// Not part of public API
class TypeRegistryImpl implements TypeRegistry {
  /// Not part of public API
  static const TypeRegistryImpl nullImpl = _NullTypeRegistry();

  /// Max type ID is 1 byte long
  @visibleForTesting
  static final maxTypeId = math.pow(2, 8).toInt() - 1;

  /// Max extended type ID is 2 bytes long
  @visibleForTesting
  static final maxExtendedTypeId = math.pow(2, 16).toInt() - 1;

  /// Number of type IDs reserved for internal use
  @visibleForTesting
  static const reservedTypeIds = 32;

  /// Number of extended type IDs reserved for internal use
  @visibleForTesting
  static const reservedExtendedTypeIds = 64;

  /// Max type ID for internal adapters
  @visibleForTesting
  static const maxInternalTypeId =
      reservedTypeIds + reservedExtendedTypeIds - 1;

  /// Max type ID for external adapters
  @visibleForTesting
  static final maxExternalTypeId = maxTypeId - reservedTypeIds;

  /// Max extended type ID for external adapters
  @visibleForTesting
  static final maxExtendedExternalTypeId =
      maxExtendedTypeId - maxInternalTypeId - 1;

  final _typeAdapters = <int, ResolvedAdapter>{};

  final _collectionAdapters = <ResolvedAdapter>[];

  /// Constructor
  TypeRegistryImpl() {
    _registerDefaultAdapters(this);
  }

  static void _registerDefaultAdapters(TypeRegistry registry) {
    registry.registerAdapter(DateTimeWithTimezoneAdapter(), internal: true);
    registry.registerAdapter(
      DateTimeAdapter<DateTimeWithoutTZ>(),
      internal: true,
    );
    registry.registerAdapter(BigIntAdapter(), internal: true);
    registry.registerAdapter(DurationAdapter(), internal: true);
  }

  /// Not part of public API
  ResolvedAdapter? findAdapterForValue(dynamic value) =>
      _findMostSpecificAdapter(value, _typeAdapters.values);

  /// Finds the adapter for a [List], [Set] or [Map]
  ///
  /// Returns null if Hive should store it as a plain collection.
  ///
  /// Not part of public API
  ResolvedAdapter? findAdapterForCollection(dynamic value) =>
      _collectionAdapters.isEmpty
          ? null
          : _findMostSpecificAdapter(value, _collectionAdapters);

  ResolvedAdapter? _findMostSpecificAdapter(
    dynamic value,
    Iterable<ResolvedAdapter> adapters,
  ) {
    ResolvedAdapter? match;
    for (final adapter in adapters) {
      if (adapter.matchesRuntimeType(value)) {
        return adapter;
      }
      if (adapter.matchesType(value) &&
          !adapter.isUntypedIgnore &&
          (match == null ||
              (adapter.isSubtypeOf(match) && !match.isSubtypeOf(adapter)))) {
        match = adapter;
      }
    }
    return match;
  }

  /// Not part of public API
  ResolvedAdapter? findAdapterForTypeId(int typeId) {
    return _typeAdapters[typeId];
  }

  /// Not part of public API
  ResolvedAdapter? findAdapterForType<T>() {
    for (final adapter in _typeAdapters.values) {
      if (adapter.isForType<T>()) {
        return adapter;
      }
    }
    return null;
  }

  @override
  void registerAdapter<T>(
    TypeAdapter<T> adapter, {
    bool internal = false,
    bool override = false,
  }) {
    if ((T == dynamic || T == Object) && adapter is! IgnoredTypeAdapter) {
      Logger.w(
        'Registering type adapters for dynamic type must be avoided, '
        'otherwise all the write requests to Hive will be handled by given '
        'adapter. Please explicitly provide adapter type on registerAdapter '
        'method to avoid this kind of issues. For example if you want to '
        'register MyTypeAdapter for MyType class you can call like this: '
        'registerAdapter<MyType>(MyTypeAdapter())',
      );
    }
    final typeId = calculateTypeId(adapter.typeId, internal: internal);
    if (!internal) {
      final oldAdapter = findAdapterForTypeId(typeId)?.adapter;
      if (oldAdapter != null) {
        if (override) {
          final oldAdapterType = oldAdapter.runtimeType;
          final newAdapterType = adapter.runtimeType;
          final typeId = adapter.typeId;
          Logger.d(
            'You are trying to override $oldAdapterType '
            'with $newAdapterType for typeId: $typeId. '
            'Please note that overriding adapters might '
            'cause weird errors. Try to avoid overriding adapters unless '
            'required.',
          );
        } else {
          throw HiveError('There is already a TypeAdapter for '
              'typeId ${typeId - reservedTypeIds}.');
        }
      }

      final existingResolvedAdapter = findAdapterForType<T>();
      final existingTypeAdapter = existingResolvedAdapter?.adapter;
      if (existingTypeAdapter != null) {
        final adapterTypeId = adapter.typeId;
        final existingAdapterTypeId = existingTypeAdapter.typeId;

        if (adapterTypeId != existingAdapterTypeId) {
          final adapterTypeString =
              '${adapter.runtimeType} (typeId $adapterTypeId)';
          final existingAdapterTypeString =
              '${existingTypeAdapter.runtimeType} (typeId $existingAdapterTypeId)';

          if (override) {
            _typeAdapters.remove(existingResolvedAdapter!.typeId);
            Logger.d(
              'Removed existing adapter $existingAdapterTypeString for type $T '
              'and replaced with $adapterTypeString.',
            );
          } else {
            Logger.w(
              'WARNING: You are trying to register $adapterTypeString for type '
              '$T but there is already a TypeAdapter for this type: '
              '$existingAdapterTypeString. Note that $adapterTypeString will '
              'have no effect as $existingAdapterTypeString takes precedence. If '
              'you want to override the existing adapter, set override: true.',
            );
          }
        }
      }
    }

    final resolved = ResolvedAdapter<T>(adapter, typeId);
    if (override && (findAdapterForType<T>()?.typeId ?? typeId) != typeId) {
      // Another adapter for this type is kept, because it may be needed to read
      // existing data. The first one is used for writing.
      final others = Map.of(_typeAdapters)..remove(typeId);
      _typeAdapters
        ..clear()
        ..[typeId] = resolved
        ..addAll(others);
    } else {
      _typeAdapters[typeId] = resolved;
    }
    _collectionAdapters
      ..clear()
      ..addAll(
        _typeAdapters.values.where(
          (e) => e.adapter is! IgnoredTypeAdapter && e.isForCollection,
        ),
      );
  }

  @override
  bool isAdapterRegistered(int typeId, {bool internal = false}) {
    typeId = calculateTypeId(typeId, internal: internal);
    return findAdapterForTypeId(typeId) != null;
  }

  /// TODO: Document this!
  void resetAdapters() {
    _typeAdapters.clear();
    _collectionAdapters.clear();
  }

  @override
  void ignoreTypeId<T>(int typeId) {
    registerAdapter(IgnoredTypeAdapter<T>(typeId));
  }

  /// Resolve the real type ID for the given [typeId]
  static int calculateTypeId(int typeId, {required bool internal}) {
    if (internal) {
      assert(typeId >= 0 && typeId <= maxInternalTypeId);

      if (typeId > reservedTypeIds - 1) {
        return typeId - reservedTypeIds + maxTypeId + 1;
      } else {
        return typeId;
      }
    } else {
      if (typeId < 0 || typeId > maxExtendedExternalTypeId) {
        throw HiveError('TypeId $typeId not allowed. Type ids must be in the '
            'range 0 <= typeId <= $maxExtendedExternalTypeId.');
      }

      if (typeId > maxTypeId - reservedTypeIds) {
        return typeId + reservedTypeIds + reservedExtendedTypeIds;
      } else {
        return typeId + reservedTypeIds;
      }
    }
  }

  /// If the given raw [typeId] is internal
  static bool isInternalTypeId(int typeId) {
    final isInternal = typeId >= 0 && typeId < reservedTypeIds;

    final firstExtendedInternalTypeId = maxTypeId + 1;
    final isExtendedInternal = typeId >= firstExtendedInternalTypeId &&
        typeId < firstExtendedInternalTypeId + reservedExtendedTypeIds;

    return isInternal || isExtendedInternal;
  }
}
