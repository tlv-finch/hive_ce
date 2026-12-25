import 'dart:async';
import 'dart:js_interop';

import 'package:hive_ce/hive_ce.dart';
import 'package:hive_ce/src/util/logger.dart';
import 'package:meta/meta.dart';
import 'package:web/web.dart';

/// How long a database may stay blocked by other connections, such as another
/// tab running an older version of Hive, before the caller gets an error
@visibleForTesting
const blockedTimeout = Duration(seconds: 5);

/// TODO: Document this!
extension IDBRequestExtension on IDBRequest {
  /// TODO: Document this!
  Future<T> asFuture<T extends JSAny?>() {
    final completer = Completer<T>();
    onsuccess = (Event e) {
      completer.complete(result as T);
    }.toJS;
    onerror = (Event e) {
      completer.completeError(
        error ?? StateError('IDBRequest failed without an error'),
      );
    }.toJS;
    return completer.future;
  }
}

/// Extensions for [IDBOpenDBRequest]
extension IDBOpenDBRequestExtension on IDBOpenDBRequest {
  /// Like [asFuture], but completes with an error if other connections to
  /// [databaseName] block this request for [blockedTimeout].
  Future<T> whenUnblocked<T extends JSAny?>(String databaseName) {
    final completer = Completer<T>();
    var timer = Timer(blockedTimeout, () {
      Logger.w(
        'WARNING: Still waiting for the database $databaseName. Another tab may'
        ' be changing or deleting it.',
      );
    });
    onblocked = (Event e) {
      Logger.w(
        'WARNING: The database $databaseName is open elsewhere, probably in'
        ' another tab. Waiting for that connection to close.',
      );
      timer.cancel();
      timer = Timer(blockedTimeout, () {
        completer.completeError(
          HiveError(
            'The database $databaseName is still open elsewhere, probably in'
            ' another tab. The browser finishes this change or deletion once'
            ' that tab is closed.',
          ),
        );
      });
    }.toJS;
    onsuccess = (Event e) {
      timer.cancel();
      if (completer.isCompleted) {
        // Nobody is waiting for this connection anymore
        if (result.isA<IDBDatabase>()) (result as IDBDatabase).close();
        return;
      }
      completer.complete(result as T);
    }.toJS;
    onerror = (Event e) {
      timer.cancel();
      if (completer.isCompleted) return;
      completer.completeError(
        error ?? StateError('IDBOpenDBRequest failed without an error'),
      );
    }.toJS;
    return completer.future;
  }
}

/// TODO: Document this!
extension IDBObjectStoreExtension on IDBObjectStore {
  /// TODO: Document this!
  Stream<IDBCursorWithValue> iterate() {
    final controller = StreamController<IDBCursorWithValue>();
    final request = openCursor();
    request.onsuccess = (Event e) {
      final cursor = (e.target as IDBRequest).result as IDBCursorWithValue?;
      if (cursor == null) {
        controller.close();
        return;
      }
      controller.add(cursor);
      cursor.continue_();
    }.toJS;
    request.onerror = (Event e) {
      controller.addError(
        request.error ?? StateError('IDBRequest failed without an error'),
      );
    }.toJS;
    return controller.stream;
  }
}

/// Extensions for [IDBTransaction]
extension IDBTransactionExtension on IDBTransaction {
  /// Returns a [Future] that completes when this transaction completes, or
  /// completes with an error if the transaction aborts.
  Future<void> asFuture() {
    final completer = Completer<void>();
    oncomplete = (Event e) {
      completer.complete();
    }.toJS;
    onabort = (Event e) {
      completer.completeError(
        error ?? StateError('IDBTransaction aborted without an error'),
      );
    }.toJS;
    return completer.future;
  }

  /// Executes [action] synchronously within this transaction, aborting the
  /// transaction if [action] throws, and awaits transaction completion.
  Future<void> run(void Function() action) async {
    try {
      action();
    } catch (_) {
      try {
        abort();
      } catch (_) {
        // Keep the original error if aborting fails.
      }
      rethrow;
    }
    await asFuture();
  }
}
