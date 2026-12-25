import 'dart:js_interop';

import 'package:hive_ce/hive_ce.dart';
import 'package:hive_ce/src/backend/js/native/encoded_value.dart';
import 'package:hive_ce/src/backend/js/native/utils.dart';
import 'package:hive_ce/src/util/logger.dart';
import 'package:web/web.dart';

/// Opens [databaseName] and creates the object stores it lacks.
///
/// Stores can only be added by raising the version of the database, which
/// Hive up to 2.19.3 cannot open. An existing database that has all of
/// [storeNames] is therefore opened as it is.
Future<IDBDatabase> openDatabase(
  String databaseName,
  Set<String> storeNames, {
  HiveCipher? cipher,
  bool autoIncrement = false,
}) async {
  int? version;
  while (true) {
    final request = version == null
        ? window.self.indexedDB.open(databaseName)
        : window.self.indexedDB.open(databaseName, version);
    request.onupgradeneeded = (IDBVersionChangeEvent e) {
      final db = (e.target as IDBOpenDBRequest).result as IDBDatabase;
      for (final storeName in storeNames) {
        if (db.objectStoreNames.contains(storeName)) continue;
        final store = autoIncrement
            ? db.createObjectStore(
                storeName,
                IDBObjectStoreParameters(autoIncrement: true),
              )
            : db.createObjectStore(storeName);
        if (cipher != null) markEncrypted(store, cipher);
      }
    }.toJS;

    final IDBDatabase db;
    try {
      db = await request.whenUnblocked<IDBDatabase>(databaseName);
    } catch (_) {
      if (version != null && request.error?.name == 'VersionError') {
        // Another connection raised the version in the meantime
        version = null;
        continue;
      }
      rethrow;
    }
    final existing = db.objectStoreNames;
    // External JS interop members cannot be torn off.
    // ignore: unnecessary_lambdas
    if (storeNames.every((name) => existing.contains(name))) return db;

    Logger.i('Creating missing object stores in database $databaseName...');
    version = db.version + 1;
    // The upgrade would wait for this connection
    db.close();
  }
}

/// Opens [databaseName], or returns null if there is no such database
Future<IDBDatabase?> openExistingDatabase(String databaseName) async {
  var missing = false;
  final request = window.self.indexedDB.open(databaseName);
  request.onupgradeneeded = (IDBVersionChangeEvent e) {
    missing = true;
    // Do not leave an empty database behind
    (e.target as IDBOpenDBRequest).transaction!.abort();
  }.toJS;
  try {
    return await request.whenUnblocked<IDBDatabase>(databaseName);
  } catch (_) {
    if (missing) return null;
    rethrow;
  }
}

/// Deletes [databaseName] and completes once it is gone
Future<void> deleteDatabase(String databaseName) => window.self.indexedDB
    .deleteDatabase(databaseName)
    .whenUnblocked<JSAny?>(databaseName);

/// Deletes everything in the object store [storeName], and the database if it
/// has no other stores.
///
/// A store that shares its database is emptied but stays, since dropping it
/// would raise the version of the database. See [openDatabase].
Future<void> deleteObjectStore(String databaseName, String storeName) async {
  final db = await openExistingDatabase(databaseName);
  if (db == null) return;

  final storeNames = db.objectStoreNames;
  final exists = storeNames.contains(storeName);
  try {
    if (exists && storeNames.length > 1) {
      final txn = db.transaction(storeName.toJS, 'readwrite');
      await txn.run(() => txn.objectStore(storeName).clear());
      return;
    }
  } finally {
    db.close();
  }
  if (exists || storeNames.length == 0) await deleteDatabase(databaseName);
}

/// A connection that closes when another one wants to change or delete the
/// database, since both would otherwise wait for it. It is opened again on the
/// next use, unless the database was deleted.
class DatabaseConnection {
  IDBDatabase _db;
  var _closed = false;
  var _lost = false;
  var _deleted = false;
  Future<void>? _reopening;

  /// Not part of public API
  DatabaseConnection(this._db) {
    _listen();
  }

  /// The database. Await [reopen] first if this connection [isLost].
  IDBDatabase get db => _db;

  /// Whether this connection was closed to make way for another one
  bool get isLost => _lost;

  void _listen() {
    final db = _db;
    db.onversionchange = (IDBVersionChangeEvent e) {
      // Transactions that already started still complete
      db.close();
      _lost = true;
      if (e.newVersion == null) _deleted = true;
    }.toJS;
  }

  /// Opens a lost connection again. Throws if the database is gone, so that no
  /// write to a deleted box is reported as done.
  Future<void> reopen() =>
      _reopening ??= _reopen().whenComplete(() => _reopening = null);

  Future<void> _reopen() async {
    final db =
        _deleted || _closed ? null : await openExistingDatabase(_db.name);
    if (_closed) {
      db?.close();
      throw HiveError('The database ${_db.name} has already been closed.');
    }
    if (db == null) {
      throw HiveError(
        'The database ${_db.name} was deleted, probably by another tab. Close'
        ' the box or collection and open it again to create a new one.',
      );
    }
    _db = db;
    _lost = false;
    _listen();
  }

  /// Not part of public API
  void close() {
    _closed = true;
    _db.close();
  }
}
