import 'dart:convert';
import 'dart:isolate';

import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:fpdart/fpdart.dart';
import 'package:tsdm_client/constants/url.dart';
import 'package:tsdm_client/exceptions/exceptions.dart';
import 'package:tsdm_client/features/bgmmusic/models/bgmmusic.dart';
import 'package:tsdm_client/features/bgmmusic/repository/bgmmusic_shared.dart';
import 'package:tsdm_client/features/form_post/models/form_post.dart';
import 'package:tsdm_client/features/form_post/repository/form_post_repository.dart';
import 'package:tsdm_client/shared/providers/net_client_provider/net_client_provider.dart';
import 'package:tsdm_client/utils/logger.dart';

/// What the plugin says of a board ([BgmMusicRepository.probe]); also why a wall could not be shown
/// ([BgmMusicWallUnavailable]).
sealed class BgmMusicAccess {
  const BgmMusicAccess();
}

/// The board has a music wall: it is a music board, or a category or parent of music boards (asked without a board:
/// the plugin has at least one music board). The probe's page tells nothing more; names and rights come with the wall.
final class BgmMusicAvailable extends BgmMusicAccess {
  /// Constructor.
  const BgmMusicAvailable();
}

/// The plugin is there but has no wall for the board. [code] is the plugin's:
///
/// - `forum_disabled` (HTTP 404 of the wall; also what the probe's page means when it is not the music page): the
///   board is no music board nor a parent of one, or the plugin has no board at all;
/// - `forum_not_found` (HTTP 403 of the wall, unlike the Bangumi index's 404): it is, but none of its music boards
///   can be shown (closed, gone, or a category).
///
/// Both hold until the forum's settings change, so both are kept like an answer.
final class BgmMusicDisabled extends BgmMusicAccess {
  /// Constructor.
  const BgmMusicDisabled([this.code = 'forum_disabled']);

  /// The plugin's code.
  final String code;
}

/// The member may not see any of the music boards asked for (HTTP 403): [code] `no_permission` or `forum_password`.
final class BgmMusicForbidden extends BgmMusicAccess {
  /// Constructor.
  const BgmMusicForbidden(this.code, {required this.login});

  /// The plugin's code.
  final String code;

  /// The plugin's `login` (`!$_G['uid']`): the visitor is not logged in (a guest), so signing in may grant access.
  /// False for a member, whom signing in again would not help.
  final bool login;
}

/// The forum has no music index plugin: it answered its "plugin not found" page
/// (`FormPostRepository.pluginMissingTexts`). Kept for [BgmMusicRepository.absentFor].
final class BgmMusicPluginAbsent extends BgmMusicAccess {
  /// Constructor.
  const BgmMusicPluginAbsent();
}

/// The question was not answered this time: no answer, an error status, an empty answer, a page that is neither the
/// plugin's nor a message of the forum, or (for the wall) an answer that cannot be read. Nothing is remembered; it may be asked again.
final class BgmMusicUnanswered extends BgmMusicAccess {
  /// Constructor.
  const BgmMusicUnanswered();
}

/// What asking for a music wall gave ([BgmMusicRepository.wall]).
sealed class BgmMusicWallResult {
  const BgmMusicWallResult();
}

/// The wall.
final class BgmMusicWallLoaded extends BgmMusicWallResult {
  /// Constructor.
  const BgmMusicWallLoaded(this.wall);

  /// The wall.
  final BgmMusicWall wall;
}

/// No wall: [access] tells why (never [BgmMusicAvailable]).
final class BgmMusicWallUnavailable extends BgmMusicWallResult {
  /// Constructor.
  const BgmMusicWallUnavailable(this.access);

  /// Why.
  final BgmMusicAccess access;
}

/// The read side of the forum's music index plugin (`bgmmusic` 1.7.0): whether a board is a music board (the
/// plugin's bare page), the music wall and the details of a release and of an artist
/// (`plugin.php?id=bgmmusic:api`, GET). Every url is built on [baseUrl]: nothing of a particular forum is written
/// here, and no text to show comes from here (the pages map the results to their strings).
///
/// Bound to the account it was made for: a request when another account is logged in, or an answer that came after
/// the account changed, is [IdentityChangedException]. A guest (uid 0) may read.
///
/// Nothing is ever sent twice: an answer that did not come is told ([BgmMusicUnanswered],
/// [BgmMusicFailure.noAnswer]) and the page asks again when the member does.
final class BgmMusicRepository with LoggerMixin {
  /// The transport is injected so the plugin is tested without a forum.
  BgmMusicRepository({required int? Function() currentUid, required Future<BgmMusicHttp?> Function(String url) get})
    : _currentUid = currentUid,
      _ownerUid = currentUid() ?? 0,
      _get = get;

  /// The requests of [client]: every status is an answer (the plugin tells its refusals by status) and the text is
  /// kept as it came (a large wall is decoded away from the UI isolate; the probe's page is no JSON at all).
  factory BgmMusicRepository.network(NetClientProvider client, {required int? Function() currentUid}) {
    BgmMusicHttp? answer(Either<AppException, Response<dynamic>> result) => switch (result) {
      Right(:final value) => (status: value.statusCode ?? 0, data: value.data),
      Left(value: HttpRequestFailedException(:final statusCode?)) => (status: statusCode, data: null),
      Left() => null,
    };
    return BgmMusicRepository(
      currentUid: currentUid,
      get: (url) async => answer(
        await client
            .get(
              url,
              options: Options(validateStatus: (_) => true, responseType: ResponseType.plain),
            )
            .run(),
      ),
    );
  }

  /// What only the plugin's own page holds (index.inc.php: `<div id="bgmmusic-app" …>`).
  static const _pageMark = 'id="bgmmusic-app"';

  /// How the forum wraps a message asked with `inajax=1` (`<?xml …?><root><![CDATA[…]]></root>`): what tells its
  /// own refusal of the probe's page from a page of anything else in between.
  static const _ajaxMark = '<root><![CDATA[';

  /// A wall's text longer than this is decoded in another isolate: the wall holds up to 5000 threads with their
  /// releases, artists and works. Below, it is decoded at once (the cost of an isolate is more than the decoding's).
  static const int isolateThreshold = 64 * 1024;

  /// The walls decoded in another isolate in this run, for the tests.
  @visibleForTesting
  static int wallsDecodedInIsolate = 0;

  /// The definitive answers in this run, by account and board (0: no board asked, every music board).
  static final _probes = <(int, int), BgmMusicAccess>{};

  /// The probes going on, by account and board: a second question waits for the first.
  static final _probing = <(int, int), Future<BgmMusicAccess>>{};

  /// The accounts for which the forum has no plugin, and until when: no board is asked again meanwhile.
  static final _absent = <int, DateTime>{};

  /// How long a forum without the plugin is not asked again: the plugin may be installed or turned on meanwhile, as
  /// `BgmIndexRepository.absentFor`.
  static const absentFor = Duration(hours: 1);

  /// The clock of [absentFor].
  @visibleForTesting
  static DateTime Function() now = DateTime.now;

  /// Forget everything kept in this run.
  @visibleForTesting
  static void resetMemory() {
    _probes.clear();
    _probing.clear();
    _absent.clear();
    wallsDecodedInIsolate = 0;
    now = DateTime.now;
  }

  final int? Function() _currentUid;
  final int _ownerUid;
  final Future<BgmMusicHttp?> Function(String url) _get;

  /// The account the repository is bound to, 0 for a guest: what it reads is that account's.
  int get ownerUid => _ownerUid;

  /// Whether the account the repository is bound to is still the one logged in: every request checks it
  /// ([IdentityChangedException]), and a page showing what another page read for it checks it first.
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

  /// Whether an answer [data] at 200 is the forum's own "plugin not found" page.
  static bool _pluginMissing(Object? data) =>
      data is String && FormPostRepository.pluginMissingTexts.any(data.contains);

  /// Keep the definitive answer [access] of board [fid] for this account.
  void _remember(int fid, BgmMusicAccess access) {
    switch (access) {
      case BgmMusicUnanswered():
        return;
      case BgmMusicPluginAbsent():
        _absent[_ownerUid] = now().add(absentFor);
        _probes.removeWhere((key, _) => key.$1 == _ownerUid);
      case _:
        // The plugin itself answered (a wall is asked even while the forum is held to have no plugin): it was
        // installed or turned on meanwhile, so the hour of [absentFor] is over and the probe may answer again.
        _absent.remove(_ownerUid);
        _probes[(_ownerUid, fid)] = access;
    }
  }

  /// Whether board [fid] has a music wall: [BgmMusicAvailable] for a music board (or a category or parent of music
  /// boards), [BgmMusicDisabled] for any other board, [BgmMusicPluginAbsent] for a forum without the plugin.
  ///
  /// Asked with the plugin's bare page (`plugin.php?id=bgmmusic&fid=F&embed=1&frame=app&inajax=1`), not with the
  /// read endpoint: unlike the Bangumi index's `typeid=-1`, `do=list` has no cheap form, so asking it would download
  /// and build the whole wall (up to 5000 threads) for every board the member opens. index.inc.php answers a page of
  /// under a kilobyte holding `id="bgmmusic-app"` when the board is one of the plugin's (the same `target_fids` test
  /// as `do=list`), and the forum's message otherwise (`showmessage`; `inajax` keeps it short). That message is in
  /// the forum's language and has no code, so its words are not matched, only its shape: with `inajax=1` the forum
  /// wraps its messages as `<root><![CDATA[…]]></root>`, and such an answer at 200 is taken as "not a music board".
  /// Any other page (a sign-in page of a network, a CDN's check) says nothing of the board and is no answer: kept,
  /// it would hide the entry of that board for the rest of the run although the forum never spoke. A message of the
  /// forum about something else (the site closed) has the same shape and is still taken as "not a music board".
  ///
  /// The page does not look at who asks: a music board the member may not open answers [BgmMusicAvailable] here, and
  /// its wall then tells the refusal.
  ///
  /// A definitive answer is kept for this account and board in this run, so each board is asked once; that the forum
  /// has no plugin is kept for the account for [absentFor], so no other board is asked meanwhile.
  /// [BgmMusicUnanswered] (no answer, an error status, an empty answer, a page that is not the forum's) is never
  /// kept. Another account asks again.
  ///
  /// Throws [IdentityChangedException] when the account changed.
  Future<BgmMusicAccess> probe(int fid) async {
    if (_absent[_ownerUid] case final until?) {
      if (now().isBefore(until)) {
        return const BgmMusicPluginAbsent();
      }
      _absent.remove(_ownerUid);
    }
    final key = (_ownerUid, fid);
    if (_probes[key] case final known?) {
      return known;
    }
    // Nothing is awaited before the probe is registered, so a second caller in the meantime finds it. `removeWhere`,
    // not `remove`: `whenComplete` waits for a future its callback returns, and `remove` would return this very one.
    return _probing[key] ??= _probe(fid).whenComplete(() => _probing.removeWhere((k, _) => k == key));
  }

  Future<BgmMusicAccess> _probe(int fid) async {
    _checkIdentity();
    final answer = await _get('$bgmMusicPageUrl&fid=$fid&embed=1&frame=app&inajax=1');
    _checkIdentity();
    final data = answer?.data;
    final BgmMusicAccess access;
    if (answer == null || answer.status != 200 || data is! String || data.trim().isEmpty) {
      access = const BgmMusicUnanswered();
    } else if (data.contains(_pageMark)) {
      access = const BgmMusicAvailable();
    } else if (_pluginMissing(data)) {
      access = const BgmMusicPluginAbsent();
    } else if (data.contains(_ajaxMark)) {
      access = const BgmMusicDisabled();
    } else {
      access = const BgmMusicUnanswered();
    }
    debug('probe of board $fid: ${access.runtimeType}');
    _remember(fid, access);
    return access;
  }

  /// What an answer that is no wall says.
  static BgmMusicAccess _classify(BgmMusicHttp answer, Map<String, dynamic>? json) {
    final error = formPostText(json?['error']);
    return switch (answer.status) {
      // The forum's own "plugin not found" page instead of the plugin's JSON. Any other page at 200 (the site closed
      // for maintenance, a Wi-Fi sign-in page, a CDN's check) says nothing of the plugin: it is no answer.
      200 when json == null && _pluginMissing(answer.data) => const BgmMusicPluginAbsent(),
      404 when error == 'forum_disabled' => BgmMusicDisabled(error),
      // The plugin sends it with 403 (api.inc.php: the fallback of `$denied`); 404 is what the Bangumi index sends,
      // taken too should the two ever be aligned.
      403 || 404 when error == 'forum_not_found' => BgmMusicDisabled(error),
      403 when error == 'no_permission' || error == 'forum_password' => BgmMusicForbidden(
        error,
        login: formPostFlag(json?['login']),
      ),
      _ => const BgmMusicUnanswered(),
    };
  }

  /// The music wall (`do=list`): of every music board the member may see, or of board [fid] (a music board, or a
  /// category or parent of music boards) when given and not 0.
  ///
  /// An answer that is no wall says why ([BgmMusicWallUnavailable]) and is kept as the probe's answer of [fid] is;
  /// a wall tells that [fid], and every board it names, has one, so the probe does not ask for them.
  ///
  /// Throws [IdentityChangedException] when the account changed.
  Future<BgmMusicWallResult> wall({int? fid}) async {
    final board = fid ?? 0;
    _checkIdentity();
    final answer = await _get('$bgmMusicApiUrl&do=list${board == 0 ? '' : '&fid=$board'}');
    _checkIdentity();
    if (answer == null) {
      return const BgmMusicWallUnavailable(BgmMusicUnanswered());
    }
    final data = answer.data;
    if (answer.status == 200) {
      final BgmMusicWall? wall;
      if (data is String && data.length > isolateThreshold) {
        wallsDecodedInIsolate++;
        wall = await Isolate.run(() => decodeBgmMusicWall(data));
        _checkIdentity();
      } else {
        wall = data is String ? decodeBgmMusicWall(data) : BgmMusicWall.fromJson(data);
      }
      if (wall != null) {
        debug(
          'wall of board $board: ${wall.threads.length} threads, ${wall.releases.length} releases, '
          '${wall.artists.length} artists, ${wall.works.length} works',
        );
        _remember(board, const BgmMusicAvailable());
        for (final other in wall.info.forums.keys) {
          _remember(other, const BgmMusicAvailable());
        }
        return BgmMusicWallLoaded(wall);
      }
    }
    final access = _classify(answer, _json(data));
    debug('no wall of board $board: ${access.runtimeType}');
    _remember(board, access);
    return BgmMusicWallUnavailable(access);
  }

  /// The JSON object of the details asked at [url]; null for the plugin's HTTP 404 `not_found`.
  ///
  /// Throws [BgmMusicException]: [BgmMusicFailure.noAnswer] when no answer came, [BgmMusicFailure.unreadable] when
  /// it is not the plugin's JSON (another page, whatever its status), [BgmMusicFailure.other] for another error.
  Future<Map<String, dynamic>?> _details(String url) async {
    _checkIdentity();
    final answer = await _get(url);
    _checkIdentity();
    if (answer == null) {
      throw const BgmMusicException(BgmMusicFailure.noAnswer);
    }
    final json = _json(answer.data);
    if (json == null) {
      // A 404 that is not the plugin's (a proxy's, the web server's) does not say the release is gone.
      throw BgmMusicException(BgmMusicFailure.unreadable, status: answer.status);
    }
    final code = formPostText(json['error']);
    if (answer.status == 404 && code == 'not_found') {
      return null;
    }
    if (answer.status == 200 && code.isEmpty) {
      return json;
    }
    throw BgmMusicException(
      BgmMusicFailure.other,
      code: code,
      status: answer.status,
      limited: formPostFlag(json['limited']),
    );
  }

  /// The details of release [sid] (`do=release`): its summary, info, credits, tracks and stores. Null when the plugin
  /// has no such release (HTTP 404 `not_found`).
  ///
  /// Throws [BgmMusicException] when no answer came, it could not be read, or it was another error;
  /// [IdentityChangedException] when the account changed.
  Future<BgmMusicReleaseDetail?> release(int sid) async {
    final json = await _details('$bgmMusicApiUrl&do=release&sid=$sid');
    return json == null ? null : BgmMusicReleaseDetail.fromJson(json, sid: sid);
  }

  /// The details of artist [aid] (`do=artist`): the summary. Null when the plugin has no such artist (HTTP 404
  /// `not_found`).
  ///
  /// Throws as [release].
  Future<BgmMusicArtistDetail?> artist(int aid) async {
    final json = await _details('$bgmMusicApiUrl&do=artist&aid=$aid');
    return json == null ? null : BgmMusicArtistDetail.fromJson(json, aid: aid);
  }
}
