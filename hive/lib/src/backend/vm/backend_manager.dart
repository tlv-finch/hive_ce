import 'dart:async';
import 'dart:io';

import 'package:hive_ce/hive_ce.dart';
import 'package:hive_ce/src/backend/storage_backend.dart';
import 'package:hive_ce/src/backend/vm/storage_backend_vm.dart';
import 'package:hive_ce/src/util/logger.dart';
import 'package:meta/meta.dart';

/// Not part of public API
class BackendManager implements BackendManagerInterface {
  final _delimiter = Platform.isWindows ? '\\' : '/';

  /// TODO: Document this!
  static BackendManager select([
    HiveStorageBackendPreference? backendPreference,
  ]) =>
      BackendManager();

  /// Whether boxes with the same name are the same at both paths
  static bool isSamePath(String? a, String? b) {
    if (a == null || b == null) return a == b;
    String normalize(String path) => path.replaceAll(RegExp(r'[/\\]+$'), '');
    return normalize(a) == normalize(b) || FileSystemEntity.identicalSync(a, b);
  }

  @override
  Future<StorageBackend> open(
    String name,
    String? path,
    bool crashRecovery,
    HiveCipher? cipher,
    int? keyCrc,
    String? collection,
  ) async {
    if (path == null) {
      throw HiveError('You need to initialize Hive or '
          'provide a path to store the box.');
    }

    if (path.endsWith(_delimiter)) path = path.substring(0, path.length - 1);

    if (collection != null) {
      path = path + collection;
    }

    if (name.contains('\u0000')) {
      throw HiveError('Box names must not contain a NUL character.');
    }

    final filePath = '$path$_delimiter$name';
    // The name can contain a delimiter
    final dir = Directory(
      filePath.substring(0, filePath.lastIndexOf(_delimiter)),
    );

    if (!await dir.exists()) {
      await dir.create(recursive: true);
    }

    final directory = path;
    return StorageBackendVm(
      File('$filePath.hive'),
      File('$filePath.lock'),
      crashRecovery,
      cipher,
      keyCrc,
      // Only touch the files once the box is locked
      prepare: () => findHiveFileAndCleanUp(name, directory),
    );
  }

  /// Not part of public API
  @visibleForTesting
  Future<File> findHiveFileAndCleanUp(String name, String path) async {
    final hiveFile = File('$path$_delimiter$name.hive');
    final compactedFile = File('$path$_delimiter$name.hivec');

    if (await hiveFile.exists()) {
      if (await compactedFile.exists()) {
        await compactedFile.delete();
      }
      return hiveFile;
    } else if (await compactedFile.exists()) {
      Logger.i('Restoring compacted file.');
      return await compactedFile.rename(hiveFile.path);
    } else {
      await hiveFile.create();
      return hiveFile;
    }
  }

  @override
  Future<void> deleteBox(String name, String? path, String? collection) async {
    ArgumentError.checkNotNull(path, 'path');

    if (path!.endsWith(_delimiter)) path = path.substring(0, path.length - 1);

    if (collection != null) {
      path = path + collection;
    }

    await deleteBoxFiles(
      File('$path$_delimiter$name.hive'),
      File('$path$_delimiter$name.lock'),
    );
  }

  @override
  Future<bool> boxExists(String name, String? path, String? collection) async {
    ArgumentError.checkNotNull(path, 'path');

    if (path!.endsWith(_delimiter)) path = path.substring(0, path.length - 1);

    if (collection != null) {
      path = path + collection;
    }

    return await File('$path$_delimiter$name.hive').exists() ||
        await File('$path$_delimiter$name.hivec').exists();
  }
}
