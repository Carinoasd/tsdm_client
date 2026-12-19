import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:path_provider/path_provider.dart';
import 'package:tsdm_client/features/bgmmusic/utils/music_logic.dart';
import 'package:tsdm_client/instance.dart';
import 'package:tsdm_client/utils/logger.dart';

/// What an account chose on the music walls and keeps across runs: the view, the order and an editor's manage mode,
/// as the plugin's page keeps them in the browser (music.js `store('view')`, `store('sort')`, `store('manage')`).
final class BgmMusicChoices {
  /// Constructor.
  const BgmMusicChoices({
    this.view = BgmMusicView.release,
    this.sort = BgmMusicSort.recent,
    this.manage = false,
  });

  /// The view of the walls.
  final BgmMusicView view;

  /// The order of the walls.
  final BgmMusicSort sort;

  /// Whether the manage mode is on (it shows only where the account may edit).
  final bool manage;
}

/// The music wall choices of each account ([BgmMusicChoices]), kept on this device: a file per account
/// (`bgmmusic_wall/<uid>.json` in the app's support directory), never read for another account. A guest (uid 0) keeps
/// nothing.
///
/// The sibling of the anime index's `BgmIndexWallChoicesStore`, written the same way: not in the settings, which are
/// backed up and synced (these are a convenience of this device); one queue in the order asked, so a read sees every
/// write asked before it; a write goes into a temporary file renamed over the old one. A file of another
/// [formatVersion] or account, or that does not parse, gives the defaults (replaced at the next write). A failure is
/// logged by its type alone: the message of an error of the files names their path.
final class BgmMusicChoicesStore with LoggerMixin {
  /// Constructor. The files live in [directory] (`bgmmusic_wall` in the app's support directory by default).
  BgmMusicChoicesStore({Future<Directory> Function()? directory}) : _directory = directory ?? _dir;

  /// A store keeping its files in memory (tests of the pages: no file work between the frames). A read waits for
  /// [beforeRead] when given, as a file read on a slow disk does.
  @visibleForTesting
  BgmMusicChoicesStore.memory({Future<void> Function()? beforeRead})
    : _directory = null,
      _memory = {},
      _beforeRead = beforeRead;

  /// The store of the app: the one registered at start (`initProviders`), which forgets an account removed from this
  /// device (`StorageProvider`). Null when none is registered (tests of other features, which never set up files or
  /// the log): nothing is kept or forgotten then. The walls' tests set one, usually a [BgmMusicChoicesStore.memory].
  static BgmMusicChoicesStore? get app =>
      _app ?? (getIt.isRegistered<BgmMusicChoicesStore>() ? getIt.get<BgmMusicChoicesStore>() : null);

  /// Set by the walls' tests (through `BgmMusicMemory.store`); null goes back to the registered one.
  static set app(BgmMusicChoicesStore? value) => _app = value;

  static BgmMusicChoicesStore? _app;

  static Future<Directory> _dir() async =>
      Directory('${(await getApplicationSupportDirectory()).path}${Platform.pathSeparator}bgmmusic_wall');

  /// Version of the files.
  static const formatVersion = 1;

  /// Where the files are, null for a store in memory.
  final Future<Directory> Function()? _directory;

  /// The files of a store in memory, by account.
  Map<int, String>? _memory;

  Future<void> Function()? _beforeRead;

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
        warning('bgmmusic wall choices: failed to $what (${e.runtimeType})');
        done.complete(fallback);
      }
    });
    return done.future;
  }

  Future<File> _fileOf(int uid) async => File('${(await _directory!()).path}${Platform.pathSeparator}$uid.json');

  Future<String?> _read(int uid) async {
    if (_memory case final memory?) {
      await _beforeRead?.call();
      return memory[uid];
    }
    final file = await _fileOf(uid);
    return file.existsSync() ? file.readAsString() : null;
  }

  Future<void> _write(int uid, String text) async {
    if (_memory case final memory?) {
      memory[uid] = text;
      return;
    }
    final file = await _fileOf(uid);
    await file.parent.create(recursive: true);
    // Never a half-written file: the new text replaces the old one in one rename.
    final temp = File('${file.path}.tmp');
    await temp.writeAsString(text, flush: true);
    await temp.rename(file.path);
  }

  Future<void> _delete(int uid) async {
    if (_memory case final memory?) {
      memory.remove(uid);
      return;
    }
    final file = await _fileOf(uid);
    if (file.existsSync()) {
      await file.delete();
    }
  }

  /// The choices of [uid], null when none are kept (a guest, nothing chosen yet, a file that could not be read).
  Future<BgmMusicChoices?> load(int uid) {
    if (uid <= 0) {
      return Future.value();
    }
    return _run('read', null, () async {
      final text = await _read(uid);
      if (text == null) {
        return null;
      }
      final Object? saved;
      try {
        saved = jsonDecode(text);
      } on FormatException {
        // Its message quotes the text: not logged.
        warning('bgmmusic wall choices: a file that does not parse not read');
        return null;
      }
      if (saved is! Map<String, dynamic> || saved['v'] != formatVersion || saved['uid'] != uid) {
        warning('bgmmusic wall choices: a file of another format or account not read');
        return null;
      }
      return BgmMusicChoices(
        view: BgmMusicView.values.asNameMap()[saved['view']] ?? BgmMusicView.release,
        sort: BgmMusicSort.values.asNameMap()[saved['sort']] ?? BgmMusicSort.recent,
        manage: saved['manage'] == true,
      );
    });
  }

  /// Keep [choices] for [uid]; nothing for a guest.
  Future<void> save(int uid, BgmMusicChoices choices) {
    if (uid <= 0) {
      return Future.value();
    }
    return _run(
      'write',
      null,
      () => _write(
        uid,
        jsonEncode({
          'v': formatVersion,
          'uid': uid,
          'view': choices.view.name,
          'sort': choices.sort.name,
          'manage': choices.manage,
        }),
      ),
    );
  }

  /// Delete the file of [uid]: the account was removed from this device. Queued after every read and write asked
  /// before, so a write still on its way cannot bring the file back.
  Future<void> forget(int uid) {
    if (uid <= 0) {
      return Future.value();
    }
    return _run('forget an account', null, () => _delete(uid));
  }
}

/// What the member chose on the music walls: the view, the order, and the manage mode of an editor.
///
/// All three are the account's: kept on this device across runs ([store], as the plugin's page keeps them in the
/// browser), brought back when a page of the music index opens for the account ([restore]), and set back to the
/// defaults when one opens for another account.
abstract final class BgmMusicMemory {
  /// Where the choices of each account are kept: [BgmMusicChoicesStore.app], set by the tests. Null when no store is
  /// registered: the choices then last for the run only.
  static BgmMusicChoicesStore? get store => BgmMusicChoicesStore.app;

  @visibleForTesting
  static set store(BgmMusicChoicesStore? value) => BgmMusicChoicesStore.app = value;

  static BgmMusicView _view = BgmMusicView.release;
  static BgmMusicSort _sort = BgmMusicSort.recent;
  static bool _manage = false;

  /// The account the choices are of, null before a page opened (a choice made then is adopted by the first account
  /// a page opens for; the tests set them so).
  static int? _owner;

  /// Counts the choices made, so that a file read after the member chose does not undo the choice.
  static int _changes = 0;

  /// The view of the walls.
  static BgmMusicView get view => _view;

  static set view(BgmMusicView value) {
    _view = value;
    _changed();
  }

  /// The order of the walls.
  static BgmMusicSort get sort => _sort;

  static set sort(BgmMusicSort value) {
    _sort = value;
    _changed();
  }

  /// Whether an editor's manage mode is on (music.js `manage`).
  static bool get manage => _manage;

  static set manage(bool value) {
    _manage = value;
    _changed();
  }

  static void _changed() {
    _changes++;
    if ((_owner, store) case (final uid?, final kept?) when uid > 0) {
      unawaited(kept.save(uid, BgmMusicChoices(view: _view, sort: _sort, manage: _manage)));
    }
  }

  /// A page of the music index opens for account [uid] (0 for a guest, who keeps the choices for the run only): the
  /// choices of another account are set back to the defaults, then those kept for [uid] are read, unless the choices
  /// are [uid]'s already. True when the choices changed after the read, for the page to show them.
  static Future<bool> restore(int uid) async {
    if (_owner == uid) {
      return false;
    }
    final before = _owner;
    _owner = uid;
    if (before != null) {
      _view = BgmMusicView.release;
      _sort = BgmMusicSort.recent;
      _manage = false;
    }
    final changes = _changes;
    final kept = await store?.load(uid);
    // Another account since, or a choice made meanwhile: newer than what was kept.
    if (kept == null || _owner != uid || _changes != changes) {
      return false;
    }
    if (kept.view == _view && kept.sort == _sort && kept.manage == _manage) {
      return false;
    }
    _view = kept.view;
    _sort = kept.sort;
    _manage = kept.manage;
    return true;
  }

  /// Forget the choices of the run (not those kept in [store]), for the tests.
  @visibleForTesting
  static void reset() {
    _view = BgmMusicView.release;
    _sort = BgmMusicSort.recent;
    _manage = false;
    _owner = null;
    _changes = 0;
  }
}
