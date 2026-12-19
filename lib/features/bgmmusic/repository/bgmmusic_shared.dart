/// What the two repositories of the music index plugin (`bgmmusic`) share: where the plugin is, what an answer and a
/// failure look like, and the stamp that tells the pages the index changed.
library;

import 'package:flutter/foundation.dart';
import 'package:tsdm_client/constants/url.dart';

/// The plugin's page (the music wall of the forum's own web page; with `embed=1` a bare page, used as the probe).
const bgmMusicPageUrl = '$baseUrl/plugin.php?id=bgmmusic';

/// The read endpoint.
const bgmMusicApiUrl = '$baseUrl/plugin.php?id=bgmmusic:api';

/// The editor's endpoint (its page without `op`).
const bgmMusicModUrl = '$baseUrl/plugin.php?id=bgmmusic:mod';

/// An answer of the forum to a request of the music index plugin: the HTTP status and the body as it came (a text, or
/// a JSON object dio decoded). Null when no answer came (no network, a timeout).
typedef BgmMusicHttp = ({int status, Object? data});

/// Why a request of the plugin failed ([BgmMusicException.kind]).
enum BgmMusicFailure {
  /// HTTP 403 `no_permission`: the member may not edit this board, this release, or undo this operation.
  noPermission,

  /// HTTP 403 `no_thread`: the thread is gone, or not in a board the member edits.
  noThread,

  /// `no_subject`: no such release (HTTP 404 of `op=subject`, HTTP 200 of `op=override` and `op=refresh`).
  noSubject,

  /// HTTP 400 `bad_op`: the plugin knows no such operation (an app newer than the plugin).
  badOp,

  /// HTTP 200 `busy`: someone else is changing the index; try again later. Nothing was changed.
  busy,

  /// HTTP 200 `bad_subject`: none of the releases given could be used (not found, the page could not be read, or the
  /// fetch was limited: see [BgmMusicException.limited]), or a move has no target other than its source.
  badSubject,

  /// HTTP 400 `bad_request`, again with a form hash asked afresh: the request was not carried out.
  badRequest,

  /// The member is no editor: the editor's page has no configuration (no permission, not logged in).
  notEditor,

  /// `not_upgraded`: the forum has the plugin's files of 1.7.0 but has not run its upgrade yet. Nothing was changed.
  notUpgraded,

  /// HTTP 200 `no_name`: a release typed in by hand has no name.
  noName,

  /// HTTP 200 `too_fast`: an outside source was searched less than two seconds after the search before.
  tooFast,

  /// A read got no answer (no network, a timeout).
  noAnswer,

  /// A write got no answer, or one that is no JSON (another page: the forum's message, a maintenance page; its
  /// status is kept in [BgmMusicException.status]): it may or may not have been carried out. It is not sent again;
  /// the UI should reload what it shows (and the log tells).
  outcomeUnknown,

  /// The answer of a read was no JSON (another page: the forum's message, a maintenance page). A write answered so
  /// is [outcomeUnknown].
  unreadable,

  /// Another error of the plugin, or another error status: see [BgmMusicException.code] and
  /// [BgmMusicException.status].
  other,
}

/// A request of the music index plugin failed: [kind] why, [code] the plugin's `error` (empty when none), [status] the
/// HTTP status (0 when no answer came), [limited] whether an outside site limited the plugin's requests meanwhile.
final class BgmMusicException implements Exception {
  /// Constructor.
  const BgmMusicException(this.kind, {this.code = '', this.status = 0, this.limited = false});

  /// Why.
  final BgmMusicFailure kind;

  /// The plugin's code, empty when it gave none.
  final String code;

  /// The HTTP status, 0 when no answer came.
  final int status;

  /// The plugin's `limited`: an outside site (Bangumi, a store) limited its requests, so what it could not fetch may
  /// well exist; trying again later may work. False when the answer has none.
  final bool limited;

  @override
  String toString() => 'BgmMusicException(${kind.name}, $code, $status${limited ? ', limited' : ''})';
}

/// Bumped whenever the music index may have changed through this app: after a write or an undo the plugin carried
/// out, and after one whose outcome is unknown. A refusal changed nothing and leaves it. Pages that show the index
/// read it again when it moved since they last read (as `BgmIndexRepository.changes` for the Bangumi index).
final ValueNotifier<int> bgmMusicChanges = ValueNotifier(0);
