import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:path_provider/path_provider.dart';
import 'package:tsdm_client/instance.dart';
import 'package:tsdm_client/utils/logger.dart';

/// What an account sent last in a forum with the form of the forms plugin ([FormPostLastValuesStore.load]).
final class FormPostLastValues {
  /// Constructor.
  const FormPostLastValues({required this.template, required this.values, this.typeId});

  /// The template of the thread sent last.
  final int template;

  /// The thread type it was sent with, null for none.
  final String? typeId;

  /// The values kept of the thread sent last with each template, by template id then field key: a text, or the
  /// choices of a checkbox (`List<String>`).
  final Map<int, Map<String, Object>> values;
}

/// What the form sent with a new thread, kept as what the account sent last in its forum once the forum takes the
/// thread ([FormPostLastValuesStore.remember]).
final class FormPostSentValues {
  /// Constructor.
  const FormPostSentValues({required this.template, required this.values, this.typeId});

  /// The template the thread was sent with.
  final int template;

  /// The thread type it was sent with, null for none.
  final String? typeId;

  /// The values of the template safe to fill in again, by field key: a text, or the choices of a checkbox
  /// (`List<String>`).
  final Map<String, Object> values;
}

/// The template, the thread type and the values safe to fill in again (`formPostRememberable`) of the last thread an
/// account sent with the form of the forms plugin in each forum, kept on this device: a file per account
/// (`form_post_last/<uid>.json` in the app's support directory), never read for another account.
///
/// Not in the settings, which are backed up and synced: these stay on this device, and go with the account
/// ([forget]). Nothing of what is kept is logged, not even of a file that does not parse (the message of a
/// [FormatException] quotes the text).
///
/// Written and read as `LocalDraftStore` writes its files: one queue in the order asked, so a read sees every write
/// asked before it; a write goes into a temporary file renamed over the old one. A file of another [formatVersion] or
/// account, or that does not parse, is nothing (replaced at the next write: what it held is a convenience, not the
/// member's writing). At most [maxForums] forums are kept for an account, those sent in longest ago go first, and the
/// values of at most [maxTemplates] templates for a forum.
final class FormPostLastValuesStore with LoggerMixin {
  /// Constructor.
  ///
  /// The files live in [directory] (`form_post_last` in the app's support directory by default); [now] is the clock
  /// that orders the forums.
  FormPostLastValuesStore({
    Future<Directory> Function()? directory,
    DateTime Function()? now,
    this.maxForums = defaultMaxForums,
  }) : _files = _DirectoryFiles(directory ?? _defaultDirectory),
       _now = now ?? DateTime.now;

  /// A store keeping its files in memory (tests of the pages using it: no file work between the frames).
  @visibleForTesting
  FormPostLastValuesStore.memory({this.maxForums = defaultMaxForums}) : _files = _MemoryFiles(), _now = DateTime.now;

  /// The app's store, null when none is registered (tests of other features): nothing is kept then.
  static FormPostLastValuesStore? get app =>
      getIt.isRegistered<FormPostLastValuesStore>() ? getIt.get<FormPostLastValuesStore>() : null;

  static Future<Directory> _defaultDirectory() async =>
      Directory('${(await getApplicationSupportDirectory()).path}${Platform.pathSeparator}form_post_last');

  /// Version of the files.
  static const formatVersion = 1;

  /// How many forums an account keeps by default.
  static const defaultMaxForums = 100;

  /// How many templates a forum keeps the values of: the ids of templates the forum replaced are dropped in time.
  static const maxTemplates = 10;

  /// How many forums an account keeps: those sent in longest ago go when there are more.
  final int maxForums;

  final _Files _files;
  final DateTime Function() _now;

  /// The forums of each account read so far, by forum id.
  final _accounts = <int, Map<int, _Forum>>{};

  /// Accounts removed from the device ([forget]): a late write of an editor still open is refused, until the account
  /// reads again (it logged in again).
  final _forgotten = <int>{};

  /// The end of the queue, null before the first read or write (made then, in the zone of its caller).
  Future<void>? _queue;

  /// Completes once every read and write asked so far is done.
  @visibleForTesting
  Future<void> get pendingWrites => _queue ?? Future<void>.value();

  /// Run [op] after everything asked before; a failure gives [fallback], logged by its type alone: the message of an
  /// error of the files names their path, one of the values could quote them.
  Future<T> _run<T>(String what, T fallback, Future<T> Function() op) {
    final done = Completer<T>();
    _queue = (_queue ?? Future<void>.value()).then((_) async {
      try {
        done.complete(await op());
      } on Object catch (e) {
        warning('form post last values: failed to $what (${e.runtimeType})');
        done.complete(fallback);
      }
    });
    return done.future;
  }

  static bool _valid(int uid, int fid) => uid > 0 && fid > 0;

  /// The forums of [uid], read from its file the first time.
  Future<Map<int, _Forum>> _forumsOf(int uid) async {
    if (_accounts[uid] case final forums?) {
      return forums;
    }
    final forums = <int, _Forum>{};
    final text = await _files.read(uid);
    if (text != null) {
      try {
        final saved = jsonDecode(text);
        if (saved is Map<String, dynamic> &&
            saved['v'] == formatVersion &&
            saved['uid'] == uid &&
            saved['forums'] is Map<String, dynamic>) {
          for (final MapEntry(:key, :value) in (saved['forums'] as Map<String, dynamic>).entries) {
            final fid = int.tryParse(key);
            final forum = _Forum.fromJson(value);
            if (fid != null && fid > 0 && forum != null) {
              forums[fid] = forum;
            }
          }
        } else {
          warning('form post last values: a file of another format or account not read');
        }
      } on FormatException {
        // Its message quotes the text: not logged.
        warning('form post last values: a file that does not parse not read');
      }
    }
    return _accounts[uid] = forums;
  }

  /// What [uid] sent last in forum [fid], null when nothing is kept.
  Future<FormPostLastValues?> load(int uid, int fid) async {
    if (!_valid(uid, fid)) {
      return null;
    }
    _forgotten.remove(uid);
    return _run('read', null, () async {
      final forum = (await _forumsOf(uid))[fid];
      if (forum == null) {
        return null;
      }
      // Copies: what the caller holds is not what the next write writes.
      return FormPostLastValues(
        template: forum.template,
        typeId: forum.typeId,
        values: {
          for (final MapEntry(key: id, value: values) in forum.values.entries)
            id: Map.unmodifiable({
              for (final MapEntry(:key, :value) in values.entries)
                key: value is List<String> ? List<String>.unmodifiable(value) : value,
            }),
        },
      );
    });
  }

  /// Keep what [uid] sent last in forum [fid]: [template], the thread type [typeId] (null for none) and the [values]
  /// of the template, in place of those it sent before with it (none: the template's are dropped). The values of
  /// other templates stay.
  void remember(
    int uid,
    int fid, {
    required int template,
    required String? typeId,
    required Map<String, Object> values,
  }) {
    if (!_valid(uid, fid) || template <= 0 || _forgotten.contains(uid)) {
      return;
    }
    final kept = {
      for (final MapEntry(:key, :value) in values.entries)
        if (value is String)
          key: value
        else if (value is List)
          key: [
            for (final e in value)
              if (e is String) e,
          ],
    };
    final at = _now().millisecondsSinceEpoch;
    unawaited(
      _run('write', null, () async {
        final forums = await _forumsOf(uid);
        // In the order they were sent with, the last one last: the oldest go first.
        final byTemplate = {...?forums.remove(fid)?.values}..remove(template);
        if (kept.isNotEmpty) {
          byTemplate[template] = kept;
        }
        while (byTemplate.length > maxTemplates) {
          byTemplate.remove(byTemplate.keys.first);
        }
        forums[fid] = _Forum(template: template, typeId: typeId, at: at, values: byTemplate);
        if (forums.length > maxForums) {
          final oldest = forums.entries.where((e) => e.key != fid).toList()
            ..sort((a, b) => a.value.at.compareTo(b.value.at));
          for (final drop in oldest.take(forums.length - maxForums)) {
            forums.remove(drop.key);
          }
        }
        await _files.write(
          uid,
          jsonEncode({
            'v': formatVersion,
            'uid': uid,
            'forums': {for (final MapEntry(:key, :value) in forums.entries) '$key': value.toJson()},
          }),
        );
      }),
    );
  }

  /// Delete the file of [uid]: the account was removed from this device.
  void forget(int uid) {
    if (uid <= 0) {
      return;
    }
    _forgotten.add(uid);
    unawaited(
      _run('forget an account', null, () async {
        _accounts.remove(uid);
        await _files.delete(uid);
      }),
    );
  }
}

/// What is kept of a forum.
final class _Forum {
  const _Forum({required this.template, required this.typeId, required this.at, required this.values});

  /// The forum of the file [json], null when it is not one (the parts that are not, left out).
  static _Forum? fromJson(Object? json) {
    if (json is! Map<String, dynamic> || json['tpl'] is! int || (json['tpl'] as int) <= 0) {
      return null;
    }
    final values = <int, Map<String, Object>>{};
    if (json['values'] case final Map<String, dynamic> byTemplate) {
      for (final MapEntry(:key, :value) in byTemplate.entries) {
        final id = int.tryParse(key);
        if (id == null || id <= 0 || value is! Map<String, dynamic>) continue;
        values[id] = {
          for (final MapEntry(:key, :value) in value.entries)
            if (value is String)
              key: value
            else if (value is List)
              key: [
                for (final e in value)
                  if (e is String) e,
              ],
        };
      }
    }
    return _Forum(
      template: json['tpl'] as int,
      typeId: json['type'] is String ? json['type'] as String : null,
      at: json['at'] is int ? json['at'] as int : 0,
      values: values,
    );
  }

  final int template;
  final String? typeId;

  /// When it was sent in (milliseconds since the epoch).
  final int at;

  final Map<int, Map<String, Object>> values;

  Map<String, Object?> toJson() => {
    'tpl': template,
    'type': typeId,
    'at': at,
    'values': {for (final MapEntry(:key, :value) in values.entries) '$key': value},
  };
}

/// Where the file of each account is kept.
abstract interface class _Files {
  Future<String?> read(int uid);

  Future<void> write(int uid, String text);

  /// Delete the file of [uid], and the temporary file of a write a crash left.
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
    for (final f in [file, File('${file.path}.tmp')]) {
      if (f.existsSync()) {
        await f.delete();
      }
    }
  }
}

/// The files in memory.
final class _MemoryFiles implements _Files {
  final _files = <int, String>{};

  @override
  Future<String?> read(int uid) async => _files[uid];

  @override
  Future<void> write(int uid, String text) async => _files[uid] = text;

  @override
  Future<void> delete(int uid) async => _files.remove(uid);
}
