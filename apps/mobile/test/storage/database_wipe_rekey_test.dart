import 'dart:io';

import 'package:drift/drift.dart' show driftRuntimeOptions;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:sqlite3/sqlite3.dart' as sqlite;
import 'package:veil_mobile/src/app/app_state.dart';
import 'package:veil_mobile/src/core/crypto/crypto_engine.dart';
import 'package:veil_mobile/src/core/network/veil_api_client.dart';
import 'package:veil_mobile/src/core/storage/app_database.dart';
import 'package:veil_mobile/src/core/storage/cache_handle.dart';
import 'package:veil_mobile/src/core/storage/conversation_cache_service.dart';
import 'package:veil_mobile/src/core/storage/database_provider.dart';
import 'package:veil_mobile/src/core/storage/secure_storage_service.dart';
import 'package:veil_mobile/src/features/attachments/data/attachment_temp_file_store.dart';

import '../support/fake_platform_security.dart';
import '../support/memory_secure_store.dart';

// S1: the local database is encrypted under a key derived from the cache
// key, and every wipe (sign-out, account deletion, a move to another phone)
// deletes that key. The file must follow: re-encrypted under the new key at
// the wipe, or replaced when the next start cannot read it. Otherwise every
// later start on this install runs without a database, and the next
// account's history, outbox and read marks vanish at each restart.

class _NoAttachments implements AttachmentTempFileStore {
  @override
  Future<void> cleanupOrphanedFiles({
    Iterable<String> keepPaths = const <String>[],
    Duration maxAge = DefaultAttachmentTempFileStore.defaultMaxAge,
    int maxFileCount = DefaultAttachmentTempFileStore.defaultMaxFileCount,
  }) async {}

  @override
  Future<AttachmentTempBlob> createOpaqueBlob({
    required String filename,
    required int sizeBytes,
    String? existingPath,
  }) =>
      throw UnimplementedError();

  @override
  Future<void> deleteTempFile(String? path) async {}

  @override
  Future<void> purgeAll() async {}
}

PendingMessageRecord _pending(String id) => PendingMessageRecord(
      clientMessageId: id,
      conversationId: 'conv-1',
      senderDeviceId: 'dev-atlas',
      recipientUserId: 'user-selene',
      createdAt: DateTime.utc(2026, 4, 1, 12),
      envelope: CryptoEnvelope(
        version: 'veil-envelope-v2',
        conversationId: 'conv-1',
        senderDeviceId: 'dev-atlas',
        recipientUserId: 'user-selene',
        ciphertext: 'ct-$id',
        nonce: 'n-$id',
        messageKind: MessageKind.text,
      ),
    );

void main() {
  late Directory base;
  late MemorySecureStore keystore;
  final opened = <AppDatabase>[];

  setUp(() {
    driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;
    base = Directory.systemTemp.createTempSync('veil-db-');
    keystore = MemorySecureStore();
  });

  tearDown(() async {
    for (final database in opened) {
      await database.close();
    }
    opened.clear();
    base.deleteSync(recursive: true);
  });

  String databasePath() => p.join(base.path, '.veil', 'cache', 'veil_cache_v3.sqlite');

  // One start of the app: the real cache and session providers over a file
  // in [base] and the keystore that outlives every start.
  ProviderContainer start() {
    final container = ProviderContainer(overrides: [
      secureStorageProvider.overrideWithValue(SecureStorageService(keystore)),
      platformSecurityServiceProvider.overrideWithValue(RecordingPlatformSecurity()),
      apiClientProvider.overrideWithValue(VeilApiClient(baseUrl: 'http://relay.invalid/v1')),
      attachmentTempFileStoreProvider.overrideWithValue(_NoAttachments()),
      appDatabaseFutureProvider.overrideWith((ref) async {
        final database = await createAppDatabase(
          secureStorage: ref.read(secureStorageProvider),
          platformSecurityService: ref.read(platformSecurityServiceProvider),
          baseDirectory: base,
        );
        opened.add(database);
        return database;
      }),
    ]);
    addTearDown(container.dispose);
    return container;
  }

  // The app stops: its database closes.
  Future<void> stop(ProviderContainer container) async {
    final database = await container.read(appDatabaseFutureProvider.future);
    opened.remove(database);
    await database.close();
    container.dispose();
  }

  Future<Set<String>> queued(CacheHandle cache) async {
    // Throws when no database can be reached, rather than reading as empty.
    await cache.readSnapshot();
    return {for (final record in await cache.readPendingMessages()) record.clientMessageId};
  }

  test('after a wipe, the next session writes to a database every later start can open', () async {
    final first = start();
    final cache = first.read(cacheHandleProvider)!;
    await cache.upsertPendingMessage(_pending('c-before'));
    expect(await queued(cache), {'c-before'});
    final keyBefore = await SecureStorageService(keystore).readOrCreateDatabaseKeyHex();

    await first.read(appSessionProvider.notifier).wipeLocalDeviceState();

    expect(await SecureStorageService(keystore).readOrCreateDatabaseKeyHex(), isNot(keyBefore));
    expect(await queued(cache), isEmpty, reason: 'the wipe emptied the database');
    await cache.upsertPendingMessage(_pending('c-after'));
    expect(await queued(cache), {'c-after'});
    await stop(first);

    // The next start derives the key from the cache key the wipe left.
    final second = start();
    final reopened = second.read(cacheHandleProvider)!;
    expect(await queued(reopened), {'c-after'}, reason: 'what the next session wrote survives a restart');
    await reopened.upsertPendingMessage(_pending('c-next'));
    expect(await queued(reopened), {'c-after', 'c-next'});
    await stop(second);

    final third = start();
    expect(await queued(third.read(cacheHandleProvider)!), {'c-after', 'c-next'});
  });

  test('a file encrypted under a key the keystore no longer holds is replaced by a fresh one', () async {
    // The app stopped after a wipe deleted the old key, before the file was
    // re-encrypted: it is left under a key nothing can derive again.
    Directory(p.dirname(databasePath())).createSync(recursive: true);
    final stale = sqlite.sqlite3.open(databasePath());
    stale
      ..execute("PRAGMA key = 'a key the keystore no longer holds';")
      ..execute('PRAGMA journal_mode = WAL;')
      ..execute('CREATE TABLE leftover (body TEXT);')
      ..execute("INSERT INTO leftover VALUES ('old');");
    stale.close();
    // Journal files left beside it go with it.
    File('${databasePath()}-wal').writeAsBytesSync(List.filled(32, 7));
    File('${databasePath()}-shm').writeAsBytesSync(List.filled(32, 7));

    final first = start();
    final cache = first.read(cacheHandleProvider)!;
    expect(await queued(cache), isEmpty);
    final wal = File('${databasePath()}-wal');
    expect(!wal.existsSync() || !wal.readAsBytesSync().every((byte) => byte == 7), isTrue);
    await cache.upsertPendingMessage(_pending('c-fresh'));
    expect(await queued(cache), {'c-fresh'});
    await stop(first);

    final second = start();
    expect(await queued(second.read(cacheHandleProvider)!), {'c-fresh'});
  });

  test('a file the key reads is kept as it is', () async {
    final key = await SecureStorageService(keystore).readOrCreateDatabaseKeyHex();
    Directory(p.dirname(databasePath())).createSync(recursive: true);
    final kept = sqlite.sqlite3.open(databasePath());
    kept
      ..execute("PRAGMA key = '$key';")
      ..execute('CREATE TABLE kept (body TEXT);')
      ..execute("INSERT INTO kept VALUES ('mine');");
    kept.close();

    replaceUnreadableDatabase(databasePath(), key);

    final reread = sqlite.sqlite3.open(databasePath());
    addTearDown(reread.close);
    reread.execute("PRAGMA key = '$key';");
    expect(reread.select('SELECT body FROM kept').single['body'], 'mine');
  });
}
