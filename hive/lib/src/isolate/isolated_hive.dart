import 'dart:typed_data';

import 'package:hive_ce/hive_ce.dart';
import 'package:meta/meta.dart';

/// Interface for [IsolatedHive]
abstract class IsolatedHiveInterface implements TypeRegistry {
  /// Initialize the isolated Hive instance
  ///
  /// If accessing Hive in multiple isolates, an [isolateNameSever] MUST be
  /// passed to avoid box corruption
  ///
  /// Boxes opened by this isolate without an explicit path are stored in
  /// [path], whatever other isolates pass. All isolates share the open boxes by
  /// name though: a box that is already open is returned from where it is.
  ///
  /// Throws a [HiveError] if the registered Hive isolate does not respond for a
  /// minute. In debug mode, a new one is started after two seconds instead,
  /// since a hot restart can leave the old one registered.
  Future<void> init(
    String? path, {
    IsolateNameServer? isolateNameServer,
  });

  /// Open a box in the isolate
  ///
  /// Throws a [HiveError] if another isolate has the box open with another
  /// [encryptionCipher] or none, and if none of the values in the box were
  /// written with the given [encryptionCipher].
  Future<IsolatedBox<E>> openBox<E>(
    String name, {
    HiveCipher? encryptionCipher,
    KeyComparator? keyComparator,
    CompactionStrategy? compactionStrategy,
    bool crashRecovery = true,
    String? path,
    Uint8List? bytes,
    String? collection,
  });

  /// Open a lazy box in the isolate
  Future<IsolatedLazyBox<E>> openLazyBox<E>(
    String name, {
    HiveCipher? encryptionCipher,
    KeyComparator? keyComparator,
    CompactionStrategy? compactionStrategy,
    bool crashRecovery = true,
    String? path,
    String? collection,
  });

  /// Get an object to communicate with the isolated box
  IsolatedBox<E> box<E>(String name);

  /// Get an object to communicate with the isolated box
  IsolatedLazyBox<E> lazyBox<E>(String name);

  /// Check if a box is open in the isolate
  bool isBoxOpen(String name);

  /// Close all boxes this isolate has open
  ///
  /// Boxes that other isolates have open stay open for them. The Hive isolate
  /// is shut down if [init] was called without an [IsolateNameServer].
  /// Otherwise it keeps running, since other isolates may be using it.
  Future<void> close();

  /// Delete a box from the disk
  ///
  /// If the box is open it is closed in all isolates
  Future<void> deleteBoxFromDisk(String name, {String? path});

  /// Delete all boxes this isolate has open from the disk
  ///
  /// The boxes are closed in all isolates
  Future<void> deleteFromDisk();

  /// Check if a box exists in the isolate
  Future<bool> boxExists(String name, {String? path});

  /// Reset the adapters in the isolate
  @visibleForTesting
  void resetAdapters();
}
