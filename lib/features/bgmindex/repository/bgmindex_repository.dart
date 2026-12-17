import 'dart:convert';
import 'dart:isolate';

import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:fpdart/fpdart.dart';
import 'package:html/parser.dart' as html_parser;
import 'package:tsdm_client/constants/url.dart';
import 'package:tsdm_client/exceptions/exceptions.dart';
import 'package:tsdm_client/features/bgmindex/models/bgmindex.dart';
import 'package:tsdm_client/features/form_post/models/form_post.dart';
import 'package:tsdm_client/shared/providers/net_client_provider/net_client_provider.dart';
import 'package:tsdm_client/utils/logger.dart';

/// An answer of the forum to a request of the index plugin: the HTTP status and the body as it came (a text, or a JSON
/// object dio decoded). Null when no answer came (no network, a timeout).
typedef BgmIndexHttp = ({int status, Object? data});

/// What the plugin says of a forum ([BgmIndexRepository.probe]); also why a wall could not be shown
/// ([BgmIndexWallUnavailable]).
sealed class BgmIndexAccess {
  const BgmIndexAccess();
}

/// The forum is indexed: its information.
final class BgmIndexAvailable extends BgmIndexAccess {
  /// Constructor.
  const BgmIndexAvailable(this.info);

  /// The forum, its indexed forums and the member's rights.
  final BgmIndexForumInfo info;
}

/// The plugin is there but the forum is not indexed (HTTP 404 `forum_disabled`).
final class BgmIndexDisabled extends BgmIndexAccess {
  /// Constructor.
  const BgmIndexDisabled();
}

/// The member may not see the forum (HTTP 403): [code] `no_permission` or `forum_password`; [login] the plugin's
/// `login` flag as it came. What the flag means (the member is logged in, or logging in would help) is not documented
/// in the handoff; it is passed on as is.
final class BgmIndexForbidden extends BgmIndexAccess {
  /// Constructor.
  const BgmIndexForbidden(this.code, {required this.login});

  /// The plugin's code.
  final String code;

  /// The plugin's `login` flag.
  final bool login;
}

/// The forum has no index plugin: it answered its own page (an HTML prompt) instead of JSON.
final class BgmIndexPluginAbsent extends BgmIndexAccess {
  /// Constructor.
  const BgmIndexPluginAbsent();
}

/// The question was not answered this time: no answer, an error status, an answer that cannot be read. Nothing is
/// remembered; it may be asked again.
final class BgmIndexUnanswered extends BgmIndexAccess {
  /// Constructor.
  const BgmIndexUnanswered();
}

/// What asking for a poster wall gave ([BgmIndexRepository.wall]).
sealed class BgmIndexWallResult {
  const BgmIndexWallResult();
}

/// The wall.
final class BgmIndexWallLoaded extends BgmIndexWallResult {
  /// Constructor.
  const BgmIndexWallLoaded(this.wall);

  /// The wall.
  final BgmIndexWall wall;
}

/// No wall: [access] tells why, as the probe would (never [BgmIndexAvailable]).
final class BgmIndexWallUnavailable extends BgmIndexWallResult {
  /// Constructor.
  const BgmIndexWallUnavailable(this.access);

  /// Why.
  final BgmIndexAccess access;
}

/// Why a request of the plugin failed ([BgmIndexException.kind]).
enum BgmIndexFailure {
  /// HTTP 403 `no_permission`: the member may not edit this forum, or undo this operation.
  noPermission,

  /// HTTP 403 `no_thread`: the thread is gone, or not in an indexed forum.
  noThread,

  /// HTTP 404 `no_subject`: no such subject.
  noSubject,

  /// HTTP 400 `bad_op`: the plugin knows no such operation (an app newer than the plugin).
  badOp,

  /// HTTP 200 `busy`: someone else is changing the index; try again later. Nothing was changed.
  busy,

  /// HTTP 200 `bad_subject`: the subject given is not one the plugin takes.
  badSubject,

  /// HTTP 400 `bad_request`, again with a form hash asked afresh: the request was not carried out.
  badRequest,

  /// The member is no editor: the editor's page has no configuration (no permission, not logged in).
  notEditor,

  /// A read got no answer (no network, a timeout).
  noAnswer,

  /// A write got no answer: it may or may not have been carried out. It is not sent again; the UI should reload what
  /// it shows (and the log tells).
  outcomeUnknown,

  /// The answer was no JSON (another page: the forum's message, a maintenance page). For a write, whether it was
  /// carried out is not known either.
  unreadable,

  /// Another error of the plugin, or another error status: see [BgmIndexException.code] and
  /// [BgmIndexException.status].
  other,
}

/// A request of the index plugin failed: [kind] why, [code] the plugin's `error` (empty when none), [status] the HTTP
/// status (0 when no answer came).
final class BgmIndexException implements Exception {
  /// Constructor.
  const BgmIndexException(this.kind, {this.code = '', this.status = 0});

  /// Why.
  final BgmIndexFailure kind;

  /// The plugin's code, empty when it gave none.
  final String code;

  /// The HTTP status, 0 when no answer came.
  final int status;

  @override
  String toString() => 'BgmIndexException(${kind.name}, $code, $status)';
}

/// The tabs of the editor's list ([BgmIndexRepository.list]), by the plugin's names.
enum BgmIndexTab {
  /// Not matched.
  unmatched,

  /// Matched with doubts, to be confirmed (待确认).
  doubt,

  /// Waiting for the plugin's matching.
  queued,

  /// Matched.
  matched,

  /// Excluded from the index.
  excluded,
}

/// The forum's Bangumi index plugin (`bgmindex` 1.4.0): the poster wall and a subject's details
/// (`plugin.php?id=bgmindex:api`, GET), and the editor (`plugin.php?id=bgmindex:mod&op=OP`, POST with the form hash).
/// Every url is built on [baseUrl]: nothing of a particular forum is written here.
///
/// Bound to the account it was made for: a request when another account is logged in, or an answer that came after
/// the account changed, is [IdentityChangedException]. A guest (uid 0) may read the wall; the editor needs an
/// account.
///
/// The editor's form hash comes from the editor's page ([editorConf]) and is kept for the account in this run. An
/// `op` the plugin refused for its form hash (HTTP 400 `bad_request`) was not carried out, so the form hash is asked
/// again and the `op` sent once more; nothing else is ever sent again: a write without an answer has an unknown
/// outcome ([BgmIndexFailure.outcomeUnknown]).
final class BgmIndexRepository with LoggerMixin {
  /// Transports are injected so the plugin is tested without a forum.
  BgmIndexRepository({
    required int? Function() currentUid,
    required Future<BgmIndexHttp?> Function(String url) get,
    required Future<BgmIndexHttp?> Function(String url, Map<String, String> body) post,
  }) : _currentUid = currentUid,
       _ownerUid = currentUid() ?? 0,
       _get = get,
       _post = post;

  /// The requests of [client]: every status is an answer (the plugin tells its refusals by status), the text kept as
  /// it came (a large wall is decoded away from the UI isolate), a POST sent once and without the app API's write
  /// mode (`tsdmapp=json`), which would change the forum's answer.
  factory BgmIndexRepository.network(NetClientProvider client, {required int? Function() currentUid}) {
    BgmIndexHttp? answer(Either<AppException, Response<dynamic>> result) => switch (result) {
      Right(:final value) => (status: value.statusCode ?? 0, data: value.data),
      Left(value: HttpRequestFailedException(:final statusCode?)) => (status: statusCode, data: null),
      Left() => null,
    };
    return BgmIndexRepository(
      currentUid: currentUid,
      get: (url) async => answer(
        await client
            .get(
              url,
              options: Options(validateStatus: (_) => true, responseType: ResponseType.plain),
            )
            .run(),
      ),
      post: (url, body) async => answer(
        await client
            .postForm(url, data: body, tsdmAppJson: false, singleAttempt: true, acceptStatus: _errorStatuses)
            .run(),
      ),
    );
  }

  static final Set<int> _errorStatuses = {for (var s = 400; s < 600; s++) s};

  /// The read endpoint.
  static const apiUrl = '$baseUrl/plugin.php?id=bgmindex:api';

  /// The editor's endpoint (its page without `op`).
  static const modUrl = '$baseUrl/plugin.php?id=bgmindex:mod';

  /// A wall's text longer than this is decoded in another isolate: a forum's wall holds up to 5000 threads. Below,
  /// it is decoded at once (the cost of an isolate is more than the decoding's).
  static const int isolateThreshold = 64 * 1024;

  /// The walls decoded in another isolate in this run, for the tests.
  @visibleForTesting
  static int wallsDecodedInIsolate = 0;

  /// The definitive answers of the probe in this run, by account and forum.
  static final _probes = <(int, int), BgmIndexAccess>{};

  /// The probes going on, by account and forum: a second question waits for the first.
  static final _probing = <(int, int), Future<BgmIndexAccess>>{};

  /// The accounts for which the forum has no plugin in this run: no forum is asked again.
  static final _absent = <int>{};

  /// The editor's form hash of each account in this run.
  static final _formHashes = <int, String>{};

  /// Forget everything kept in this run.
  @visibleForTesting
  static void resetMemory() {
    _probes.clear();
    _probing.clear();
    _absent.clear();
    _formHashes.clear();
    wallsDecodedInIsolate = 0;
  }

  final int? Function() _currentUid;
  final int _ownerUid;
  final Future<BgmIndexHttp?> Function(String url) _get;
  final Future<BgmIndexHttp?> Function(String url, Map<String, String> body) _post;

  bool get _isCurrent => (_currentUid() ?? 0) == _ownerUid;

  void _checkIdentity() {
    if (!_isCurrent) {
      throw IdentityChangedException();
    }
  }

  /// The JSON object of an answer [data]: a decoded object, or a text holding one. Null for anything else.
  static Map<String, dynamic>? _json(Object? data) {
    if (data is Map<String, dynamic>) {
      return data;
    }
    if (data is! String) {
      return null;
    }
    try {
      final decoded = jsonDecode(data);
      return decoded is Map<String, dynamic> ? decoded : null;
    } on FormatException {
      return null;
    }
  }

  /// What an answer that is no wall says of the forum.
  static BgmIndexAccess _classify(BgmIndexHttp? answer, Map<String, dynamic>? json) {
    if (answer == null) {
      return const BgmIndexUnanswered();
    }
    final error = formPostText(json?['error']);
    return switch (answer.status) {
      // The forum's own page ("plugin not found") instead of the plugin's JSON. An empty body is no page.
      200 when json == null && answer.data is String && (answer.data! as String).trim().isNotEmpty =>
        const BgmIndexPluginAbsent(),
      404 when error == 'forum_disabled' => const BgmIndexDisabled(),
      403 when error == 'no_permission' || error == 'forum_password' => BgmIndexForbidden(
        error,
        login: formPostFlag(json?['login']),
      ),
      _ => const BgmIndexUnanswered(),
    };
  }

  /// Keep the definitive answer [access] of forum [fid] for this account.
  void _remember(int fid, BgmIndexAccess access) {
    switch (access) {
      case BgmIndexUnanswered():
        return;
      case BgmIndexPluginAbsent():
        _absent.add(_ownerUid);
        _probes.removeWhere((key, _) => key.$1 == _ownerUid);
      case _:
        _probes[(_ownerUid, fid)] = access;
    }
  }

  /// What the plugin says of forum [fid] (`do=list&fid=F&typeid=-1`, which lists no thread: a few hundred bytes):
  /// whether the forum is indexed, and what the member may edit.
  ///
  /// A definitive answer is kept for this account and forum in this run, so each forum is asked once; that the forum
  /// has no plugin is kept for the account, so no other forum is asked. [BgmIndexUnanswered] is never kept. Another
  /// account asks again.
  ///
  /// Throws [IdentityChangedException] when the account changed.
  Future<BgmIndexAccess> probe(int fid) async {
    if (_absent.contains(_ownerUid)) {
      return const BgmIndexPluginAbsent();
    }
    final key = (_ownerUid, fid);
    if (_probes[key] case final known?) {
      return known;
    }
    // Nothing is awaited before the probe is registered, so a second caller in the meantime finds it. `removeWhere`,
    // not `remove`: `whenComplete` waits for a future its callback returns, and `remove` would return this very one.
    return _probing[key] ??= _probe(fid).whenComplete(() => _probing.removeWhere((k, _) => k == key));
  }

  Future<BgmIndexAccess> _probe(int fid) async {
    _checkIdentity();
    final answer = await _get('$apiUrl&do=list&fid=$fid&typeid=-1');
    _checkIdentity();
    final json = answer == null ? null : _json(answer.data);
    final info = answer?.status == 200 ? BgmIndexForumInfo.fromJson(json) : null;
    final access = info != null ? BgmIndexAvailable(info) : _classify(answer, json);
    debug('probe of forum $fid: ${access.runtimeType}');
    _remember(fid, access);
    return access;
  }

  /// The poster wall of forum [fid] (an indexed forum, or a parent of indexed forums), of thread type [typeId] when
  /// given. An answer that is no wall says why as the probe does, and is kept as its answer is; a wall is kept as the
  /// forum's probe answer too.
  ///
  /// Throws [ArgumentError] for [typeId] -1 (the probe's question, which lists no thread) and
  /// [IdentityChangedException] when the account changed.
  Future<BgmIndexWallResult> wall(int fid, {int? typeId}) async {
    if (typeId == -1) {
      throw ArgumentError.value(typeId, 'typeId', 'the probe lists no thread');
    }
    _checkIdentity();
    final answer = await _get('$apiUrl&do=list&fid=$fid${typeId == null ? '' : '&typeid=$typeId'}');
    _checkIdentity();
    if (answer == null) {
      return const BgmIndexWallUnavailable(BgmIndexUnanswered());
    }
    final data = answer.data;
    if (answer.status == 200) {
      final BgmIndexWall? wall;
      if (data is String && data.length > isolateThreshold) {
        wallsDecodedInIsolate++;
        wall = await Isolate.run(() => decodeBgmIndexWall(data));
        _checkIdentity();
      } else {
        wall = data is String ? decodeBgmIndexWall(data) : BgmIndexWall.fromJson(data);
      }
      if (wall != null) {
        debug('wall of forum $fid: ${wall.threads.length} threads, ${wall.subjects.length} subjects');
        _remember(fid, BgmIndexAvailable(wall.info));
        return BgmIndexWallLoaded(wall);
      }
    }
    final access = _classify(answer, _json(data));
    debug('no wall of forum $fid: ${access.runtimeType}');
    _remember(fid, access);
    return BgmIndexWallUnavailable(access);
  }

  /// The details of subject [sid] (`do=subject`): its summaries, aliases and tags. Null when there is no such subject
  /// (HTTP 404).
  ///
  /// Throws [BgmIndexException] when no answer came ([BgmIndexFailure.noAnswer]), it was another error, or it could
  /// not be read; [IdentityChangedException] when the account changed.
  Future<BgmIndexSubjectDetail?> subject(int sid) async {
    _checkIdentity();
    final answer = await _get('$apiUrl&do=subject&sid=$sid');
    _checkIdentity();
    if (answer == null) {
      throw const BgmIndexException(BgmIndexFailure.noAnswer);
    }
    if (answer.status == 404) {
      return null;
    }
    final json = _json(answer.data);
    if (answer.status == 200 && json != null && formPostText(json['error']).isEmpty) {
      return BgmIndexSubjectDetail.fromJson(json, sid: sid);
    }
    throw _failure(answer.status, json);
  }

  /// The editor's configuration of this account (the editor's page, its `data-conf`), its form hash kept for the
  /// `op`s. Null when the page has none: the member may edit nothing, or is not logged in (the forum's message page).
  ///
  /// Throws [BgmIndexException] ([BgmIndexFailure.noAnswer]) when no answer came, [IdentityChangedException] when
  /// the account changed.
  Future<BgmIndexEditorConf?> editorConf() async {
    _checkIdentity();
    final answer = await _get(modUrl);
    _checkIdentity();
    if (answer == null) {
      throw const BgmIndexException(BgmIndexFailure.noAnswer);
    }
    final data = answer.data;
    final conf = answer.status == 200 && data is String ? BgmIndexEditorConf.fromJson(_json(dataConfOf(data))) : null;
    if (conf == null) {
      _formHashes.remove(_ownerUid);
      debug('no editor configuration (status ${answer.status})');
      return null;
    }
    _formHashes[_ownerUid] = conf.formHash;
    debug('editor configuration: $conf');
    return conf;
  }

  /// The text of the `data-conf` attribute of the editor's page [html], its HTML entities decoded; null when the page
  /// has none.
  @visibleForTesting
  static String? dataConfOf(String html) =>
      html.contains('data-conf') ? html_parser.parse(html).querySelector('[data-conf]')?.attributes['data-conf'] : null;

  /// The form body of [params] as the editor's web page (`mod.js`, `post()`) writes it: a list joined by commas
  /// (`tids=1,2,3`), a map as PHP array fields (`ov[name_cn]=…`), a null left out.
  static Map<String, String> _body(Map<String, Object?> params) => {
    for (final MapEntry(:key, :value) in params.entries)
      ...switch (value) {
        null => const <String, String>{},
        final Iterable<Object?> list => {key: list.join(',')},
        final Map<Object?, Object?> map => {for (final e in map.entries) '$key[${e.key}]': '${e.value ?? ''}'},
        _ => {key: '$value'},
      },
  };

  /// The failure of an answer with [status] and its JSON [json] (null when it is none).
  static BgmIndexException _failure(int status, Map<String, dynamic>? json) {
    if (json == null) {
      return BgmIndexException(BgmIndexFailure.unreadable, status: status);
    }
    final code = formPostText(json['error']);
    final kind = switch ((status, code)) {
      (403, 'no_permission') => BgmIndexFailure.noPermission,
      (403, 'no_thread') => BgmIndexFailure.noThread,
      (404, 'no_subject') => BgmIndexFailure.noSubject,
      (400, 'bad_op') => BgmIndexFailure.badOp,
      (400, 'bad_request') => BgmIndexFailure.badRequest,
      (200, 'busy') => BgmIndexFailure.busy,
      (200, 'bad_subject') => BgmIndexFailure.badSubject,
      _ => BgmIndexFailure.other,
    };
    return BgmIndexException(kind, code: code, status: status);
  }

  /// Send `op` [op] with [params] and the form hash; its JSON answer. [write] whether it changes the index: then an
  /// answer that did not come is [BgmIndexFailure.outcomeUnknown].
  ///
  /// Without a form hash kept, the editor's page is asked first. A `bad_request` (the form hash missing or stale: not
  /// carried out) asks the page again and sends once more; nothing else is sent again.
  ///
  /// Throws [BgmIndexException] for a refusal, a failure or no editor ([BgmIndexFailure.notEditor]);
  /// [IdentityChangedException] when the account changed.
  Future<Map<String, dynamic>> _mod(String op, Map<String, Object?> params, {required bool write}) async {
    final body = _body(params);
    for (var attempt = 0; ; attempt++) {
      var hash = _formHashes[_ownerUid];
      if (hash == null) {
        hash = (await editorConf())?.formHash;
        if (hash == null) {
          throw const BgmIndexException(BgmIndexFailure.notEditor);
        }
      }
      _checkIdentity();
      final answer = await _post('$modUrl&op=$op', {...body, 'formhash': hash});
      _checkIdentity();
      if (answer == null) {
        warning('op $op: no answer${write ? ', outcome unknown' : ''}');
        throw BgmIndexException(write ? BgmIndexFailure.outcomeUnknown : BgmIndexFailure.noAnswer);
      }
      final json = _json(answer.data);
      final code = formPostText(json?['error']);
      if (answer.status == 400 && code == 'bad_request') {
        // Not carried out: the form hash was refused. The page is asked again once.
        _formHashes.remove(_ownerUid);
        if (attempt == 0) {
          debug('op $op: form hash refused, asking the editor page again');
          continue;
        }
      }
      if (answer.status == 200 && json != null && code.isEmpty) {
        return json;
      }
      final failure = _failure(answer.status, json);
      debug('op $op failed: $failure');
      throw failure;
    }
  }

  /// A page of tab [tab] of the editor (`op=list`): of forum [fid] (all the member may edit when null), page [page]
  /// (from 1), the threads whose title holds [kw] when given.
  Future<BgmIndexModList> list(BgmIndexTab tab, {int? fid, int page = 1, String? kw}) async => BgmIndexModList.fromJson(
    await _mod('list', {'tab': tab.name, 'fid': fid, 'page': page, 'kw': kw}, write: false),
  );

  /// A page of the log of operations (`op=log`), of forum [fid] when given, page [page] (from 1).
  Future<BgmIndexModLog> log({int? fid, int page = 1}) async =>
      BgmIndexModLog.fromJson(await _mod('log', {'fid': fid, 'page': page}, write: false));

  /// Thread [tid] as the editor matches it (`op=thread`): its first post, links and candidates.
  Future<BgmIndexModThread> thread(int tid) async =>
      BgmIndexModThread.fromJson(await _mod('thread', {'tid': tid}, write: false));

  /// The limits of [search].
  static const searchLimits = {10, 25, 50, 100};

  /// The subjects Bangumi finds for [kw] (`op=search`: a name, a subject id, or a link of a subject), [limit] of
  /// them (one of [searchLimits]).
  ///
  /// Throws [ArgumentError] for another limit.
  Future<BgmIndexItems> search(String kw, {int limit = 10}) async {
    if (!searchLimits.contains(limit)) {
      throw ArgumentError.value(limit, 'limit', 'one of $searchLimits');
    }
    return BgmIndexItems.fromJson(await _mod('search', {'kw': kw, 'limit': limit}, write: false));
  }

  /// The subjects of the series of [sid] and those related to it (`op=related`), each with its relation.
  Future<BgmIndexItems> related(int sid) async =>
      BgmIndexItems.fromJson(await _mod('related', {'sid': sid}, write: false));

  /// The series of subjects [sids] as they would be once saved (`op=series`).
  Future<BgmIndexSeriesPreview> series(List<int> sids) async =>
      BgmIndexSeriesPreview.fromJson(await _mod('series', {'sids': sids}, write: false));

  /// Subject [sid] as the editor edits it (`op=subject`): its names and summaries, fetched and set.
  Future<BgmIndexModSubject> subjectInfo(int sid) async =>
      BgmIndexModSubject.fromJson(await _mod('subject', {'sid': sid}, write: false));

  Future<BgmIndexWriteResult> _write(String op, Map<String, Object?> params) async {
    final result = BgmIndexWriteResult.fromJson(await _mod(op, params, write: true));
    info('op $op done, batch ${result.batch}');
    return result;
  }

  /// Link threads [tids] to subjects [sids] (`op=assign`); empty [sids] excludes them. The result tells the threads
  /// of the same name not matched yet ([BgmIndexWriteResult.same]) and whether only some were changed.
  Future<BgmIndexWriteResult> assign(List<int> tids, List<int> sids) => _write('assign', {'tids': tids, 'sids': sids});

  /// Link threads [tids] each to its best candidate (`op=best`).
  Future<BgmIndexWriteResult> best(List<int> tids) => _write('best', {'tids': tids});

  /// Exclude threads [tids] from the index (`op=exclude`).
  Future<BgmIndexWriteResult> exclude(List<int> tids) => _write('exclude', {'tids': tids});

  /// Put threads [tids] back in the queue of the plugin's matching (`op=requeue`).
  Future<BgmIndexWriteResult> requeue(List<int> tids) => _write('requeue', {'tids': tids});

  /// Confirm the matches of threads [tids] (`op=confirm`).
  Future<BgmIndexWriteResult> confirm(List<int> tids) => _write('confirm', {'tids': tids});

  /// Match thread [tid] again (`op=rematch`); the result has the new subjects, score and whether Bangumi limited it.
  Future<BgmIndexWriteResult> rematch(int tid) => _write('rematch', {'tid': tid});

  /// Link every thread of subject [sid] to subjects [toSids] instead (`op=move`).
  ///
  /// Throws [ArgumentError] when [toSids] holds [sid]: the plugin refuses a move onto itself, so it is not sent.
  Future<BgmIndexWriteResult> move(int sid, List<int> toSids) {
    if (toSids.contains(sid)) {
      throw ArgumentError.value(toSids, 'toSids', 'holds the subject moved');
    }
    return _write('move', {'sid': sid, 'sids': toSids});
  }

  /// Set the names and summaries [ov] of subject [sid] (`op=override`), by the keys of [BgmIndexModSubject.auto]
  /// (`name_cn`, `summary_tw`…); sent as `ov[key]`.
  Future<BgmIndexWriteResult> override(int sid, Map<String, String> ov) => _write('override', {'sid': sid, 'ov': ov});

  /// Fetch subject [sid] from Bangumi again (`op=refresh`).
  Future<BgmIndexWriteResult> refresh(int sid) => _write('refresh', {'sid': sid});

  /// Undo the operation [batch] (`op=undo`); a member who is no administrator may undo only their own.
  Future<BgmIndexUndoResult> undo(int batch) async {
    final result = BgmIndexUndoResult.fromJson(await _mod('undo', {'batch': batch}, write: true));
    info('op undo done: ${result.count} restored, ${result.skipped} skipped');
    return result;
  }
}
