import 'dart:async';
import 'package:hive_ce/hive_ce.dart';
import 'package:hive_ce/src/backend/js/native/database.dart';
import 'package:hive_ce/src/backend/js/native/storage_backend_js.dart';
import 'package:hive_ce/src/backend/storage_backend.dart';
import 'package:hive_ce/src/util/logger.dart';
import 'package:web/web.dart';

/// Opens IndexedDB databases
class BackendManager implements BackendManagerInterface {
  /// TODO: Document this!
  IDBFactory? get indexedDB => window.self.indexedDB;

  @override
  Future<StorageBackend> open(
    String name,
    String? path,
    bool crashRecovery,
    HiveCipher? cipher,
    int? keyCrc,
    String? collection,
  ) async {
    // compatibility for old store format
    final databaseName = collection ?? name;
    final objectStoreName = collection == null ? 'box' : name;

    final db = await openDatabase(
      databaseName,
      {objectStoreName},
      cipher: cipher,
    );

    Logger.i('Got object store $objectStoreName in database $databaseName.');

    return StorageBackendJs(db, cipher, objectStoreName);
  }

  @override
  Future<void> deleteBox(String name, String? path, String? collection) async {
    Logger.d('Delete $name // $collection from disk');

    // compatibility for old store format
    final databaseName = collection ?? name;
    final objectStoreName = collection == null ? 'box' : name;

    // directly deleting the entire DB if a non-collection Box
    if (collection == null) {
      await deleteDatabase(databaseName);
    } else {
      await deleteObjectStore(databaseName, objectStoreName);
    }
  }

  @override
  Future<bool> boxExists(String name, String? path, String? collection) async {
    // compatibility for old store format
    final databaseName = collection ?? name;
    final objectStoreName = collection == null ? 'box' : name;
    try {
      final db = await openExistingDatabase(databaseName);
      if (db == null) return false;
      final exists = db.objectStoreNames.contains(objectStoreName);
      db.close();
      return exists;
    } catch (error) {
      return false;
    }
  }
}
