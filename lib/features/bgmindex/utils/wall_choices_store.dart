import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:path_provider/path_provider.dart';
import 'package:tsdm_client/features/bgmindex/utils/wall_logic.dart';
import 'package:tsdm_client/instance.dart';
import 'package:tsdm_client/utils/logger.dart';

/// What an account chose on the poster walls and keeps across runs: the order and an editor's manage mode, as the
/// plugin's page keeps them in the browser (app.js `store('sort')`, `store('editing')`).
final class BgmIndexWallChoices {
  /// Constructor.
  const BgmIndexWallChoices({this.sort = BgmIndexSort.recent, this.manage = false});

  /// The order of the walls.
  final BgmIndexSort sort;

  /// Whether the manage mode is on (it shows only where the account may edit).
  final bool manage;
}

/// The wall choices of each account ([BgmIndexWallChoices]), kept on this device: a file per account
/// (`bgmindex_wall/<uid>.json` in the app's support directory), never read for another account. A guest (uid 0) keeps
/// nothing.
///
/// Not in the settings, which are backed up and synced: these are a convenience of this device. Written as
/// `FormPostLastValuesStore` writes its files: one queue in the order asked, so a read sees every write asked before
/// it; a write goes into a temporary file renamed over the old one. A file of another [formatVersion] or account, or
/// that does not parse, gives the defaults (replaced at the next write). A failure is logged by its type alone: the
/// message of an error of the files names their path.
final class BgmIndexWallChoicesStore with LoggerMixin {
  /// Constructor. The files live in [directory] (`bgmindex_wall` in the app's support directory by default).
  BgmIndexWallChoicesStore({Future<Directory> Function()? directory}) : _files = _DirectoryFiles(directory ?? _dir);

  /// A store keeping its files in memory (tests of the pages: no file work between the frames). A read waits for
  /// [beforeRead] when given, as a file read on a slow disk does.
  @visibleForTesting
  BgmIndexWallChoicesStore.memory({Future<void> Function()? beforeRead}) : _files = _MemoryFiles(beforeRead);

  /// The store of the app: the one registered at start (`initProviders`), whose files the poster walls read and write
  /// and which forgets an account removed from this device (`StorageProvider`). Null when none is registered (tests of
  /// other features, which never set up files or the log): nothing is kept or forgotten then, as for
  /// `FormPostLastValuesStore.app`. The walls' tests set one, usually a [BgmIndexWallChoicesStore.memory].
  static BgmIndexWallChoicesStore? get app =>
      _app ?? (getIt.isRegistered<BgmIndexWallChoicesStore>() ? getIt.get<BgmIndexWallChoicesStore>() : null);

  /// Set by the walls' tests (through `BgmIndexWallMemory.store`); null goes back to the registered one.
  static set app(BgmIndexWallChoicesStore? value) => _app = value;

  static BgmIndexWallChoicesStore? _app;

  static Future<Directory> _dir() async =>
      Directory('${(await getApplicationSupportDirectory()).path}${Platform.pathSeparator}bgmindex_wall');

  /// Version of the files.
  static const formatVersion = 1;

  final _Files _files;

  /// The end of the queue, null before the first read or write (made then, in the zone of its caller).
  Future<void>? _queue;

  /// Completes once every read and write asked so far is done.
  @visibleForTesting
  Future<void> get pending => _queue ?? Future<void>.value();

  Future<T> _run<T>(String what, T fallback, Future<T> Function() op) {
    final done = Completer<T>();
    _queue = (_queue ?? Future<void>.value()).then((_) async {
      try {
        done.complete(await op());
      } on Object catch (e) {
        warning('bgmindex wall choices: failed to $what (${e.runtimeType})');
        done.complete(fallback);
      }
    });
    return done.future;
  }

  /// The choices of [uid], null when none are kept (a guest, nothing chosen yet, a file that could not be read).
  Future<BgmIndexWallChoices?> load(int uid) {
    if (uid <= 0) {
      return Future.value();
    }
    return _run('read', null, () async {
      final text = await _files.read(uid);
      if (text == null) {
        return null;
      }
      final Object? saved;
      try {
        saved = jsonDecode(text);
      } on FormatException {
        // Its message quotes the text: not logged.
        warning('bgmindex wall choices: a file that does not parse not read');
        return null;
      }
      if (saved is! Map<String, dynamic> || saved['v'] != formatVersion || saved['uid'] != uid) {
        warning('bgmindex wall choices: a file of another format or account not read');
        return null;
      }
      return BgmIndexWallChoices(
        sort: BgmIndexSort.values.asNameMap()[saved['sort']] ?? BgmIndexSort.recent,
        manage: saved['manage'] == true,
      );
    });
  }

  /// Keep [choices] for [uid]; nothing for a guest.
  Future<void> save(int uid, BgmIndexWallChoices choices) {
    if (uid <= 0) {
      return Future.value();
    }
    return _run(
      'write',
      null,
      () => _files.write(
        uid,
        jsonEncode({'v': formatVersion, 'uid': uid, 'sort': choices.sort.name, 'manage': choices.manage}),
      ),
    );
  }

  /// Delete the file of [uid]: the account was removed from this device. Queued after every read and write asked
  /// before, so a write still on its way cannot bring the file back.
  Future<void> forget(int uid) {
    if (uid <= 0) {
      return Future.value();
    }
    return _run('forget an account', null, () => _files.delete(uid));
  }
}

/// Where the file of each account is kept.
abstract interface class _Files {
  Future<String?> read(int uid);

  Future<void> write(int uid, String text);

  Future<void> delete(int uid);
}

/// `<uid>.json` in a directory, each write into a temporary file renamed over the old one.
final class _DirectoryFiles implements _Files {
  _DirectoryFiles(this._directory);

  final Future<Directory> Function() _directory;

  Future<File> _fileOf(int uid) async {
    final dir = await _directory();
    return File('${dir.path}${Platform.pathSeparator}$uid.json');
  }

  @override
  Future<String?> read(int uid) async {
    final file = await _fileOf(uid);
    return file.existsSync() ? file.readAsString() : null;
  }

  @override
  Future<void> write(int uid, String text) async {
    final file = await _fileOf(uid);
    await file.parent.create(recursive: true);
    final temp = File('${file.path}.tmp');
    await temp.writeAsString(text, flush: true);
    await temp.rename(file.path);
  }

  @override
  Future<void> delete(int uid) async {
    final file = await _fileOf(uid);
    if (file.existsSync()) {
      await file.delete();
    }
  }
}

/// The files in memory.
final class _MemoryFiles implements _Files {
  _MemoryFiles(this._beforeRead);

  final Future<void> Function()? _beforeRead;

  final _files = <int, String>{};

  @override
  Future<String?> read(int uid) async {
    await _beforeRead?.call();
    return _files[uid];
  }

  @override
  Future<void> write(int uid, String text) async => _files[uid] = text;

  @override
  Future<void> delete(int uid) async => _files.remove(uid);
}
