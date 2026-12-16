import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'dart:math';
import 'dart:typed_data';

import 'package:cryptography/cryptography.dart';
import 'package:sqlite3/sqlite3.dart';
import 'package:tsdm_client/features/login_device/login_device_identity.dart';
import 'package:tsdm_client/features/update/repository/skipped_update.dart';
import 'package:tsdm_client/instance.dart';
import 'package:tsdm_client/shared/models/models.dart';
import 'package:tsdm_client/shared/providers/net_client_provider/site_check.dart';
import 'package:tsdm_client/shared/providers/storage_provider/storage_provider.dart';
import 'package:tsdm_client/utils/logger.dart';

/// Why a backup file can not be imported.
enum BackupProblem {
  /// The file can not be read.
  unreadable,

  /// Not a SQLite database file.
  notSqlite,

  /// The database is damaged (`PRAGMA integrity_check` failed) or can not be opened.
  corrupted,

  /// Tables or columns this app needs are missing.
  missingTables,

  /// The schema version is not a positive number.
  invalidVersion,

  /// The backup was written by a newer app with a newer schema; this app can not migrate it.
  newerSchema,

  /// The file holds schema objects this app never creates: triggers, views, virtual tables or unknown tables.
  unexpectedObjects,
}

/// Result of checking a backup file.
final class BackupValidation {
  /// A usable backup with the given schema version.
  const BackupValidation.ok(int this.schemaVersion) : problem = null, detail = null;

  /// An unusable backup.
  const BackupValidation.failed(BackupProblem this.problem, [this.detail]) : schemaVersion = null;

  /// Schema version (`PRAGMA user_version`) of a usable backup.
  final int? schemaVersion;

  /// What is wrong, null when the backup is usable.
  final BackupProblem? problem;

  /// Details for the log.
  final String? detail;

  /// The backup can be imported.
  bool get ok => problem == null;

  @override
  String toString() => ok ? 'BackupValidation.ok(v$schemaVersion)' : 'BackupValidation.failed($problem, $detail)';
}

/// The backup file failed [BackupRepository.validate].
final class BackupInvalidException implements Exception {
  /// Constructor.
  const BackupInvalidException(this.validation);

  /// The failed check.
  final BackupValidation validation;

  @override
  String toString() => 'BackupInvalidException($validation)';
}

/// Replacing the database failed; [restored] tells whether the previous database is back in place.
final class BackupReplaceException implements Exception {
  /// Constructor.
  const BackupReplaceException(this.reason, {required this.restored});

  /// What went wrong.
  final String reason;

  /// The previous database was restored from its backup copy.
  final bool restored;

  @override
  String toString() => 'BackupReplaceException($reason, restored=$restored)';
}

/// The password can not open the account logins of a backup, or they were written in a form this app does not read.
final class BackupSecretsPasswordException implements Exception {
  /// Constructor.
  const BackupSecretsPasswordException({this.unsupported = false});

  /// The secrets use a version or algorithm this app does not know (a newer app wrote them); a password can not help.
  final bool unsupported;

  @override
  String toString() => 'BackupSecretsPasswordException(unsupported=$unsupported)';
}

/// The account logins of a backup exported with a password: exactly what [BackupRepository.stripCredentials] removes.
final class BackupSecretsPayload {
  /// Constructor.
  const BackupSecretsPayload({required this.accounts, required this.loginSettings});

  /// Decode from the JSON written by [toJson].
  factory BackupSecretsPayload.fromJson(Map<String, dynamic> json) => BackupSecretsPayload(
    accounts: [
      for (final e in (json['accounts'] as List<dynamic>? ?? const [])) Map<String, Object?>.from(e as Map),
    ],
    loginSettings: Map<String, Object?>.from(json['login_settings'] as Map? ?? const {}),
  );

  /// One map per account that had anything to log in with, keyed by `cookie` table column (`uid`, `username`,
  /// `cookie`, `password`, `question_id`, `answer`).
  final List<Map<String, Object?>> accounts;

  /// The settings naming the logged in account, setting name to value.
  final Map<String, Object?> loginSettings;

  /// Number of accounts carried.
  int get accountCount => accounts.length;

  /// Encode for encryption.
  Map<String, dynamic> toJson() => {'version': 1, 'accounts': accounts, 'login_settings': loginSettings};
}

/// Encrypted [BackupSecretsPayload] as stored in the backup.
final class _SealedSecrets {
  const _SealedSecrets({
    required this.iterations,
    required this.salt,
    required this.nonce,
    required this.mac,
    required this.cipherText,
  });

  final int iterations;
  final List<int> salt;
  final List<int> nonce;
  final List<int> mac;
  final List<int> cipherText;
}

/// Backups of the app database (the "匯出資料" / "匯入資料" settings).
///
/// A backup is a copy of the SQLite database file, but never a raw copy: everything that logs a device in is removed
/// first, so a backup can be shared or kept on another device without carrying the accounts of this one. On request
/// the removed logins travel inside the backup all the same, but encrypted with a password the user chooses
/// (PBKDF2-HMAC-SHA256 key, AES-256-GCM, see [secretsTable]); the password is never stored. Importing checks the file
/// before anything is overwritten and puts the previous database back when the replacement fails.
final class BackupRepository with LoggerMixin {
  /// Constructor. [kdfIterations] is the PBKDF2 cost used when exporting; imports read the cost from the backup.
  const BackupRepository({this.kdfIterations = defaultKdfIterations});

  /// PBKDF2 iterations for new exports; about a second of work on a phone, enough to make guessing expensive.
  static const defaultKdfIterations = 200000;

  /// PBKDF2 iterations used by [exportSanitized] when a password is given.
  final int kdfIterations;

  /// Table carrying the encrypted account logins in a backup exported with a password (one row, `id = 1`). It only
  /// ever exists in backup files: [replaceDatabase] drops it from the copy it installs.
  static const secretsTable = 'backup_secrets';

  static const _secretsVersion = 1;
  static const _kdfName = 'pbkdf2-hmac-sha256';
  static const _saltLength = 16;

  /// Bound to the ciphertext so the secrets of one context can not be replayed as another.
  static final List<int> _aad = utf8.encode('tsdm_client.backup_secrets.v1');

  /// Tables that must exist in every backup this app can import (present since schema version 1).
  static const requiredTables = ['settings', 'cookie', 'image_cache'];

  /// Every table any schema version of this app creates, plus [secretsTable]. A backup holding any other table, or
  /// any trigger or view, is refused ([BackupProblem.unexpectedObjects]): a trigger would run inside this app on the
  /// next write (writing the account logins back into a later export without them), a view would pose as a table.
  static const Set<String> knownTables = {
    'avatar_history',
    'broadcast_message',
    'cookie',
    'custom_image',
    'fast_rate_template',
    'fast_reply_template',
    'image_cache',
    'notice',
    'offline_thread',
    'personal_message',
    'read_later',
    'reading_time',
    'replied_thread',
    'settings',
    'thread_visit_history',
    'user_avatar',
    secretsTable,
  };

  /// Tables sqlite itself creates (`AUTOINCREMENT` counters, `ANALYZE` statistics).
  static const _sqliteTables = {'sqlite_sequence', 'sqlite_stat1', 'sqlite_stat2', 'sqlite_stat3', 'sqlite_stat4'};

  /// What in the schema of [db] this app does not create, null when nothing: see [knownTables]. Only tables (of
  /// [knownTables], not virtual) and indexes on them pass, automatic indexes included.
  static String? unexpectedSchemaObject(Database db) {
    // What sqlite made of the schema, not its text: a `sql` rewritten by hand can hide a virtual table from the
    // checks below. Empty on sqlite before 3.37, which does not know the pragma; the checks below remain.
    for (final row in db.select('PRAGMA main.table_list')) {
      if (row['schema'] == 'main' && row['type'] != 'table') {
        return '${row['type']} ${row['name']}';
      }
    }
    final rows = db.select('SELECT type, name, tbl_name, sql, rootpage FROM sqlite_master');
    for (final row in rows) {
      final type = row['type']?.toString();
      final name = row['name']?.toString() ?? '';
      final table = row['tbl_name']?.toString() ?? '';
      final sql = (row['sql']?.toString() ?? '').replaceAll(RegExp(r'\s+'), ' ').trim().toUpperCase();
      final bool ok;
      switch (type) {
        case 'table':
          // A virtual table has no b-tree of its own (rootpage 0), whatever its `sql` text says.
          final rootpage = row['rootpage'];
          ok =
              (knownTables.contains(name) || _sqliteTables.contains(name)) &&
              !sql.startsWith('CREATE VIRTUAL ') &&
              rootpage is int &&
              rootpage > 0;
        case 'index':
          ok = knownTables.contains(table) || _sqliteTables.contains(table);
        default:
          ok = false;
      }
      if (!ok) {
        return '$type $name';
      }
    }
    return null;
  }

  /// Drop every trigger and view of [db]: this app creates none, a copy for export must not run any.
  static void dropTriggersAndViews(Database db) {
    final objects = db.select("SELECT type, name FROM sqlite_master WHERE type IN ('trigger', 'view')");
    for (final row in objects) {
      final quoted = '"${row['name'].toString().replaceAll('"', '""')}"';
      db.execute('DROP ${row['type'] == 'view' ? 'VIEW' : 'TRIGGER'} IF EXISTS $quoted');
    }
  }

  /// Columns of the settings table this app reads (present since schema version 1).
  static const requiredSettingsColumns = ['name', 'int_value', 'string_value', 'bool_value'];

  /// Tables recording paths of cached files on the device that wrote the backup; meaningless (and, for a crafted
  /// backup, dangerous) on this device, so they are dropped on import and the cache is rebuilt from the network.
  static const cachePathTables = ['image_cache', 'user_avatar'];

  /// Tables holding copies of forum pages saved on the device for reading without network: never written into a
  /// backup (they are large, and the pages of every account on this device are in them), and dropped on import.
  static const offlineCopyTables = ['offline_thread'];

  /// SQLite file header.
  static const _sqliteMagic = 'SQLite format 3\u0000';

  /// Suffix of the copy of the previous database kept next to it while importing.
  static const backupSuffix = '.bak';

  /// Credential columns of the `cookie` table: the session cookies of the account and the legacy password / security
  /// answer columns. The rows themselves (username, uid, bookkeeping) stay, so a restored backup still lists the
  /// accounts; each of them has to log in again.
  static const credentialColumns = {'cookie': "'{}'", 'password': 'NULL', 'question_id': 'NULL', 'answer': 'NULL'};

  /// Settings recording which account is logged in on this device.
  static final List<String> loginSettings = [
    SettingsKeys.loginUid.name,
    SettingsKeys.loginUsername.name,
    SettingsKeys.loginEmail.name,
  ];

  /// Settings of this installation alone, never in an export (with or without the credentials): the id the forum
  /// knows this device by ([LoginDeviceIdentity]), which another device restoring it would be logged out with, and
  /// what the web view of this device got by passing the browser check of the site in front of the forum
  /// ([SiteCheck]), a credential of this device and its address.
  ///
  /// Also the release the user skipped in the dialog of an available update ([skippedUpdateStorageKey]): the device
  /// restoring the export was not asked about it.
  static final List<String> deviceSettings = [
    LoginDeviceIdentity.storageKey,
    SiteCheck.storageKey,
    skippedUpdateStorageKey,
  ];

  /// Make a copy of [databaseFile] for export, without credentials.
  ///
  /// The copy is a consistent snapshot taken through a separate connection even while the app keeps using the
  /// database ([_snapshot]), and the live database is never modified: the logged in accounts on this device stay
  /// logged in. The offline copies of forum pages ([offlineCopyTables]) are never written into it.
  ///
  /// With [secretsPassword] the credentials are removed from the tables all the same, but stored encrypted with that
  /// password in [secretsTable], so another device can restore them with [unlockSecrets] and [replaceDatabase].
  Future<Uint8List> exportSanitized(File databaseFile, {String? secretsPassword}) async {
    final copy = File('${databaseFile.path}.export-${DateTime.now().microsecondsSinceEpoch}.tmp');
    try {
      _snapshot(databaseFile, copy);
      final exported = sqlite3.open(copy.path);
      var accounts = 0;
      try {
        // A second line of defense: the snapshot copies tables and indexes only, but the `VACUUM INTO` fallback copies
        // everything, and a trigger (from a backup imported by an older version) would run on the writes below.
        dropTriggersAndViews(exported);
        final password = secretsPassword;
        final payload = password == null ? null : readCredentials(exported);
        stripCredentials(exported);
        stripOfflineCopies(exported);
        if (payload != null && password != null) {
          accounts = payload.accountCount;
          _writeSecrets(exported, await _seal(payload, password));
        }
        // A backup is one file: never in WAL mode, whatever the copy took over from the app's database (opening it
        // would leave `-wal` and `-shm` files beside it, also on the device that imports it).
        // Then rewrite the file so removed rows leave no trace in free pages.
        exported
          ..select('PRAGMA journal_mode = DELETE')
          ..execute('VACUUM');
      } finally {
        exported.dispose();
      }
      if (secretsPassword == null) {
        info('exported database backup without credentials');
      } else {
        info('exported database backup with the logins of $accounts accounts encrypted');
      }
      return await copy.readAsBytes();
    } finally {
      if (copy.existsSync()) {
        await copy.delete();
      }
      await _deleteSidecars(copy);
    }
  }

  /// What sqlite keeps beside a database file: the write-ahead log and its index (WAL mode, the app's database), the
  /// rollback journal.
  static const sidecarSuffixes = ['-wal', '-shm', '-journal'];

  /// Delete the [sidecarSuffixes] files of [database]. Never throws.
  static Future<void> _deleteSidecars(File database) async {
    for (final suffix in sidecarSuffixes) {
      await _deleteQuietly(File('${database.path}$suffix'));
    }
  }

  /// Write what the write-ahead log of [database] holds into the file itself, so a copy of the file alone is the whole
  /// database (the app's database is in WAL mode: its last writes are in `-wal` until a checkpoint).
  ///
  /// The connection of the app is closed before an import, which does this already; the log is still there when
  /// another connection had the file open (the Android background service) or the app ended without closing it. Best
  /// effort: a file that is no database, or one still held, is copied as it is.
  static void _foldWal(File database) {
    try {
      final db = sqlite3.open(database.path);
      try {
        db.execute('PRAGMA busy_timeout = $_busyTimeoutMs');
        // One row: whether it was held back, the frames of the log, the frames moved.
        final busy = db.select('PRAGMA wal_checkpoint(TRUNCATE)').firstOrNull?.columnAt(0);
        if (busy != 0) {
          talker.warning('backup: the database is held by another connection, its log is not fully checkpointed');
        }
      } finally {
        db.dispose();
      }
    } on SqliteException catch (e) {
      // Not the error's own text: its statement and message may name the database file, under the home directory.
      talker.warning('backup: can not checkpoint the database before copying it: ${errorWithoutQuote(e)}');
    }
  }

  /// Copy [databaseFile] into the new file [copy] as `VACUUM INTO` does (every table and index, the rows, the
  /// autoincrement counters and the schema version), except the rows of [offlineCopyTables]: those tables are created
  /// empty, their rows (large, the forum pages of every account) are never written to the copy at all.
  ///
  /// The source is attached read only ([readOnlyUriOf]) and read in one transaction, a consistent snapshot while the
  /// app keeps writing. When it can not be attached that way (a path sqlite refuses as a URI), the copy is taken with
  /// `VACUUM INTO` as before and the offline rows are deleted from it afterwards ([stripOfflineCopies]).
  static void _snapshot(File databaseFile, File copy) {
    try {
      _attachedSnapshot(databaseFile, copy);
    } on SqliteException catch (e) {
      // Not the error's own text: the parameters of `ATTACH` and the message of sqlite name the database file.
      talker.warning('backup: attached snapshot failed (${errorWithoutQuote(e)}), copying with VACUUM INTO');
      if (copy.existsSync()) {
        copy.deleteSync();
      }
      final source = sqlite3.open(databaseFile.path, mode: OpenMode.readOnly);
      try {
        source
          ..execute('PRAGMA busy_timeout = $_busyTimeoutMs')
          ..execute('VACUUM INTO ?', [copy.path]);
      } finally {
        source.dispose();
      }
    }
  }

  /// How long the copy waits for a write of the app to end before giving up, in milliseconds.
  static const _busyTimeoutMs = 5000;

  static void _attachedSnapshot(File databaseFile, File copy) {
    final db = sqlite3.open(copy.path, uri: true);
    try {
      db
        ..execute('PRAGMA busy_timeout = $_busyTimeoutMs')
        ..execute('ATTACH DATABASE ? AS src', [readOnlyUriOf(databaseFile.absolute.path, windows: Platform.isWindows)])
        ..execute('BEGIN');
      try {
        final objects = db.select(
          "SELECT type, name, sql FROM src.sqlite_master WHERE sql IS NOT NULL AND name NOT LIKE 'sqlite_%' "
          "AND type IN ('table', 'index') ORDER BY CASE type WHEN 'table' THEN 0 ELSE 1 END, rowid",
        );
        for (final row in objects) {
          final name = row['name'] as String;
          // Created in main: the statements name no schema.
          db.execute(row['sql'] as String);
          if (row['type'] == 'table' && !offlineCopyTables.contains(name)) {
            final quoted = '"${name.replaceAll('"', '""')}"';
            db.execute('INSERT INTO main.$quoted SELECT * FROM src.$quoted');
          }
        }
        if (db.select("SELECT 1 FROM src.sqlite_master WHERE name = 'sqlite_sequence'").isNotEmpty) {
          db
            ..execute('DELETE FROM main.sqlite_sequence')
            ..execute('INSERT INTO main.sqlite_sequence SELECT * FROM src.sqlite_sequence');
        }
        final version = db.select('PRAGMA src.user_version').first.values.first! as int;
        db
          ..execute('COMMIT')
          ..userVersion = version;
      } on Object {
        // A failed statement may have ended the transaction already.
        if (!db.autocommit) {
          db.execute('ROLLBACK');
        }
        rethrow;
      }
      db.execute('DETACH DATABASE src');
    } finally {
      db.dispose();
    }
  }

  /// The URI sqlite opens the database file at [path] read only with (`mode=ro`), on Windows when [windows].
  ///
  /// `file:` with an empty authority and the path, `%`, `?` and `#` escaped: `file:///srv/app/main.db`; a drive path
  /// becomes `file:///C:/Users/u/main.db` (sqlite drops the `/` before the drive on Windows); a UNC path keeps its two
  /// leading slashes in the path, `file:////server/share/main.db`, as sqlite refuses an authority that is not empty
  /// or `localhost` (what `Uri.file` gives a UNC path, `file://server/share/…`).
  static String readOnlyUriOf(String path, {required bool windows}) {
    var p = windows ? path.replaceAll(r'\', '/') : path;
    if (windows && RegExp('^[A-Za-z]:').hasMatch(p)) {
      p = '/$p';
    }
    final escaped = p.replaceAll('%', '%25').replaceAll('?', '%3f').replaceAll('#', '%23');
    return 'file://$escaped?mode=ro';
  }

  /// Remove every credential from [db]: blank the credential columns of every account and delete the settings naming
  /// the logged in account. The list of accounts is kept.
  static void stripCredentials(Database db) {
    if (hasTable(db, 'cookie')) {
      final columns = db.select('PRAGMA table_info(cookie)').map((row) => row['name'].toString()).toSet();
      final assignments = credentialColumns.entries
          .where((e) => columns.contains(e.key))
          .map((e) => '${e.key} = ${e.value}')
          .join(', ');
      if (assignments.isNotEmpty) {
        db.execute('UPDATE cookie SET $assignments');
      }
    }
    if (hasTable(db, 'settings')) {
      final names = [...loginSettings, ...deviceSettings];
      final marks = List.filled(names.length, '?').join(', ');
      db.execute('DELETE FROM settings WHERE name IN ($marks)', names);
      // What each notification of the auto sync on this device was posted for: on another device the same id is
      // another notification, which a record from here would have taken back once its account was read.
      const prefix = StorageProvider.localNoticePostedPrefix;
      db.execute('DELETE FROM settings WHERE substr(name, 1, ?) = ?', [prefix.length, prefix]);
    }
  }

  /// Put the id the forum knows this device by ([deviceId], [deviceSettings]) into the database [db] being imported:
  /// the device stays the one the accounts logged in on, the import carries none of its own ([stripCredentials]).
  static void keepDeviceSettings(Database db, {required String? deviceId}) {
    if (deviceId == null || !hasTable(db, 'settings')) {
      return;
    }
    db.execute('INSERT OR REPLACE INTO settings (name, string_value) VALUES (?, ?)', [
      LoginDeviceIdentity.storageKey,
      deviceId,
    ]);
  }

  /// Collect what [stripCredentials] would remove from [db]: every account row that has a session cookie or a
  /// password, and the settings naming the logged in account.
  static BackupSecretsPayload readCredentials(Database db) {
    final accounts = <Map<String, Object?>>[];
    if (hasTable(db, 'cookie')) {
      final columns = db.select('PRAGMA table_info(cookie)').map((row) => row['name'].toString()).toSet();
      final wanted = ['uid', 'username', ...credentialColumns.keys].where(columns.contains).toList();
      for (final row in db.select('SELECT ${wanted.join(', ')} FROM cookie')) {
        final cookie = row['cookie']?.toString() ?? '';
        final loggedIn = cookie.isNotEmpty && cookie != '{}';
        if (!loggedIn && row['password'] == null) {
          continue;
        }
        accounts.add({for (final column in wanted) column: row[column]});
      }
    }
    final login = <String, Object?>{};
    if (hasTable(db, 'settings')) {
      final marks = List.filled(loginSettings.length, '?').join(', ');
      for (final row in db.select(
        'SELECT name, int_value, string_value FROM settings WHERE name IN ($marks)',
        loginSettings,
      )) {
        login[row['name'].toString()] = row['int_value'] ?? row['string_value'];
      }
    }
    return BackupSecretsPayload(accounts: accounts, loginSettings: login);
  }

  /// Put the logins of [payload] back into [db]: the credential columns of every account row that still exists (by
  /// `uid`) and the settings naming the logged in account. Returns the number of account rows updated.
  static int applyCredentials(Database db, BackupSecretsPayload payload) {
    var restored = 0;
    if (hasTable(db, 'cookie')) {
      final columns = db.select('PRAGMA table_info(cookie)').map((row) => row['name'].toString()).toSet();
      for (final account in payload.accounts) {
        final uid = account['uid'];
        final present = credentialColumns.keys.where((c) => columns.contains(c) && account.containsKey(c)).toList();
        if (uid == null || present.isEmpty) {
          continue;
        }
        db.execute('UPDATE cookie SET ${present.map((c) => '$c = ?').join(', ')} WHERE uid = ?', [
          ...present.map((c) => account[c]),
          uid,
        ]);
        restored += db.updatedRows;
      }
    }
    if (hasTable(db, 'settings')) {
      for (final entry in payload.loginSettings.entries) {
        final value = entry.value;
        if (!loginSettings.contains(entry.key) || value == null) {
          continue;
        }
        final column = value is int ? 'int_value' : 'string_value';
        db.execute('INSERT OR REPLACE INTO settings (name, $column) VALUES (?, ?)', [entry.key, value]);
      }
    }
    return restored;
  }

  /// Whether [db] carries encrypted account logins, see [secretsTable].
  static bool hasSecrets(Database db) =>
      hasTable(db, secretsTable) && db.select('SELECT 1 FROM $secretsTable WHERE id = 1').isNotEmpty;

  /// Whether the backup [file] carries encrypted account logins. False for anything that is not a readable database.
  Future<bool> containsSecrets(File file) async {
    try {
      final db = sqlite3.open(file.path, mode: OpenMode.readOnly);
      try {
        return hasSecrets(db);
      } finally {
        db.dispose();
      }
    } on SqliteException {
      return false;
    }
  }

  /// Decrypt the account logins of the backup [file] with [password].
  ///
  /// The file is opened read-only and nothing else is touched, so this can run before an import is committed to.
  /// Throws [BackupSecretsPasswordException] when the password is wrong (the authentication tag does not verify) or
  /// the secrets were written in a form this app does not read; [ArgumentError] when the file has no secrets.
  Future<BackupSecretsPayload> unlockSecrets(File file, {required String password}) async {
    final Row row;
    final db = sqlite3.open(file.path, mode: OpenMode.readOnly);
    try {
      if (!hasSecrets(db)) {
        throw ArgumentError('backup has no encrypted account logins');
      }
      row = db
          .select('SELECT version, kdf, iterations, salt, nonce, mac, ciphertext FROM $secretsTable WHERE id = 1')
          .first;
    } finally {
      db.dispose();
    }
    final iterations = row['iterations'];
    if (row['version'] != _secretsVersion || row['kdf'] != _kdfName || iterations is! int || iterations < 1) {
      warning('backup secrets use version ${row['version']} kdf ${row['kdf']}, not supported');
      throw const BackupSecretsPasswordException(unsupported: true);
    }
    final key = await _deriveKey(password, row['salt'] as Uint8List, iterations);
    final List<int> clear;
    try {
      clear = await AesGcm.with256bits().decrypt(
        SecretBox(row['ciphertext'] as Uint8List, nonce: row['nonce'] as Uint8List, mac: Mac(row['mac'] as Uint8List)),
        secretKey: key,
        aad: _aad,
      );
    } on SecretBoxAuthenticationError {
      warning('backup secrets: wrong password');
      throw const BackupSecretsPasswordException();
    }
    final payload = BackupSecretsPayload.fromJson(jsonDecode(utf8.decode(clear)) as Map<String, dynamic>);
    info('unlocked the logins of ${payload.accountCount} accounts from the backup');
    return payload;
  }

  Future<_SealedSecrets> _seal(BackupSecretsPayload payload, String password) async {
    final salt = _randomBytes(_saltLength);
    final key = await _deriveKey(password, salt, kdfIterations);
    final algorithm = AesGcm.with256bits();
    final nonce = algorithm.newNonce();
    final box = await algorithm.encrypt(
      utf8.encode(jsonEncode(payload.toJson())),
      secretKey: key,
      nonce: nonce,
      aad: _aad,
    );
    return _SealedSecrets(
      iterations: kdfIterations,
      salt: salt,
      nonce: nonce,
      mac: box.mac.bytes,
      cipherText: box.cipherText,
    );
  }

  /// PBKDF2 is pure Dart and takes about a second on a phone; run it off the UI isolate so the dialogs stay live.
  static Future<SecretKey> _deriveKey(String password, List<int> salt, int iterations) async {
    final nonce = List<int>.unmodifiable(salt);
    final bytes = await Isolate.run(() async {
      final key = await Pbkdf2(
        macAlgorithm: Hmac.sha256(),
        iterations: iterations,
        bits: 256,
      ).deriveKeyFromPassword(password: password, nonce: nonce);
      return key.extractBytes();
    });
    return SecretKey(bytes);
  }

  static List<int> _randomBytes(int length) {
    final random = Random.secure();
    return List<int>.generate(length, (_) => random.nextInt(256));
  }

  static void _writeSecrets(Database db, _SealedSecrets sealed) {
    db
      ..execute('DROP TABLE IF EXISTS $secretsTable')
      ..execute(
        'CREATE TABLE $secretsTable (id INTEGER PRIMARY KEY, version INTEGER NOT NULL, kdf TEXT NOT NULL, '
        'iterations INTEGER NOT NULL, salt BLOB NOT NULL, nonce BLOB NOT NULL, mac BLOB NOT NULL, '
        'ciphertext BLOB NOT NULL)',
      )
      ..execute(
        'INSERT INTO $secretsTable (id, version, kdf, iterations, salt, nonce, mac, ciphertext) '
        'VALUES (1, ?, ?, ?, ?, ?, ?, ?)',
        [
          _secretsVersion,
          _kdfName,
          sealed.iterations,
          Uint8List.fromList(sealed.salt),
          Uint8List.fromList(sealed.nonce),
          Uint8List.fromList(sealed.mac),
          Uint8List.fromList(sealed.cipherText),
        ],
      );
  }

  /// Remove the cache path records from [db], see [cachePathTables].
  static void stripCachePaths(Database db) {
    for (final table in cachePathTables) {
      if (hasTable(db, table)) {
        db.execute('DELETE FROM $table');
      }
    }
  }

  /// Remove the offline copies of forum pages from [db], see [offlineCopyTables].
  static void stripOfflineCopies(Database db) {
    for (final table in offlineCopyTables) {
      if (hasTable(db, table)) {
        db.execute('DELETE FROM $table');
      }
    }
  }

  /// Whether [db] has a table named [name].
  static bool hasTable(Database db, String name) =>
      db.select("SELECT 1 FROM sqlite_master WHERE type = 'table' AND name = ?", [name]).isNotEmpty;

  /// Check whether [file] is a backup this app can import.
  ///
  /// The file is opened read-only and never modified. It passes when it is a SQLite database, `PRAGMA integrity_check`
  /// answers `ok`, the schema version is between 1 and [currentSchemaVersion] (older versions are migrated by the app on
  /// the next start, newer ones can not be), the schema holds nothing this app does not create
  /// ([unexpectedSchemaObject]) and the tables and columns this app relies on exist.
  Future<BackupValidation> validate(File file, {required int currentSchemaVersion}) async {
    final List<int> head;
    try {
      if (!file.existsSync()) {
        return const BackupValidation.failed(BackupProblem.unreadable, 'file not found');
      }
      final raf = await file.open();
      try {
        head = await raf.read(16);
      } finally {
        await raf.close();
      }
    } on FileSystemException catch (e) {
      // The detail goes to the log: the path of the file picked stays out of it.
      return BackupValidation.failed(BackupProblem.unreadable, errorWithoutQuote(e));
    }
    if (head.length < 16 || String.fromCharCodes(head) != _sqliteMagic) {
      return const BackupValidation.failed(BackupProblem.notSqlite, 'header mismatch');
    }

    Database db;
    try {
      db = sqlite3.open(file.path, mode: OpenMode.readOnly);
    } on SqliteException catch (e) {
      return BackupValidation.failed(BackupProblem.corrupted, e.message);
    }
    try {
      final integrity = db.select('PRAGMA integrity_check');
      final verdict = integrity.isEmpty ? null : integrity.first.columnAt(0)?.toString();
      if (verdict != 'ok') {
        return BackupValidation.failed(BackupProblem.corrupted, 'integrity_check: ${verdict ?? 'no answer'}');
      }
      final version = db.userVersion;
      if (version < 1) {
        return BackupValidation.failed(BackupProblem.invalidVersion, 'user_version=$version');
      }
      if (version > currentSchemaVersion) {
        return BackupValidation.failed(BackupProblem.newerSchema, 'user_version=$version > $currentSchemaVersion');
      }
      final tables = db
          .select("SELECT name FROM sqlite_master WHERE type = 'table'")
          .map((row) => row.columnAt(0).toString())
          .toSet();
      final missingTables = requiredTables.where((t) => !tables.contains(t)).toList();
      if (missingTables.isNotEmpty) {
        return BackupValidation.failed(BackupProblem.missingTables, 'tables: ${missingTables.join(', ')}');
      }
      final settingsColumns = db.select('PRAGMA table_info(settings)').map((row) => row['name'].toString()).toSet();
      final missingColumns = requiredSettingsColumns.where((c) => !settingsColumns.contains(c)).toList();
      if (missingColumns.isNotEmpty) {
        return BackupValidation.failed(BackupProblem.missingTables, 'settings columns: ${missingColumns.join(', ')}');
      }
      final unexpected = unexpectedSchemaObject(db);
      if (unexpected != null) {
        return BackupValidation.failed(BackupProblem.unexpectedObjects, unexpected);
      }
      return BackupValidation.ok(version);
    } on SqliteException catch (e) {
      return BackupValidation.failed(BackupProblem.corrupted, e.message);
    } finally {
      db.dispose();
    }
  }

  /// Replace the app database [target] with the backup [source].
  ///
  /// The caller must have closed the database connection. Steps:
  ///
  /// 1. Copy the source next to [target] and [validate] that copy (the checked file is the one installed, a source
  ///    changed meanwhile can not slip through); an invalid file changes nothing ([BackupInvalidException]).
  /// 2. Remove credentials and cache path records from the import copy.
  /// 3. Copy the current database to `target.bak` and remove stale journal files.
  /// 4. Move the import copy into place and [validate] the result (plus [verify], if given).
  /// 5. When step 4 fails, put the copy from step 3 back ([BackupReplaceException] with `restored: true`).
  ///
  /// The `.bak` copy holds the logins of the replaced database: it is deleted once the import succeeded or the
  /// previous database is back in place. When putting it back failed it is the only copy left: it is renamed with
  /// [keptSuffix], which neither [deleteLeftovers] nor a later import touches.
  ///
  /// [secrets], obtained with [unlockSecrets], are written back into the import copy in step 2 so the accounts are
  /// logged in after the import; [secretsTable] is dropped from the copy either way.
  Future<BackupValidation> replaceDatabase({
    required File target,
    required File source,
    required int currentSchemaVersion,
    Future<bool> Function(File replaced)? verify,
    BackupSecretsPayload? secrets,
  }) async {
    final importCopy = File('${target.path}$importSuffix');
    final previous = File('${target.path}$backupSuffix');
    // Until the import copy is moved into place the database is untouched: nothing to put back.
    var replaced = false;
    try {
      try {
        await source.copy(importCopy.path);
      } on FileSystemException catch (e) {
        // Its message names the copy it was to make, next to the database (under the home directory).
        final failed = BackupValidation.failed(BackupProblem.unreadable, errorWithoutQuote(e));
        warning('refuse to import backup: $failed');
        throw BackupInvalidException(failed);
      }
      final check = await validate(importCopy, currentSchemaVersion: currentSchemaVersion);
      if (!check.ok) {
        warning('refuse to import backup: $check');
        throw BackupInvalidException(check);
      }

      final db = sqlite3.open(importCopy.path);
      try {
        stripCredentials(db);
        stripCachePaths(db);
        stripOfflineCopies(db);
        keepDeviceSettings(db, deviceId: LoginDeviceIdentity.id);
        if (secrets != null) {
          final restored = applyCredentials(db, secrets);
          info('restored the logins of $restored accounts into the import copy');
        }
        db
          ..execute('DROP TABLE IF EXISTS $secretsTable')
          // Installed as one file: a backup in WAL mode (a copy of a database file made by hand) would bring its
          // `-wal` and `-shm` along. The app sets its own mode when it opens the database.
          ..select('PRAGMA journal_mode = DELETE')
          ..execute('VACUUM');
      } finally {
        db.dispose();
      }

      if (target.existsSync()) {
        // The copy must hold the last writes too: they are in `-wal` until a checkpoint.
        _foldWal(target);
        await target.copy(previous.path);
      }
      // What is left of them belongs to the replaced database: sqlite would apply a stale `-wal` to the new file.
      for (final suffix in sidecarSuffixes) {
        final stale = File('${target.path}$suffix');
        if (stale.existsSync()) {
          await stale.delete();
        }
      }
      replaced = true;
      await importCopy.rename(target.path);

      final result = await validate(target, currentSchemaVersion: currentSchemaVersion);
      final verified = result.ok && (verify == null || await verify(target));
      if (!verified) {
        final restored = await _restore(previous, target);
        error('imported database failed verification ($result), restored=$restored');
        throw BackupReplaceException('verification failed: $result', restored: restored);
      }
      await _deleteQuietly(previous);
      info('imported database backup (schema v${result.schemaVersion})');
      return result;
    } on FileSystemException catch (e) {
      final restored = replaced ? await _restore(previous, target) : target.existsSync();
      if (!replaced) {
        await _deleteQuietly(previous);
      }
      final told = errorWithoutQuote(e);
      error('failed to replace database: $told, restored=$restored');
      throw BackupReplaceException(told, restored: restored);
    } finally {
      await _deleteQuietly(importCopy);
      await _deleteSidecars(importCopy);
    }
  }

  /// Suffix of the copy of a backup being prepared for import next to the database.
  static const importSuffix = '.import.tmp';

  /// Suffix a `.bak` copy that could not be put back is renamed with: it is then the only copy of the data, neither
  /// [deleteLeftovers] nor a later import touches it (the user can still recover it by hand). A rename needs no
  /// space, the likely reason the copy back failed.
  static const keptSuffix = '.kept';

  /// Age after which an import or export copy is surely no longer being written, see [deleteLeftovers].
  static const staleCopyAge = Duration(hours: 1);

  /// Delete what an import or export interrupted by the end of the app left next to [databaseFile]: the copy of the
  /// replaced database (`.bak`, it holds the logins of then), and import and export copies older than
  /// [staleCopyAge] (the automatic WebDAV backup of the background isolate may be writing a newer one). The `.bak`
  /// copy stays while there is no database to fall back from; one that could not be put back was renamed
  /// ([keptSuffix]) and stays. Never throws.
  static Future<void> deleteLeftovers(File databaseFile, {DateTime? now}) async {
    try {
      final dir = databaseFile.parent;
      if (!dir.existsSync()) {
        return;
      }
      final base = databaseFile.uri.pathSegments.last;
      final exportPrefix = '$base.export-';
      await for (final entity in dir.list(followLinks: false)) {
        if (entity is! File) {
          continue;
        }
        final fileName = entity.uri.pathSegments.last;
        // The `-wal`, `-shm` and `-journal` of a copy go with it; those of the database itself are never matched.
        final suffix = sidecarSuffixes.where(fileName.endsWith).firstOrNull ?? '';
        final name = fileName.substring(0, fileName.length - suffix.length);
        final copy = name == '$base$importSuffix' || (name.startsWith(exportPrefix) && name.endsWith('.tmp'));
        final leftover =
            (copy && (now ?? DateTime.now()).difference(entity.lastModifiedSync()) > staleCopyAge) ||
            (name == '$base$backupSuffix' && databaseFile.existsSync());
        if (leftover) {
          await _deleteQuietly(entity);
          talker.info('backup: deleted the leftover $fileName');
        }
      }
    } on Object catch (e) {
      talker.warning('backup: can not delete leftovers: ${errorWithoutQuote(e)}');
    }
  }

  static Future<void> _deleteQuietly(File file) async {
    try {
      if (file.existsSync()) {
        await file.delete();
      }
    } on FileSystemException catch (e) {
      // The name alone: the folder of the database is under the home directory.
      talker.warning('backup: can not delete ${file.uri.pathSegments.last}: ${errorWithoutQuote(e)}');
    }
  }

  /// Put [previous] back as [target] and delete it; false (and [previous] kept) when that failed.
  ///
  /// When it failed [previous] is the only copy of the data left: it is renamed out of the way ([keptSuffix]).
  Future<bool> _restore(File previous, File target) async {
    if (!previous.existsSync()) {
      return false;
    }
    try {
      // Those of the database that failed: never applied to the one put back.
      await _deleteSidecars(target);
      await previous.copy(target.path);
      await _deleteQuietly(previous);
      return true;
    } on FileSystemException catch (e) {
      error('failed to restore previous database: ${errorWithoutQuote(e)}');
      try {
        final kept = File('${previous.path}$keptSuffix');
        final name = kept.existsSync() ? '${kept.path}-${DateTime.now().microsecondsSinceEpoch}' : kept.path;
        await previous.rename(name);
        // Its name tells where: next to the database, whose folder (under the home directory) is not logged.
        error('the previous database is kept as ${File(name).uri.pathSegments.last}');
      } on FileSystemException catch (e) {
        error('failed to keep the previous database apart: ${errorWithoutQuote(e)}');
      }
      return false;
    }
  }
}
