import 'dart:io';

import 'package:drift/native.dart';
import 'package:flutter/foundation.dart' show visibleForTesting;
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:sqlite3/sqlite3.dart' as sqlite;

import '../security/platform_security_service.dart';
import 'app_database.dart';
import 'secure_storage_service.dart';

/// Opens the encrypted cache database, keyed from the keystore's cache key.
/// [baseDirectory] stands in for the app's support and documents
/// directories in tests.
Future<AppDatabase> createAppDatabase({
  required SecureStorageService secureStorage,
  required PlatformSecurityService platformSecurityService,
  @visibleForTesting Directory? baseDirectory,
}) async {
  final appSupportDirectory = baseDirectory ?? await getApplicationSupportDirectory();
  final databaseDirectory = Directory(
    p.join(appSupportDirectory.path, '.veil', 'cache'),
  );
  await databaseDirectory.create(recursive: true);
  await platformSecurityService.excludePathFromBackup(databaseDirectory.path);
  final databasePath = p.join(databaseDirectory.path, 'veil_cache_v3.sqlite');
  final databaseFile = File(databasePath);
  final databaseKeyHex = await secureStorage.readOrCreateDatabaseKeyHex();
  final legacyPlaintextPath = (await _legacyPlaintextDatabaseFile(baseDirectory)).path;

  return AppDatabase(
    NativeDatabase.createInBackground(
      databaseFile,
      isolateSetup: () async {
        await _migrateLegacyPlaintextDatabase(
          legacyPlaintextPath: legacyPlaintextPath,
          encryptedDatabasePath: databasePath,
          key: databaseKeyHex,
        );
        replaceUnreadableDatabase(databasePath, databaseKeyHex);
      },
      setup: (database) {
        _applyCipherKey(database, databaseKeyHex);
        database.select('SELECT count(*) FROM sqlite_master;');
        database.execute('PRAGMA journal_mode = WAL;');
        database.execute('PRAGMA secure_delete = ON;');
        database.execute('PRAGMA foreign_keys = ON;');
        database.execute('PRAGMA temp_store = MEMORY;');
        database.execute('PRAGMA trusted_schema = OFF;');
      },
    ),
  );
}

Future<File> _legacyPlaintextDatabaseFile(Directory? baseDirectory) async {
  final documentsDirectory = baseDirectory ?? await getApplicationDocumentsDirectory();
  return File(p.join(documentsDirectory.path, 'veil_cache_v2.sqlite'));
}

Future<void> _migrateLegacyPlaintextDatabase({
  required String legacyPlaintextPath,
  required String encryptedDatabasePath,
  required String key,
}) async {
  final legacyPlaintextFile = File(legacyPlaintextPath);
  final encryptedDatabaseFile = File(encryptedDatabasePath);
  if (!await legacyPlaintextFile.exists() ||
      await encryptedDatabaseFile.exists()) {
    return;
  }

  final workingCopy = File('${encryptedDatabaseFile.path}.tmp');
  if (await workingCopy.exists()) {
    await workingCopy.delete();
  }
  await legacyPlaintextFile.copy(workingCopy.path);

  final database = sqlite.sqlite3.open(workingCopy.path);
  try {
    _rekeyDatabase(database, key);
    database.execute('VACUUM;');
  } finally {
    database.close();
  }

  await workingCopy.rename(encryptedDatabaseFile.path);
  await legacyPlaintextFile.delete();
}

const _sqliteNotADatabase = 26;

/// Deletes the database at [path], with its journal files, when [key]
/// cannot read it, so that a fresh one is created in its place. Such a file
/// is encrypted under a key the keystore no longer holds: a wipe (sign-out,
/// account deletion, a move to another phone) deleted that key, and the app
/// stopped before the emptied file was re-encrypted under the new one
/// (DriftConversationCacheService.clearAll). Nothing in it can be read
/// again. Any other failure is left for the open to report.
@visibleForTesting
void replaceUnreadableDatabase(String path, String key) {
  if (!File(path).existsSync()) return;
  var unreadable = false;
  final database = sqlite.sqlite3.open(path);
  try {
    _applyCipherKey(database, key);
    database.select('SELECT count(*) FROM sqlite_master;');
  } on sqlite.SqliteException catch (error) {
    unreadable = error.resultCode == _sqliteNotADatabase;
  } finally {
    database.close();
  }
  if (!unreadable) return;
  for (final suffix in const ['', '-wal', '-shm', '-journal']) {
    final file = File('$path$suffix');
    if (file.existsSync()) file.deleteSync();
  }
}

void _applyCipherKey(sqlite.Database database, String key) {
  database.execute("PRAGMA key = '${_escapeSqlLiteral(key)}';");
}

void _rekeyDatabase(sqlite.Database database, String key) {
  database.execute("PRAGMA rekey = '${_escapeSqlLiteral(key)}';");
}

String _escapeSqlLiteral(String value) => value.replaceAll("'", "''");
