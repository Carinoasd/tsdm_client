import 'dart:async';
import 'dart:convert';
import 'dart:io' if (dart.libaray.js) 'package:web/web.dart';

import 'package:flutter/widgets.dart';
import 'package:path_provider/path_provider.dart';
import 'package:tsdm_client/extensions/string.dart';
import 'package:tsdm_client/features/local_draft/models/local_draft.dart';
import 'package:tsdm_client/features/local_draft/utils/draft_text.dart';
import 'package:tsdm_client/instance.dart';
import 'package:tsdm_client/utils/logger.dart';

/// Something holding text not written to the store yet (the autosaver of an editor): told to write it now when the app
/// goes to the background, where it may be closed without notice.
// An interface the autosavers implement, not a callback: the store keeps them in a set.
// ignore: one_member_abstracts
abstract interface class DraftFlusher {
  /// Write what is held now.
  void flush();
}

/// The drafts the editors did not send, kept on this device: one file per account (`drafts/<uid>.json` in the app's
/// support directory), never shown to another account.
///
/// Why files and not the database: the drafts are written every few seconds while typing, are read by one page at a
/// time and belong to one account each; a file per account keeps them out of the schema of the database (no migration,
/// nothing to sync with the background service), and forgetting an account is deleting its file. They live in the
/// support directory, not the cache: the system never clears it on its own.
///
/// Every read and write runs in one queue, in the order asked, so a read sees every write asked before it. A write
/// goes into a temporary file renamed over the old one: a crash leaves the previous file, never half of one. At most
/// [maxDrafts] drafts are kept for an account, the oldest go first; a file of another [formatVersion] or that does not
/// parse is no draft (and is replaced at the next write).
final class LocalDraftStore with LoggerMixin {
  /// Constructor.
  ///
  /// The files live in [directory] (`drafts` in the app's support directory by default).
  LocalDraftStore({Future<Directory> Function()? directory, this.maxDrafts = defaultMaxDrafts})
    : _files = _DirectoryDraftFiles(directory ?? _defaultDirectory);

  /// A store keeping its files in memory (tests of the pages using it: no file work between the frames).
  @visibleForTesting
  LocalDraftStore.memory({this.maxDrafts = defaultMaxDrafts}) : _files = _MemoryDraftFiles();

  /// The app's store, null when none is registered (tests of other features): nothing is kept then.
  static LocalDraftStore? get app => getIt.isRegistered<LocalDraftStore>() ? getIt.get<LocalDraftStore>() : null;

  static Future<Directory> _defaultDirectory() async =>
      Directory('${(await getApplicationSupportDirectory()).path}${Platform.pathSeparator}drafts');

  /// Version of the files.
  static const formatVersion = 1;

  /// How many drafts an account keeps by default.
  static const defaultMaxDrafts = 100;

  /// How many drafts an account keeps: the oldest go when there are more.
  final int maxDrafts;

  final _DraftFiles _files;

  /// The drafts of each account read so far, by key.
  final _accounts = <int, Map<String, LocalDraft>>{};

  /// Accounts whose file could not be read and was set aside since [takeSetAside] last asked.
  final _setAside = <int>{};

  /// Whether the file of [uid] was set aside (unreadable, another format or account) since this was last asked: its
  /// drafts read as none, which is no deletion of them (the cross-device sync then starts over for the account).
  bool takeSetAside(int uid) => _setAside.remove(uid);

  /// Accounts removed from the device ([forget]): a late write of an editor still open is refused, until the account
  /// reads its drafts again (it logged in again).
  final _forgotten = <int>{};

  /// A draft the list asked the editor of its target to offer next ([preferNext]), by account.
  final _preferred = <int, LocalDraftKey>{};

  /// Let the next editor of the target of [key] for [uid] offer that very draft (a draft kept aside, opened from the
  /// list) instead of the newest one of the target.
  void preferNext(int uid, LocalDraftKey key) => _preferred[uid] = key;

  /// The draft asked for by [preferNext] when [test] accepts its target, taken (asked once).
  LocalDraftKey? takePreferred(int uid, bool Function(LocalDraftKey key) test) {
    final key = _preferred[uid];
    if (key == null || !test(key.target)) {
      return null;
    }
    _preferred.remove(uid);
    return key;
  }

  /// The end of the queue, null before the first read or write (made then, in the zone of its caller).
  Future<void>? _queue;

  final _changes = StreamController<int>.broadcast();

  /// The account whose drafts changed, after every write.
  Stream<int> get changes => _changes.stream;

  final _writeFailures = StreamController<int>.broadcast();

  /// The account whose drafts could not be written to the device (the disk full, no permission, the storage removed):
  /// the drafts it holds in memory stay listed and offered, but are lost when the app is closed. Told at every failed
  /// write: each editor decides itself how often to tell the user (`DraftAutosaver.writeFailures`), as one told here
  /// only once would leave silent every editor opened after a failure nobody was shown (the flush of an editor
  /// closing, a write from the draft list).
  Stream<int> get writeFailures => _writeFailures.stream;

  final _arrived = StreamController<({int uid, LocalDraftKey key})>.broadcast();

  /// A draft kept by no editor arrived ([announceArrived]): an editor open on its target offers it.
  Stream<({int uid, LocalDraftKey key})> get arrived => _arrived.stream;

  /// Whether something still listens to [arrived] (tests: an editor whose page is gone listens no more).
  @visibleForTesting
  bool get arrivedListened => _arrived.hasListener;

  /// Tell the editors that the draft of [uid] under [key] was just written by no editor (the text of a reply typed in
  /// a notification that was not sent): one open on its target offers it as it offers a draft found when it opened,
  /// never in place of what it holds. Call once the draft is written.
  void announceArrived(int uid, LocalDraftKey key) {
    if (!_arrived.isClosed) {
      _arrived.add((uid: uid, key: key));
    }
  }

  /// Completes once every read and write asked so far is done.
  @visibleForTesting
  Future<void> get pendingWrites => _queue ?? Future<void>.value();

  final _flushers = <DraftFlusher>{};
  AppLifecycleListener? _lifecycle;

  /// Let [flusher] write what it holds when the app goes to the background, until [unregister]ed.
  void register(DraftFlusher flusher) {
    _flushers.add(flusher);
    _lifecycle ??= AppLifecycleListener(onHide: flushAll, onPause: flushAll, onDetach: flushAll);
  }

  /// Undo [register].
  void unregister(DraftFlusher flusher) => _flushers.remove(flusher);

  /// Ask every registered flusher to write what it holds now.
  void flushAll() {
    for (final flusher in List.of(_flushers)) {
      try {
        flusher.flush();
      } on Object catch (e, st) {
        handleRaw(e, st);
      }
    }
  }

  /// Run [op] after everything asked before, its error logged (the value is then [fallback]).
  Future<T> _run<T>(String what, T fallback, Future<T> Function() op) {
    final done = Completer<T>();
    _queue = (_queue ?? Future<void>.value()).then((_) async {
      try {
        done.complete(await op());
      } on Object catch (e, st) {
        if (e is FileSystemException || e is FormatException) {
          // Without what it quotes ([errorWithoutQuote]): the path of the file, named after the account's uid, or the
          // text of its drafts.
          warning('local drafts: failed to $what: ${errorWithoutQuote(e)}');
        } else {
          warning('local drafts: failed to $what: $e');
          handleRaw(e, st);
        }
        done.complete(fallback);
      }
    });
    return done.future;
  }

  /// The drafts of [uid], read from its file the first time.
  Future<Map<String, LocalDraft>> _draftsOf(int uid) async {
    if (_accounts[uid] case final drafts?) {
      return drafts;
    }
    final drafts = <String, LocalDraft>{};
    final String? text;
    try {
      text = await _files.read(uid);
    } on FormatException catch (e) {
      // No UTF-8 text: no draft either, as a file that does not parse. An error of the disk is not caught here: the
      // file is read again at the next use.
      await _keepUnreadable(uid, e);
      return _accounts[uid] = drafts;
    }
    if (text != null) {
      try {
        final saved = jsonDecode(text);
        if (saved is Map<String, dynamic> &&
            saved['v'] == formatVersion &&
            saved['uid'] == uid &&
            saved['drafts'] is Map<String, dynamic>) {
          for (final MapEntry(:key, :value) in (saved['drafts'] as Map<String, dynamic>).entries) {
            final draftKey = LocalDraftKey.parse(key);
            final draft = draftKey == null ? null : LocalDraft.fromJson(draftKey, value);
            if (draft != null && isReplyBoxHint(draft.body)) {
              // The hint of a closed thread written as a draft by 1.47.0 (GitHub #235): no draft.
              debug('local drafts: dropped the reply box hint kept as the draft ${_logged(draftKey!)}');
              continue;
            }
            if (draft != null) {
              drafts[key] = draft;
            }
          }
        } else {
          warning('local drafts: file of uid ${"$uid".obscured(4)} not read (another format or account)');
          await _files.keepAside(uid);
          _setAside.add(uid);
        }
      } on Object catch (e) {
        await _keepUnreadable(uid, e);
      }
    }
    return _accounts[uid] = drafts;
  }

  /// Keep the file of [uid] beside, unreadable for [error]: not written over by the next draft.
  Future<void> _keepUnreadable(int uid, Object error) async {
    warning('local drafts: file of uid ${"$uid".obscured(4)} unreadable: ${errorWithoutQuote(error)}');
    await _files.keepAside(uid);
    _setAside.add(uid);
  }

  /// Write the drafts of [uid] to its file (delete it when there are none) and tell [changes].
  Future<void> _write(int uid, Map<String, LocalDraft> drafts) async {
    try {
      if (drafts.isEmpty) {
        await _files.delete(uid);
      } else {
        await _files.write(
          uid,
          jsonEncode({
            'v': formatVersion,
            'uid': uid,
            'drafts': {for (final MapEntry(:key, :value) in drafts.entries) key: value.toJson()},
          }),
        );
      }
    } on FileSystemException {
      // Kept in memory all the same ([_accounts]): the editor goes on, and the next write may go through. Logged by
      // [_run].
      if (!_writeFailures.isClosed) {
        _writeFailures.add(uid);
      }
      rethrow;
    }
    _changes.add(uid);
  }

  static bool _valid(int uid) => uid > 0;

  bool _writable(int uid) => _valid(uid) && !_forgotten.contains(uid);

  /// The draft of [uid] for [key], null when there is none.
  Future<LocalDraft?> load(int uid, LocalDraftKey key) async {
    if (!_valid(uid)) {
      return null;
    }
    _forgotten.remove(uid);
    return _run('read', null, () async => (await _draftsOf(uid))[key.value]);
  }

  /// Every draft of [uid], the newest first.
  Future<List<LocalDraft>> list(int uid) async {
    if (!_valid(uid)) {
      return const [];
    }
    _forgotten.remove(uid);
    return _run(
      'list',
      const [],
      () async => (await _draftsOf(uid)).values.toList()..sort((a, b) => b.updatedAt.compareTo(a.updatedAt)),
    );
  }

  /// Every draft of [uid] for the cross-device sync, null when reading failed or the account was removed from this
  /// device (unlike [list], reading does not bring it back): the sync then leaves the drafts alone. A file set aside
  /// reads as none: see [takeSetAside].
  Future<List<LocalDraft>?> listForSync(int uid) async {
    if (!_writable(uid)) {
      return null;
    }
    return _run<List<LocalDraft>?>('list for sync', null, () async => (await _draftsOf(uid)).values.toList());
  }

  /// Keep [draft] as the draft of [uid] for its key, replacing the one there.
  void save(int uid, LocalDraft draft) {
    if (!_writable(uid)) {
      return;
    }
    unawaited(
      _run('save ${_logged(draft.key)}', null, () async {
        final drafts = await _draftsOf(uid);
        drafts[draft.key.value] = draft;
        _dropOldest(drafts, keep: draft.key);
        await _write(uid, drafts);
      }),
    );
  }

  /// Keep the draft of [uid] for [key] aside before something else is written for its target (an earlier version of
  /// it, restored): stamped with its own time ([LocalDraftKey.backupAt]) as the autosaver stamps a copy, so that kept
  /// again it is the same copy; a millisecond later while that key holds another draft, which stays. Nothing when there
  /// is no such draft or it holds the same as one of [sameAs] (what is written in its place, a copy kept already), its
  /// settings included ([LocalDraft.sameDraft]).
  void keepAside(int uid, LocalDraftKey key, {Iterable<LocalDraft> sameAs = const []}) {
    if (!_writable(uid) || key.isBackup) {
      return;
    }
    final same = List.of(sameAs);
    unawaited(
      _run('keep ${_logged(key)} aside', null, () async {
        final drafts = await _draftsOf(uid);
        final live = drafts[key.value];
        if (live == null || same.any(live.sameDraft)) {
          return;
        }
        var stamp = live.updatedAt.millisecondsSinceEpoch;
        while (!(drafts[key.backupAt(stamp).value]?.sameDraft(live) ?? true)) {
          stamp++;
        }
        final aside = live.withKey(key.backupAt(stamp));
        drafts[aside.key.value] = aside;
        _dropOldest(drafts, keep: aside.key);
        await _write(uid, drafts);
      }),
    );
  }

  /// Leave out the oldest of [drafts] past [maxDrafts], never the one of [keep] (just written).
  void _dropOldest(Map<String, LocalDraft> drafts, {required LocalDraftKey keep}) {
    if (drafts.length <= maxDrafts) {
      return;
    }
    final oldest = drafts.values.toList()..sort((a, b) => a.updatedAt.compareTo(b.updatedAt));
    for (final drop in oldest.take(drafts.length - maxDrafts)) {
      if (drop.key != keep) {
        drafts.remove(drop.key.value);
      }
    }
  }

  /// Delete the draft of [uid] for [key].
  void delete(int uid, LocalDraftKey key) {
    if (!_writable(uid)) {
      return;
    }
    unawaited(
      _run('delete ${_logged(key)}', null, () async {
        final drafts = await _draftsOf(uid);
        if (drafts.remove(key.value) != null) {
          await _write(uid, drafts);
        }
      }),
    );
  }

  /// Put back [draft] of [uid], deleted a moment ago (the user took the deletion back), written now: a deletion the
  /// cross-device sync recorded meanwhile is older then, it does not delete the draft again. What was written for its
  /// key since (the editor of its target, another device) stays: [draft] is kept aside then ([LocalDraftKey.backupAt]),
  /// stamped with its new time, a millisecond later while that key holds another draft. The draft as kept, null when
  /// nothing was (the account was removed from this device).
  Future<LocalDraft?> restoreDeleted(int uid, LocalDraft draft) {
    if (!_writable(uid)) {
      return Future.value();
    }
    return _run<LocalDraft?>('restore ${_logged(draft.key)}', null, () async {
      final drafts = await _draftsOf(uid);
      final live = drafts[draft.key.value];
      if (live != null && live.sameDraft(draft)) {
        return live;
      }
      final now = DateTime.now();
      var key = draft.key;
      if (live != null) {
        var stamp = now.millisecondsSinceEpoch;
        while (!(drafts[key.target.backupAt(stamp).value]?.sameDraft(draft) ?? true)) {
          stamp++;
        }
        key = key.target.backupAt(stamp);
      }
      final kept = draft.copyWith(key: key, updatedAt: now);
      drafts[key.value] = kept;
      _dropOldest(drafts, keep: key);
      await _write(uid, drafts);
      return kept;
    });
  }

  /// Mark the draft of [uid] for [key] as maybe sent ([LocalDraft.maybeSent]): sending it failed after the request
  /// left.
  void markMaybeSent(int uid, LocalDraftKey key) {
    if (!_writable(uid)) {
      return;
    }
    unawaited(
      _run('mark ${_logged(key)}', null, () async {
        final drafts = await _draftsOf(uid);
        final draft = drafts[key.value];
        if (draft != null && !draft.maybeSent) {
          drafts[key.value] = draft.copyWith(maybeSent: true);
          await _write(uid, drafts);
        }
      }),
    );
  }

  /// Keep the drafts [save] (replacing those of their keys) and delete those of [delete], as one write: the drafts of
  /// [uid] another device wrote or deleted (the cross-device sync). Nothing for an account removed from this device.
  Future<void> applySynced(int uid, {Iterable<LocalDraft> save = const [], Iterable<LocalDraftKey> delete = const []}) {
    if (!_writable(uid) || (save.isEmpty && delete.isEmpty)) {
      return Future.value();
    }
    return _run('apply synced drafts', null, () async {
      final drafts = await _draftsOf(uid);
      for (final key in delete) {
        drafts.remove(key.value);
      }
      for (final draft in save) {
        drafts[draft.key.value] = draft;
      }
      await _write(uid, drafts);
    });
  }

  /// Delete every draft of [uid].
  void deleteAll(int uid) {
    if (!_writable(uid)) {
      return;
    }
    unawaited(
      _run('delete all', null, () async {
        final drafts = await _draftsOf(uid);
        drafts.clear();
        await _write(uid, drafts);
      }),
    );
  }

  /// Delete the file of [uid]: the account was removed from this device.
  void forget(int uid) {
    if (!_valid(uid)) {
      return;
    }
    _forgotten.add(uid);
    _preferred.remove(uid);
    unawaited(
      _run('forget account', null, () async {
        _accounts.remove(uid);
        await _files.delete(uid);
        _changes.add(uid);
      }),
    );
  }

  /// Release the lifecycle listener (tests).
  @visibleForTesting
  Future<void> dispose() async {
    _lifecycle?.dispose();
    _lifecycle = null;
    _flushers.clear();
    await _queue;
    await _changes.close();
    await _arrived.close();
    await _writeFailures.close();
  }
}

/// [key] as the logs name it: the member a message is for left out (logs go into bug reports); the thread, the floor,
/// the forum or the post of the other kinds kept, as is the stamp of a draft moved aside.
String _logged(LocalDraftKey key) =>
    key.kind == LocalDraftKind.message ? '${key.kind.prefix}:…${key.isBackup ? '~${key.backup}' : ''}' : key.value;

/// Where the file of each account is kept.
abstract interface class _DraftFiles {
  /// The text of the file of [uid], null when there is none; a [FormatException] when it holds no UTF-8 text.
  Future<String?> read(int uid);

  Future<void> write(int uid, String text);

  Future<void> delete(int uid);

  /// Keep the file of [uid] aside (`.bad`, `.bad-<time>` beside a file set aside before): it could not be read.
  Future<void> keepAside(int uid);
}

/// `<uid>.json` in a directory, each write into a temporary file renamed over the old one.
final class _DirectoryDraftFiles implements _DraftFiles {
  _DirectoryDraftFiles(this._directory);

  final Future<Directory> Function() _directory;

  Future<File> _fileOf(int uid) async {
    final dir = await _directory();
    return File('${dir.path}${Platform.pathSeparator}$uid.json');
  }

  @override
  Future<String?> read(int uid) async {
    final file = await _fileOf(uid);
    // Decoded here, not by readAsString: bytes that are no UTF-8 text are then a FormatException, not the
    // FileSystemException an error of the disk is (a file damaged for good, not one to read again later).
    return file.existsSync() ? utf8.decode(await file.readAsBytes()) : null;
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

  @override
  Future<void> keepAside(int uid) async {
    final file = await _fileOf(uid);
    if (file.existsSync()) {
      // Not over a file set aside before, which a rename would replace: that one holds drafts of its own, kept for
      // the user to take back by hand. Anything at that name counts, a folder too: a rename onto one fails.
      final aside = '${file.path}.bad';
      final taken = FileSystemEntity.typeSync(aside, followLinks: false) != FileSystemEntityType.notFound;
      await file.rename(taken ? '$aside-${DateTime.now().millisecondsSinceEpoch}' : aside);
    }
  }
}

/// The files in memory.
final class _MemoryDraftFiles implements _DraftFiles {
  final _files = <int, String>{};

  @override
  Future<String?> read(int uid) async => _files[uid];

  @override
  Future<void> write(int uid, String text) async => _files[uid] = text;

  @override
  Future<void> delete(int uid) async => _files.remove(uid);

  @override
  Future<void> keepAside(int uid) async => _files.remove(uid);
}
