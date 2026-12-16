import 'dart:io';

import 'package:drift/drift.dart' hide isNotNull, isNull;
import 'package:drift/native.dart';
import 'package:drift_dev/api/migrations_native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqlite3/sqlite3.dart' hide Row;
import 'package:talker_flutter/talker_flutter.dart';
import 'package:tsdm_client/instance.dart';
import 'package:tsdm_client/shared/providers/storage_provider/models/database/connection/native.dart';
import 'package:tsdm_client/shared/providers/storage_provider/models/database/database.dart';

import '../data/generated_migrations/schema.dart';
import '../data/generated_migrations/schema_v21.dart' as v21;

/// Why a test of a step adding a boolean column is skipped on this machine, null when it runs.
///
/// The step from 5 to 6 adds `already_read` with its `CHECK (... IN (0, 1))`. SQLite 3.37 checks such a column
/// against the rows already there with an internal query that breaks when double-quoted string literals are off, and
/// fails with "SQL logic error". The schema verifier turns them off on its databases (as the SQLite the app bundles is
/// built: `SQLITE_DQS=0`). Seen with 3.37.2 (Ubuntu 22.04), word for word the failure this test was once skipped for;
/// 3.39.3, 3.45.1 (Ubuntu 24.04, the CI runner) and 3.50.4 (the version the app bundles) pass. The app never runs on
/// a system SQLite, so only a test machine with 3.37 skips it.
final String? _addColumnCheckBug = sqlite3.version.versionNumber ~/ 1000 == 3037
    ? 'SQLite ${sqlite3.version.libVersion} fails ADD COLUMN with a CHECK while double-quoted strings are off'
    : null;

void main() {
  setUpAll(() async {
    talker = TalkerFlutter.init();
  });

  test('upgrade from 1 to 2', () async {
    final verifier = SchemaVerifier(GeneratedHelper());
    final connection = await verifier.startAt(1);
    final db = AppDatabase(connection);
    await verifier.migrateAndValidate(db, 2);
    await db.close();
  });

  test('upgrade from 2 to 3', () async {
    final verifier = SchemaVerifier(GeneratedHelper());
    final connection = await verifier.startAt(2);
    final db = AppDatabase(connection);
    await verifier.migrateAndValidate(db, 3);
    await db.close();
  });

  test('upgrade from 3 to 4', () async {
    final verifier = SchemaVerifier(GeneratedHelper());
    final connection = await verifier.startAt(3);
    final db = AppDatabase(connection);
    await verifier.migrateAndValidate(db, 4);
    await db.close();
  });

  test('upgrade from 4 to 5', () async {
    final verifier = SchemaVerifier(GeneratedHelper());
    final connection = await verifier.startAt(4);
    final db = AppDatabase(connection);
    await verifier.migrateAndValidate(db, 5);
    await db.close();
  });

  test('upgrade from 5 to 6', () async {
    final verifier = SchemaVerifier(GeneratedHelper());
    final connection = await verifier.startAt(5);
    final db = AppDatabase(connection);
    await verifier.migrateAndValidate(db, 6);
    await db.close();
  }, skip: _addColumnCheckBug);

  test('upgrade from 6 to 7', () async {
    final verifier = SchemaVerifier(GeneratedHelper());
    final connection = await verifier.startAt(6);
    final db = AppDatabase(connection);
    await verifier.migrateAndValidate(db, 7);
    await db.close();
  });

  test('upgrade from 7 to 8', () async {
    final verifier = SchemaVerifier(GeneratedHelper());
    final connection = await verifier.startAt(7);
    final db = AppDatabase(connection);
    await verifier.migrateAndValidate(db, 8);
    await db.close();
  });

  test('upgrade from 8 to 9', () async {
    final verifier = SchemaVerifier(GeneratedHelper());
    final connection = await verifier.startAt(8);
    final db = AppDatabase(connection);
    await verifier.migrateAndValidate(db, 9);
    await db.close();
  });

  test('upgrade from 9 to 10', () async {
    final verifier = SchemaVerifier(GeneratedHelper());
    final connection = await verifier.startAt(9);
    final db = AppDatabase(connection);
    await verifier.migrateAndValidate(db, 10);
    await db.close();
  });

  test('upgrade from 10 to 11', () async {
    final verifier = SchemaVerifier(GeneratedHelper());
    final connection = await verifier.startAt(10);
    final db = AppDatabase(connection);
    await verifier.migrateAndValidate(db, 11);
    await db.close();
  });

  test('upgrade from 11 to 12', () async {
    final verifier = SchemaVerifier(GeneratedHelper());
    final connection = await verifier.startAt(11);
    final db = AppDatabase(connection);
    await verifier.migrateAndValidate(db, 12);
    await db.close();
  });

  test('upgrade from 12 to 13', () async {
    final verifier = SchemaVerifier(GeneratedHelper());
    final connection = await verifier.startAt(12);
    final db = AppDatabase(connection);
    await verifier.migrateAndValidate(db, 13);
    await db.close();
  });

  test('upgrade from 13 to 14', () async {
    final verifier = SchemaVerifier(GeneratedHelper());
    final connection = await verifier.startAt(13);
    final db = AppDatabase(connection);
    await verifier.migrateAndValidate(db, 14);
    await db.close();
  });

  test('the 13 to 14 step runs again safely when another connection already added the columns', () async {
    final verifier = SchemaVerifier(GeneratedHelper());
    // The columns are there but the version is still 13: the other connection is between its ALTER TABLE and its
    // version write (the background service isolate and the app opening the file together after an update).
    final schema = await verifier.schemaAt(14);
    schema.rawDatabase.execute('PRAGMA user_version = 13');
    final db = AppDatabase(schema.newConnection());
    await verifier.migrateAndValidate(db, 14);
    await db.close();
  });

  test('upgrade from 13 to 14 keeps stored notices and leaves their metadata unknown', () async {
    final verifier = SchemaVerifier(GeneratedHelper());
    final schema = await verifier.schemaAt(13);
    schema.rawDatabase.execute(
      'INSERT INTO notice (uid, nid, timestamp, data, already_read) VALUES (1000, 1984, 100, '
      '\'<a href="home.php?mod=space&uid=2000">x</a>\', 0)',
    );
    final db = AppDatabase(schema.newConnection());
    await verifier.migrateAndValidate(db, 14);
    final rows = await db.select(db.notice).get();
    expect(rows, hasLength(1));
    expect(rows.single.nid, 1984);
    expect(rows.single.alreadyRead, false);
    // Old rows never get an author guessed from the links in the body.
    expect(rows.single.authorId, isNull);
    expect(rows.single.ignoreType, isNull);
    await db.close();
  });

  test('upgrade from 14 to 15', () async {
    final verifier = SchemaVerifier(GeneratedHelper());
    final connection = await verifier.startAt(14);
    final db = AppDatabase(connection);
    await verifier.migrateAndValidate(db, 15);
    await db.close();
  });

  test(
    'upgrade from 13 to 15 in one go keeps stored notices and adds the offline thread table with its index',
    () async {
      final verifier = SchemaVerifier(GeneratedHelper());
      final schema = await verifier.schemaAt(13);
      schema.rawDatabase
        ..execute(
          'INSERT INTO notice (uid, nid, timestamp, data, already_read) VALUES (1000, 1984, 100, '
          '\'<a href="home.php?mod=space&uid=2000">x</a>\', 0)',
        )
        ..execute(
          'INSERT INTO thread_visit_history (uid, tid, username, thread_title, fid, forum_name, visit_time) '
          "VALUES (1000, 42, 'Alice', 'a thread', 4, 'a forum', 1760000000)",
        );
      final db = AppDatabase(schema.newConnection());
      await verifier.migrateAndValidate(db, 15);
      expect((await db.select(db.notice).get()).single.nid, 1984);
      expect((await db.select(db.threadVisitHistory).get()).single.threadTitle, 'a thread');
      expect(await db.select(db.offlineThread).get(), isEmpty);
      final index = await db
          .customSelect("SELECT sql FROM sqlite_master WHERE type = 'index' AND name = 'offline_thread_recent'")
          .getSingle();
      expect(index.read<String>('sql'), contains('(uid, tid, last_used_at, size)'));
      await db.close();
    },
  );

  test('a database at schema 15 without the eviction index (a development build) gets it on open', () async {
    final verifier = SchemaVerifier(GeneratedHelper());
    final schema = await verifier.schemaAt(15);
    schema.rawDatabase.execute('DROP INDEX offline_thread_recent');
    final db = AppDatabase(schema.newConnection());
    final index = await db
        .customSelect("SELECT name FROM sqlite_master WHERE type = 'index' AND name = 'offline_thread_recent'")
        .get();
    expect(index, hasLength(1));
    await db.close();
  });

  test('the 14 to 15 step runs again safely when another connection already created the table', () async {
    final verifier = SchemaVerifier(GeneratedHelper());
    // The table is there but the version is still 14: the background service isolate and the app opening the file
    // together after an update.
    final schema = await verifier.schemaAt(15);
    schema.rawDatabase.execute('PRAGMA user_version = 14');
    final db = AppDatabase(schema.newConnection());
    await verifier.migrateAndValidate(db, 15);
    await db.close();
  });

  test('upgrade from 14 to 15 keeps every stored row and starts with no offline thread page', () async {
    final verifier = SchemaVerifier(GeneratedHelper());
    final schema = await verifier.schemaAt(14);
    schema.rawDatabase
      ..execute(
        'INSERT INTO cookie (username, uid, cookie, last_checkin, session_expired_at) '
        "VALUES ('Alice', 1000, '{\"auth\":\"x\"}', 1760000000, NULL)",
      )
      ..execute("INSERT INTO settings (name, bool_value) VALUES ('enableDebugOperations', 1)")
      ..execute(
        'INSERT INTO thread_visit_history (uid, tid, username, thread_title, fid, forum_name, visit_time) '
        "VALUES (1000, 42, 'Alice', 'a thread', 4, 'a forum', 1760000000)",
      )
      ..execute('INSERT INTO replied_thread (uid, tid, fid, time) VALUES (1000, 42, 4, 1760000000)')
      ..execute(
        'INSERT INTO notice (uid, nid, timestamp, data, already_read, ignore_type, author_id) '
        "VALUES (1000, 7, 100, 'x', 1, 'post', 2000)",
      )
      ..execute(
        "INSERT INTO custom_image (id, name, url, sort_order, added_at) VALUES (1, 's', 'https://example.com/s.png', 0, 1)",
      );
    final db = AppDatabase(schema.newConnection());
    await verifier.migrateAndValidate(db, 15);

    final cookies = await db.select(db.cookie).get();
    expect(cookies.single.username, 'Alice');
    expect(cookies.single.cookie, '{"auth":"x"}');
    expect(cookies.single.lastCheckin, DateTime.fromMillisecondsSinceEpoch(1760000000 * 1000));
    expect((await db.select(db.settings).get()).single.boolValue, isTrue);
    final history = await db.select(db.threadVisitHistory).get();
    expect(history.single.threadTitle, 'a thread');
    expect((await db.select(db.repliedThread).get()).single.tid, 42);
    final notices = await db.select(db.notice).get();
    expect(notices.single.authorId, 2000);
    expect(notices.single.ignoreType, 'post');
    expect((await db.select(db.customImage).get()).single.url, 'https://example.com/s.png');
    expect(await db.select(db.offlineThread).get(), isEmpty);
    await db.close();
  });

  test('upgrade from 15 to 16 keeps the notices, the new columns empty', () async {
    final verifier = SchemaVerifier(GeneratedHelper());
    final schema = await verifier.schemaAt(15);
    schema.rawDatabase.execute(
      'INSERT INTO notice (uid, nid, timestamp, data, already_read, ignore_type, author_id) '
      "VALUES (1000, 7, 100, 'x', 0, 'post', 2000)",
    );
    final db = AppDatabase(schema.newConnection());
    await verifier.migrateAndValidate(db, 16);
    final row = (await db.select(db.notice).get()).single;
    expect((row.authorId, row.ignoreType, row.alreadyRead), (2000, 'post', false));
    expect((row.author, row.fromId, row.fromIdType), (null, null, null));
    await db.close();
  });

  test('the 15 to 16 step runs again safely when another connection already added the columns', () async {
    final verifier = SchemaVerifier(GeneratedHelper());
    // Every column there, the version still 15: the background service isolate and the app opening the file together.
    final schema = await verifier.schemaAt(16);
    schema.rawDatabase.execute('PRAGMA user_version = 15');
    final db = AppDatabase(schema.newConnection());
    await verifier.migrateAndValidate(db, 16);
    await db.close();
  });

  test('the 15 to 16 step adds what another connection left out', () async {
    final verifier = SchemaVerifier(GeneratedHelper());
    final schema = await verifier.schemaAt(15);
    schema.rawDatabase.execute('ALTER TABLE notice ADD COLUMN "author" TEXT NULL');
    final db = AppDatabase(schema.newConnection());
    await verifier.migrateAndValidate(db, 16);
    await db.close();
  });

  for (final from in [10, 13, 14]) {
    test('upgrade from $from to 16 in one go', () async {
      final verifier = SchemaVerifier(GeneratedHelper());
      final connection = await verifier.startAt(from);
      final db = AppDatabase(connection);
      await verifier.migrateAndValidate(db, 16);
      await db.close();
    });
  }

  test('upgrade from 16 to 17 keeps the visits, where the reading stopped not known yet', () async {
    final verifier = SchemaVerifier(GeneratedHelper());
    final schema = await verifier.schemaAt(16);
    schema.rawDatabase.execute(
      'INSERT INTO thread_visit_history (uid, tid, username, thread_title, fid, forum_name, visit_time) '
      "VALUES (1000, 1264975, 'Alice', 'title', 2, 'forum', 100)",
    );
    final db = AppDatabase(schema.newConnection());
    await verifier.migrateAndValidate(db, 17);
    final row = (await db.select(db.threadVisitHistory).get()).single;
    expect((row.uid, row.tid, row.threadTitle, row.fid), (1000, 1264975, 'title', 2));
    expect((row.lastPage, row.lastPid, row.lastFloor, row.seenReplies), (null, null, null, null));
    await db.close();
  });

  test('the 16 to 17 step runs again safely when another connection already added the columns', () async {
    final verifier = SchemaVerifier(GeneratedHelper());
    // Every column there, the version still 16: the background service isolate and the app opening the file together.
    final schema = await verifier.schemaAt(17);
    schema.rawDatabase.execute('PRAGMA user_version = 16');
    final db = AppDatabase(schema.newConnection());
    await verifier.migrateAndValidate(db, 17);
    await db.close();
  });

  test('the 16 to 17 step adds what another connection left out', () async {
    final verifier = SchemaVerifier(GeneratedHelper());
    final schema = await verifier.schemaAt(16);
    schema.rawDatabase.execute('ALTER TABLE thread_visit_history ADD COLUMN "last_page" INTEGER NULL');
    final db = AppDatabase(schema.newConnection());
    await verifier.migrateAndValidate(db, 17);
    await db.close();
  });

  for (final from in [10, 14, 15]) {
    test('upgrade from $from to 17 in one go', () async {
      final verifier = SchemaVerifier(GeneratedHelper());
      final connection = await verifier.startAt(from);
      final db = AppDatabase(connection);
      await verifier.migrateAndValidate(db, 17);
      await db.close();
    });
  }

  test('upgrade from 17 to 18 keeps the visits and their progress, when it was written not known yet', () async {
    final verifier = SchemaVerifier(GeneratedHelper());
    final schema = await verifier.schemaAt(17);
    schema.rawDatabase.execute(
      'INSERT INTO thread_visit_history (uid, tid, username, thread_title, fid, forum_name, visit_time, last_page, '
      "last_pid, last_floor, seen_replies) VALUES (1000, 1264975, 'Alice', 'title', 2, 'forum', 100, 3, 9, 27, 40)",
    );
    final db = AppDatabase(schema.newConnection());
    await verifier.migrateAndValidate(db, 18);
    final row = (await db.select(db.threadVisitHistory).get()).single;
    expect((row.uid, row.tid, row.threadTitle, row.fid), (1000, 1264975, 'title', 2));
    expect((row.lastPage, row.lastPid, row.lastFloor, row.seenReplies), (3, 9, 27, 40));
    expect(row.progressUpdated, isNull);
    await db.close();
  });

  test('the 17 to 18 step runs again safely when another connection already added the column', () async {
    final verifier = SchemaVerifier(GeneratedHelper());
    final schema = await verifier.schemaAt(18);
    schema.rawDatabase.execute('PRAGMA user_version = 17');
    final db = AppDatabase(schema.newConnection());
    await verifier.migrateAndValidate(db, 18);
    await db.close();
  });

  for (final from in [10, 15, 16]) {
    test('upgrade from $from to 19 in one go', () async {
      final verifier = SchemaVerifier(GeneratedHelper());
      final connection = await verifier.startAt(from);
      final db = AppDatabase(connection);
      await verifier.migrateAndValidate(db, 19);
      await db.close();
    });
  }

  test('upgrade from 18 to 19 creates the read later table, keeping the visits', () async {
    final verifier = SchemaVerifier(GeneratedHelper());
    final schema = await verifier.schemaAt(18);
    schema.rawDatabase.execute(
      'INSERT INTO thread_visit_history (uid, tid, username, thread_title, fid, forum_name, visit_time) '
      "VALUES (1000, 1264975, 'Alice', 'title', 2, 'forum', 100)",
    );
    final db = AppDatabase(schema.newConnection());
    await verifier.migrateAndValidate(db, 19);
    expect((await db.select(db.threadVisitHistory).get()).single.tid, 1264975);
    expect(await db.select(db.readLater).get(), isEmpty);
    await db.close();
  });

  test('the 18 to 19 step runs again safely when another connection already created the table', () async {
    final verifier = SchemaVerifier(GeneratedHelper());
    final schema = await verifier.schemaAt(19);
    schema.rawDatabase.execute('PRAGMA user_version = 18');
    final db = AppDatabase(schema.newConnection());
    await verifier.migrateAndValidate(db, 19);
    await db.close();
  });

  for (final from in [10, 16, 17]) {
    test('upgrade from $from to 19 in one go', () async {
      final verifier = SchemaVerifier(GeneratedHelper());
      final connection = await verifier.startAt(from);
      final db = AppDatabase(connection);
      await verifier.migrateAndValidate(db, 19);
      await db.close();
    });
  }

  test('upgrade from 19 to 20 adds the reading time table, keeping the read later list', () async {
    final verifier = SchemaVerifier(GeneratedHelper());
    final schema = await verifier.schemaAt(19);
    schema.rawDatabase.execute(
      'INSERT INTO read_later (uid, tid, thread_title, added_at) '
      "VALUES (1000, 1264975, 'title', 100)",
    );
    final db = AppDatabase(schema.newConnection());
    await verifier.migrateAndValidate(db, 20);
    expect((await db.select(db.readLater).get()).single.tid, 1264975);
    expect(await db.select(db.readingTime).get(), isEmpty);
    await db.close();
  });

  test('the 19 to 20 step runs again safely when another connection already created the table', () async {
    final verifier = SchemaVerifier(GeneratedHelper());
    final schema = await verifier.schemaAt(20);
    schema.rawDatabase.execute('PRAGMA user_version = 19');
    final db = AppDatabase(schema.newConnection());
    await verifier.migrateAndValidate(db, 20);
    await db.close();
  });

  for (final from in [10, 17, 18]) {
    test('upgrade from $from to 20 in one go', () async {
      final verifier = SchemaVerifier(GeneratedHelper());
      final connection = await verifier.startAt(from);
      final db = AppDatabase(connection);
      await verifier.migrateAndValidate(db, 20);
      await db.close();
    });
  }

  const indexesOf21 = [
    'image_cache_last_used',
    'notice_uid_time',
    'personal_message_uid_time',
    'thread_visit_history_uid_time',
  ];

  test('upgrade from 20 to 21 adds the indexes of the lists and the image clean up, keeping the rows', () async {
    final verifier = SchemaVerifier(GeneratedHelper());
    final schema = await verifier.schemaAt(20);
    schema.rawDatabase
      ..execute("INSERT INTO notice (uid, nid, timestamp, data, already_read) VALUES (1000, 7, 100, 'x', 0)")
      ..execute(
        'INSERT INTO read_later (uid, tid, thread_title, added_at) '
        "VALUES (1000, 1264975, 'title', 100)",
      );
    final db = AppDatabase(schema.newConnection());
    await verifier.migrateAndValidate(db, 21);
    expect((await db.select(db.notice).get()).single.nid, 7);
    expect((await db.select(db.readLater).get()).single.tid, 1264975);
    final indexes = await db
        .customSelect("SELECT name FROM sqlite_master WHERE type = 'index' AND name NOT LIKE 'sqlite_%'")
        .map((row) => row.read<String>('name'))
        .get();
    expect(indexes, containsAll(indexesOf21));
    await db.close();
  });

  test('the 20 to 21 step runs again safely when another connection already created the indexes', () async {
    final verifier = SchemaVerifier(GeneratedHelper());
    final schema = await verifier.schemaAt(21);
    // Some made by the other connection, the version not written yet.
    schema.rawDatabase
      ..execute('DROP INDEX notice_uid_time')
      ..execute('PRAGMA user_version = 20');
    final db = AppDatabase(schema.newConnection());
    await verifier.migrateAndValidate(db, 21);
    await db.close();
  });

  for (final from in [10, 15, 19]) {
    test('upgrade from $from to 21 in one go', () async {
      final verifier = SchemaVerifier(GeneratedHelper());
      final connection = await verifier.startAt(from);
      final db = AppDatabase(connection);
      await verifier.migrateAndValidate(db, 21);
      await db.close();
    });
  }

  group('21 to 22: the broadcast messages keyed by their id', () {
    void insertBroadcasts(Database raw) => raw
      // Two copies of message 5 under two times (an older version read the time differently): one row, the newest,
      // read since one copy was.
      ..execute(
        'INSERT INTO broadcast_message (uid, timestamp, data, pmid, already_read) '
        "VALUES (1000, 100, 'old copy', 5, 1)",
      )
      ..execute(
        'INSERT INTO broadcast_message (uid, timestamp, data, pmid, already_read) '
        "VALUES (1000, 160, 'new copy', 5, 0)",
      )
      ..execute(
        'INSERT INTO broadcast_message (uid, timestamp, data, pmid, already_read) '
        "VALUES (1000, 220, 'another', 6, 0)",
      )
      ..execute(
        'INSERT INTO broadcast_message (uid, timestamp, data, pmid, already_read) '
        "VALUES (1001, 100, 'of Bob', 5, NULL)",
      );

    Future<void> expectMigrated(AppDatabase db) async {
      final rows = await (db.select(
        db.broadcastMessage,
      )..orderBy([(e) => OrderingTerm(expression: e.uid), (e) => OrderingTerm(expression: e.pmid)])).get();
      expect(rows.map((e) => (e.uid, e.pmid, e.timestamp, e.data, e.alreadyRead)), [
        (1000, 5, 160, 'new copy', true),
        (1000, 6, 220, 'another', false),
        (1001, 5, 100, 'of Bob', null),
      ]);
      // Two messages of the same minute are two rows now (they overwrote each other under {uid, timestamp}).
      await db
          .into(db.broadcastMessage)
          .insertOnConflictUpdate(
            BroadcastMessageCompanion.insert(uid: 1000, timestamp: 220, data: 'same minute', pmid: 7),
          );
      expect(await (db.select(db.broadcastMessage)..where((e) => e.timestamp.equals(220))).get(), hasLength(2));
    }

    test('upgrade from 21 to 22 keeps one row per message', () async {
      final verifier = SchemaVerifier(GeneratedHelper());
      final schema = await verifier.schemaAt(21);
      insertBroadcasts(schema.rawDatabase);
      final db = AppDatabase(schema.newConnection());
      await verifier.migrateAndValidate(db, 22);
      await expectMigrated(db);
      await db.close();
    });

    test('the 21 to 22 step runs again safely when another connection already rebuilt the table', () async {
      final verifier = SchemaVerifier(GeneratedHelper());
      final schema = await verifier.schemaAt(22);
      schema.rawDatabase
        ..execute(
          'INSERT INTO broadcast_message (uid, timestamp, data, pmid, already_read) '
          "VALUES (1000, 100, 'kept', 5, 1)",
        )
        ..execute('PRAGMA user_version = 21');
      final db = AppDatabase(schema.newConnection());
      await verifier.migrateAndValidate(db, 22);
      expect((await db.select(db.broadcastMessage).get()).single.data, 'kept');
      await db.close();
    });

    test('the app and the background service opening the file together: rebuilt once, nothing lost', () async {
      final dir = Directory.systemTemp.createTempSync('tsdm_002_');
      addTearDown(() => dir.deleteSync(recursive: true));
      final file = File('${dir.path}/db.sqlite');
      final old = v21.DatabaseAtV21(NativeDatabase(file));
      await old.customSelect('SELECT 1').get();
      await old.close();
      final raw = sqlite3.open(file.path);
      insertBroadcasts(raw);
      raw.dispose();

      // Each in its own isolate, as the app and the background service are: the two steps really overlap.
      final app = AppDatabase(NativeDatabase.createInBackground(file, setup: setupConnection));
      final service = AppDatabase(NativeDatabase.createInBackground(file, setup: setupConnection));
      await Future.wait([app.customSelect('SELECT 1').get(), service.customSelect('SELECT 1').get()]);
      await expectMigrated(app);
      expect(await service.select(service.broadcastMessage).get(), hasLength(4));
      final keyed = (await app.customSelect('PRAGMA table_info(broadcast_message)').get())
          .where((row) => row.read<int>('pk') > 0)
          .map((row) => row.read<String>('name'));
      expect(keyed, unorderedEquals(['uid', 'pmid']));
      await app.close();
      await service.close();
    });
  });

  test(
    'upgrade from 5 to 22 in one go keeps the conversations, the notices and the broadcast messages',
    () async {
      // Every step from 5 on, the rebuilds of personal_message (6) and broadcast_message (22) included.
      final verifier = SchemaVerifier(GeneratedHelper());
      final schema = await verifier.schemaAt(5);
      schema.rawDatabase
        ..execute(
          'INSERT INTO personal_message (uid, timestamp, data, peer_uid, peer_username, sender, already_read) '
          "VALUES (1000, 100, 'older', 1001, 'Bob', 0, 1), (1000, 200, 'newer', 1001, 'Bob', 1, 0)",
        )
        ..execute("INSERT INTO notice (uid, nid, timestamp, data) VALUES (1000, 7, 100, 'n')")
        ..execute(
          'INSERT INTO broadcast_message (uid, timestamp, data, pmid) '
          "VALUES (1000, 100, 'b', 5), (1000, 160, 'c', 6)",
        );
      final db = AppDatabase(schema.newConnection());
      await verifier.migrateAndValidate(db, 22);
      final pm = (await db.select(db.personalMessage).get()).single;
      expect((pm.peerUid, pm.data, pm.alreadyRead), (1001, 'newer', false), reason: 'the latest of the conversation');
      expect((await db.select(db.notice).get()).single.nid, 7);
      final broadcasts = await db.select(db.broadcastMessage).get();
      expect(broadcasts.map((e) => (e.pmid, e.data)), unorderedEquals([(5, 'b'), (6, 'c')]));
      // Added at 6 with the default: read.
      expect(broadcasts.map((e) => e.alreadyRead), everyElement(isTrue));
      await db.close();
    },
    skip: _addColumnCheckBug,
  );
}
