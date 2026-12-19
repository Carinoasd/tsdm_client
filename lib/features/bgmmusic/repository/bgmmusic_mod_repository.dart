import 'dart:convert';

import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:fpdart/fpdart.dart';
import 'package:html/parser.dart' as html_parser;
import 'package:tsdm_client/constants/url.dart';
import 'package:tsdm_client/exceptions/exceptions.dart';
import 'package:tsdm_client/features/bgmmusic/models/bgmmusic_mod.dart';
import 'package:tsdm_client/features/bgmmusic/repository/bgmmusic_shared.dart';
import 'package:tsdm_client/features/form_post/models/form_post.dart';
import 'package:tsdm_client/shared/providers/net_client_provider/net_client_provider.dart';
import 'package:tsdm_client/utils/logger.dart';

/// The editor of the forum's music index plugin (`bgmmusic` 1.7.0): `plugin.php?id=bgmmusic:mod`, its page for the
/// configuration and `&op=OP` (POST with the form hash) for every read and write. The sibling of the Bangumi index's
/// editor in `BgmIndexRepository`, with the same guarantees. Every url is built on [baseUrl]: nothing of a particular
/// forum is written here.
///
/// Bound to the account it was made for: a request when another account is logged in, or an answer that came after
/// the account changed, is [IdentityChangedException].
///
/// The form hash comes from the editor's page ([editorConf]) and is kept for the account in this run. An `op` the
/// plugin refused for its form hash (HTTP 400 `bad_request`) was not carried out, so the form hash is asked again and
/// the `op` sent once more; nothing else is ever sent again: a write without an answer, or with an answer that is no
/// JSON, has an unknown outcome ([BgmMusicFailure.outcomeUnknown]; [BgmMusicFailure.unreadable] is of a read only).
/// That matters most for a release typed in by hand, which the plugin creates anew every time it is sent.
final class BgmMusicModRepository with LoggerMixin {
  /// Transports are injected so the plugin is tested without a forum.
  BgmMusicModRepository({
    required int? Function() currentUid,
    required Future<BgmMusicHttp?> Function(String url) get,
    required Future<BgmMusicHttp?> Function(String url, Map<String, String> body) post,
  }) : _currentUid = currentUid,
       _ownerUid = currentUid() ?? 0,
       _get = get,
       _post = post;

  /// The requests of [client]: every status the plugin tells a refusal by is an answer, the page's text kept as it
  /// came, a POST sent once and without the app API's write mode (`tsdmapp=json`), which would change the forum's
  /// answer. Anything the client tells as a failure is no answer: also a redirect of an `op`, which is not followed
  /// (following it would send the `op` again).
  factory BgmMusicModRepository.network(NetClientProvider client, {required int? Function() currentUid}) {
    BgmMusicHttp? answer(Either<AppException, Response<dynamic>> result) => switch (result) {
      Right(:final value) => (status: value.statusCode ?? 0, data: value.data),
      Left() => null,
    };
    return BgmMusicModRepository(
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
            .postForm(
              url,
              data: body,
              tsdmAppJson: false,
              singleAttempt: true,
              acceptStatus: _errorStatuses,
              receiveTimeout: modTimeout,
            )
            .run(),
      ),
    );
  }

  static final Set<int> _errorStatuses = {for (var s = 400; s < 600; s++) s};

  /// How long an `op` of the editor is waited for. The plugin asks outside sites before it answers (Bangumi and the
  /// stores for a search, a page to import for every url of an `assign`, the whole matching for a `rematch`), all
  /// within the 120 s it gives itself (`set_time_limit(120)` of mod.inc.php); its own page waits without a limit.
  /// After the client's 60 s a write the plugin then carries out would be told as of unknown outcome, and a read as
  /// unanswered.
  ///
  /// The Android client does not take this time: it chooses its own by the url (`isBgmIndexMod` of `HttpClient.kt`),
  /// which has to name `bgmmusic:mod` beside `bgmindex:mod` for an `op` to be waited for this long there.
  static const modTimeout = Duration(seconds: 125);

  /// The limits of [search] the web page offers (mod.js), in its order; the pages list these.
  static const searchLimits = [10, 25, 50];

  /// How many pages `assign` and `move` import at most (mod.inc.php): the plugin drops the rest without a word.
  static const maxUrls = 10;

  static final _importable = RegExp(r'^https?://\S+$', caseSensitive: false);

  /// Whether the plugin takes [url] as a page to import (`urls` of mod.inc.php): an http(s) address without white
  /// space, of at most 2000 bytes (PHP's `strlen` counts bytes, so an address with other than ASCII letters is
  /// longer than it looks). The plugin drops any other without a word and without `partial`, so [assign] and [move]
  /// refuse it; a page asks this before it lets a search result be picked, together with [maxUrls].
  static bool importable(String url) => _importable.hasMatch(url) && utf8.encode(url).length <= 2000;

  /// The editor's form hash of each account in this run.
  static final _formHashes = <int, String>{};

  /// Forget everything kept in this run.
  @visibleForTesting
  static void resetMemory() => _formHashes.clear();

  final int? Function() _currentUid;
  final int _ownerUid;
  final Future<BgmMusicHttp?> Function(String url) _get;
  final Future<BgmMusicHttp?> Function(String url, Map<String, String> body) _post;

  /// The account the repository is bound to.
  int get ownerUid => _ownerUid;

  /// Whether the account the repository is bound to is still the one logged in: every request checks it
  /// ([IdentityChangedException]).
  bool get isCurrent => (_currentUid() ?? 0) == _ownerUid;

  void _checkIdentity() {
    if (!isCurrent) {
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

  /// Whether a write answered [answer] may have changed the index: carried out (a 200 with the plugin's JSON and no
  /// error), or with an unknown outcome (no answer, or one that is not the plugin's JSON). The plugin's refusal (its
  /// JSON with an error, `bad_request` included) changed nothing.
  static bool _mayHaveChanged(BgmMusicHttp? answer) {
    if (answer == null) return true;
    final json = _json(answer.data);
    if (json == null) return true;
    return answer.status == 200 && formPostText(json['error']).isEmpty;
  }

  /// The text of the `data-conf` attribute of the editor's page [html], its HTML entities decoded; null when the page
  /// has none.
  @visibleForTesting
  static String? dataConfOf(String html) =>
      html.contains('data-conf') ? html_parser.parse(html).querySelector('[data-conf]')?.attributes['data-conf'] : null;

  /// The editor's configuration of this account (the editor's page, its `data-conf`), its form hash kept for the
  /// `op`s. Null when the page has none: the member may edit no music board, is not logged in, or the forum has not
  /// finished updating the plugin (the forum's message page in all three cases).
  ///
  /// Throws [BgmMusicException] ([BgmMusicFailure.noAnswer]) when no answer came, [IdentityChangedException] when
  /// the account changed.
  Future<BgmMusicEditorConf?> editorConf() async {
    _checkIdentity();
    final answer = await _get(bgmMusicModUrl);
    _checkIdentity();
    if (answer == null) {
      throw const BgmMusicException(BgmMusicFailure.noAnswer);
    }
    final data = answer.data;
    final conf = answer.status == 200 && data is String ? BgmMusicEditorConf.fromJson(_json(dataConfOf(data))) : null;
    if (conf == null) {
      _formHashes.remove(_ownerUid);
      debug('no editor configuration (status ${answer.status})');
      return null;
    }
    _formHashes[_ownerUid] = conf.formHash;
    debug('editor configuration: $conf');
    return conf;
  }

  /// The form body of [params] as the editor's web page (`mod.js`, `post()`) writes it: a list joined by commas
  /// (`tids=1,2,3`), a map as PHP array fields (`m[name]=…`, `ov[name_cn]=…`), a null left out.
  static Map<String, String> _body(Map<String, Object?> params) => {
    for (final MapEntry(:key, :value) in params.entries)
      ...switch (value) {
        null => const <String, String>{},
        final Iterable<Object?> list => {key: list.join(',')},
        final Map<Object?, Object?> map => {for (final e in map.entries) '$key[${e.key}]': '${e.value ?? ''}'},
        _ => {key: '$value'},
      },
  };

  /// The failure of an answer with [status] and its JSON [json] (null when it is none). An answer that is no JSON
  /// tells nothing of what the plugin did: for a [write] that is an unknown outcome, the same as no answer (the
  /// status is kept), so that a page has one case to handle.
  static BgmMusicException _failure(int status, Map<String, dynamic>? json, {required bool write}) {
    if (json == null) {
      return BgmMusicException(write ? BgmMusicFailure.outcomeUnknown : BgmMusicFailure.unreadable, status: status);
    }
    final code = formPostText(json['error']);
    final kind = switch ((status, code)) {
      (403, 'no_permission') => BgmMusicFailure.noPermission,
      (403, 'no_thread') => BgmMusicFailure.noThread,
      // 404 of op=subject, 200 of op=refresh (a release typed in by hand) and op=override: the same meaning.
      (_, 'no_subject') => BgmMusicFailure.noSubject,
      (400, 'bad_op') => BgmMusicFailure.badOp,
      (400, 'bad_request') => BgmMusicFailure.badRequest,
      (200, 'busy') => BgmMusicFailure.busy,
      (200, 'bad_subject') => BgmMusicFailure.badSubject,
      (200, 'not_upgraded') => BgmMusicFailure.notUpgraded,
      (200, 'no_name') => BgmMusicFailure.noName,
      (200, 'too_fast') => BgmMusicFailure.tooFast,
      _ => BgmMusicFailure.other,
    };
    return BgmMusicException(kind, code: code, status: status, limited: formPostFlag(json['limited']));
  }

  /// Send `op` [op] with [params] and the form hash; its JSON answer. [write] whether it changes the index: then an
  /// answer that did not come, or that is no JSON, is [BgmMusicFailure.outcomeUnknown].
  ///
  /// Without a form hash kept, the editor's page is asked first. A `bad_request` (the form hash missing or stale: not
  /// carried out) asks the page again and sends once more; nothing else is sent again.
  ///
  /// Throws [BgmMusicException] for a refusal, a failure or no editor ([BgmMusicFailure.notEditor]);
  /// [IdentityChangedException] when the account changed.
  Future<Map<String, dynamic>> _mod(String op, Map<String, Object?> params, {required bool write}) async {
    final body = _body(params);
    for (var attempt = 0; ; attempt++) {
      var hash = _formHashes[_ownerUid];
      if (hash == null) {
        hash = (await editorConf())?.formHash;
        if (hash == null) {
          throw const BgmMusicException(BgmMusicFailure.notEditor);
        }
      }
      _checkIdentity();
      final answer = await _post('$bgmMusicModUrl&op=$op', {...body, 'formhash': hash});
      // Before the identity check: the write went out for this account's session whoever is logged in by now, and
      // the pages of whoever is read the index again.
      if (write && _mayHaveChanged(answer)) {
        bgmMusicChanges.value++;
      }
      _checkIdentity();
      if (answer == null) {
        warning('op $op: no answer${write ? ', outcome unknown' : ''}');
        throw BgmMusicException(write ? BgmMusicFailure.outcomeUnknown : BgmMusicFailure.noAnswer);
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
      final failure = _failure(answer.status, json, write: write);
      debug('op $op failed: $failure');
      throw failure;
    }
  }

  /// A page of tab [tab] of the editor (`op=list`): of board [fid] (all the member may edit when null, or when the
  /// member may not edit [fid]), page [page] (from 1), the threads whose title holds [kw] when given (a number is
  /// taken as a thread id). The answer's counts are of the same boards.
  Future<BgmMusicModList> list(BgmMusicTab tab, {int? fid, int page = 1, String? kw}) async => BgmMusicModList.fromJson(
    await _mod('list', {'tab': tab.name, 'fid': fid, 'page': page, 'kw': kw}, write: false),
  );

  /// A page of the log of operations (`op=log`), page [page] (from 1), the newest batches first.
  ///
  /// The plugin's log is of every board: it takes no board. A member who is no site administrator gets only their
  /// own batches.
  Future<BgmMusicModLog> log({int page = 1}) async =>
      BgmMusicModLog.fromJson(await _mod('log', {'page': page}, write: false));

  /// Thread [tid] as the editor matches it (`op=thread`): its first post, links, candidates, what the plugin read
  /// from its title and the hand-typed form prefilled from it.
  Future<BgmMusicModThread> thread(int tid) async => BgmMusicModThread.fromJson(
    await _mod('thread', {
      'tids': [tid],
    }, write: false),
  );

  /// The releases source [source] finds for [kw] (`op=search`), [limit] of them (one of [searchLimits]). [source] is
  /// a key of the configuration's sources ([BgmMusicEditorConf.sources]); one the plugin does not know is searched as
  /// `bgm`. [kw] is a name, or the address of a release's page, which the plugin reads whatever the source.
  ///
  /// A result of the index or of Bangumi has an id; one of an outside source only its page
  /// ([BgmMusicItem.url]). The plugin lets a member search an outside source once in two seconds: sooner is
  /// [BgmMusicFailure.tooFast] (`local` is never refused so).
  ///
  /// Throws [ArgumentError] for another limit.
  Future<BgmMusicItems> search(String kw, {String source = 'bgm', int limit = 25}) async {
    if (!searchLimits.contains(limit)) {
      throw ArgumentError.value(limit, 'limit', 'one of $searchLimits');
    }
    return BgmMusicItems.fromJson(await _mod('search', {'src': source, 'kw': kw, 'limit': limit}, write: false));
  }

  /// The music Bangumi links to the works of release [sid] (`op=related`): the songs, soundtracks and concerts of
  /// the same anime, each with its relation in [BgmMusicItem.platform]. Only a release with an id can be asked.
  Future<BgmMusicItems> related(int sid) async =>
      BgmMusicItems.fromJson(await _mod('related', {'sid': sid}, write: false));

  /// Release [sid] as the editor edits it (`op=subject`): its names and summary, fetched and set, and the hand-typed
  /// form when it was typed in by hand. [BgmMusicFailure.noSubject] when the index has no such release.
  Future<BgmMusicModSubject> subjectInfo(int sid) async =>
      BgmMusicModSubject.fromJson(await _mod('subject', {'sid': sid}, write: false));

  Future<BgmMusicWriteResult> _write(String op, Map<String, Object?> params) async {
    final result = BgmMusicWriteResult.fromJson(await _mod(op, params, write: true));
    info('op $op done, batch ${result.batch}');
    return result;
  }

  /// [urls] as the plugin reads `urls`: joined by line breaks (a comma may be part of an address).
  ///
  /// Throws [ArgumentError] for what the plugin would drop without a word, so that a release picked is never lost
  /// silently: more than [maxUrls] pages, or an address that is not [importable].
  static String _urls(List<String> urls) {
    if (urls.length > maxUrls) {
      throw ArgumentError.value(urls.length, 'urls', 'more than $maxUrls pages');
    }
    for (final url in urls) {
      if (!importable(url)) {
        throw ArgumentError.value(url, 'urls', 'not an address the plugin takes');
      }
    }
    return urls.join('\n');
  }

  /// Link threads [tids] to the releases [sids] (known by id) and [urls] (pages of outside sources, which the plugin
  /// imports first), replacing what they were linked to (`op=assign`). See [bgmMusicTargets] for the two lists of a
  /// set of picked results.
  ///
  /// The result tells the ids of the releases linked ([BgmMusicWriteResult.sids], those just imported among them),
  /// whether some could not be read ([BgmMusicWriteResult.partial]) and, for one thread, the threads of the same
  /// title and artist not matched yet ([BgmMusicWriteResult.same]). When none could be read the plugin refuses with
  /// [BgmMusicFailure.badSubject], [BgmMusicException.limited] telling whether an outside site limited it.
  ///
  /// Fails with [ArgumentError] (through the returned future, as every refusal of this class, nothing sent) when no
  /// release is given: unlike the Bangumi index's, this plugin never takes "nothing"
  /// as "exclude" (that is [exclude]) and would answer `bad_subject`.
  Future<BgmMusicWriteResult> assign(
    List<int> tids, {
    List<int> sids = const [],
    List<String> urls = const [],
  }) async {
    if (sids.isEmpty && urls.isEmpty) {
      throw ArgumentError.value(sids, 'sids', 'no release given');
    }
    return _write('assign', {'tids': tids, 'sids': sids, 'urls': _urls(urls)});
  }

  /// Create the release typed in by hand [form] and link threads [tids] to it (`op=manual` without `sid`). The
  /// result has the new release ([BgmMusicWriteResult.sid]) and, for one thread, the threads of the same title and
  /// artist. [BgmMusicFailure.noName] when the form has no name.
  ///
  /// The plugin creates another release every time this is sent.
  Future<BgmMusicWriteResult> manualAssign(List<int> tids, BgmMusicManual form) =>
      _write('manual', {'tids': tids, 'm': form.toFields()});

  /// Replace the release typed in by hand [sid] with [form] (`op=manual` with `sid`). [BgmMusicFailure.noName] when
  /// the form has no name, or when [sid] is no release typed in by hand.
  Future<BgmMusicWriteResult> manualEdit(int sid, BgmMusicManual form) =>
      _write('manual', {'sid': sid, 'm': form.toFields()});

  /// Link threads [tids] each to its best candidate (`op=best`). Threads without a candidate worth taking are left
  /// as they are and not counted.
  Future<BgmMusicWriteResult> best(List<int> tids) => _write('best', {'tids': tids});

  /// Exclude threads [tids] from the index (`op=exclude`).
  Future<BgmMusicWriteResult> exclude(List<int> tids) => _write('exclude', {'tids': tids});

  /// Put threads [tids] back in the queue of the plugin's matching (`op=requeue`).
  Future<BgmMusicWriteResult> requeue(List<int> tids) => _write('requeue', {'tids': tids});

  /// Confirm the automatic matches of threads [tids] (`op=confirm`): they leave the doubt tab.
  Future<BgmMusicWriteResult> confirm(List<int> tids) => _write('confirm', {'tids': tids});

  /// Match thread [tid] again now (`op=rematch`), also a title the plugin skipped as "not a release"; the result has
  /// the releases found ([BgmMusicWriteResult.sids], empty for none), the score and whether an outside site limited
  /// the plugin. The plugin matches one thread a call.
  Future<BgmMusicWriteResult> rematch(int tid) => _write('rematch', {
    'tids': [tid],
  });

  /// Link every thread of release [sid] the member may edit to the releases [toSids] and [toUrls] instead
  /// (`op=move`).
  ///
  /// Fails with [ArgumentError] when no target is given or [toSids] holds [sid]: the plugin needs a target other than
  /// the release itself (it drops [sid] from the targets and answers `bad_subject` when none is left), so it is not
  /// sent.
  Future<BgmMusicWriteResult> move(int sid, {List<int> toSids = const [], List<String> toUrls = const []}) async {
    if ((toSids.isEmpty && toUrls.isEmpty) || toSids.contains(sid)) {
      throw ArgumentError.value(toSids, 'toSids', 'no target, or holds the release moved');
    }
    return _write('move', {'sid': sid, 'sids': toSids, 'urls': _urls(toUrls)});
  }

  /// Set the names and the summary [ov] of release [sid] (`op=override`), by the keys of
  /// [BgmMusicModSubject.overrideKeys]; sent as `ov[key]`. A key with an empty text takes that override away (the
  /// fetched value shows again); a key left out is not touched.
  ///
  /// Fails with [ArgumentError] for another key, which the plugin would ignore.
  Future<BgmMusicWriteResult> override(int sid, Map<String, String> ov) async {
    for (final key in ov.keys) {
      if (!BgmMusicModSubject.overrideKeys.contains(key)) {
        throw ArgumentError.value(key, 'ov', 'not one of ${BgmMusicModSubject.overrideKeys}');
      }
    }
    return _write('override', {'sid': sid, 'ov': ov});
  }

  /// Fetch release [sid] again (`op=refresh`): from Bangumi when it is a subject of Bangumi, and the stores' data.
  /// A release typed in by hand has nothing to fetch: [BgmMusicFailure.noSubject]. The result's
  /// [BgmMusicWriteResult.limited] is true when some of the data will come later. A refresh is no batch: it cannot
  /// be undone.
  Future<BgmMusicWriteResult> refresh(int sid) => _write('refresh', {'sid': sid});

  /// Undo the operation [batch] (`op=undo`); a member who is no site administrator may undo only their own. A large
  /// batch is undone in parts: while the result's [BgmMusicUndoResult.left] is above 0, the same batch is undone
  /// again.
  Future<BgmMusicUndoResult> undo(int batch) async {
    final result = BgmMusicUndoResult.fromJson(await _mod('undo', {'batch': batch}, write: true));
    info('op undo done: ${result.count} restored, ${result.skipped} skipped, ${result.left} left');
    return result;
  }
}
