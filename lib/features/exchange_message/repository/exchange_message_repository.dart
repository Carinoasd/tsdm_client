import 'dart:async';
import 'dart:io' if (dart.library.js) 'package:web/web.dart';

import 'package:flutter/foundation.dart';
import 'package:fpdart/fpdart.dart';
import 'package:tsdm_client/constants/url.dart';
import 'package:tsdm_client/exceptions/exceptions.dart';
import 'package:tsdm_client/features/exchange_message/models/exchange_message.dart';
import 'package:tsdm_client/features/tsdmapp/small_form.dart' show currentLoginUid;
import 'package:tsdm_client/features/tsdmapp/tsdmapp_api.dart';
import 'package:tsdm_client/features/tsdmapp/v4.dart';
import 'package:tsdm_client/instance.dart';
import 'package:tsdm_client/shared/providers/net_client_provider/net_client_provider.dart';

/// The forum asked to log in: the session of the account ended.
final class ExchangeLoginRequired implements Exception {
  /// Constructor.
  const ExchangeLoginRequired();
}

/// The forum gave no usable answer: the request failed, the plugin has no exchange messages after all (`installed 0`,
/// `supported 0`, an older plugin), or it answered something else. The pages open the web page then.
final class ExchangeNotAnswered implements Exception {
  /// Constructor.
  const ExchangeNotAnswered();
}

/// The forum answered that it could not build the page this time (`error: unknown` of the history, the exchange
/// plugin's own failure to keep the current content): a failed load, retried by the member.
final class ExchangePageFailed implements Exception {
  /// Constructor.
  const ExchangePageFailed();
}

/// A write got no answer at all (a timeout, no network): the forum may still be carrying it out.
final class ExchangeNoAnswer implements Exception {
  /// Constructor.
  const ExchangeNoAnswer();
}

/// The message (the mirror under review, the dead-link report) is none of the account's, or there is no such one; the
/// account may not open the page (the moderators' management, the history of a content): the forum's own words in
/// [message], its `message_key` in [key].
final class ExchangeMessageNotFound implements Exception {
  /// Constructor.
  const ExchangeMessageNotFound(this.message, {this.key = ''});

  /// The forum's message.
  final String message;

  /// The plugin's `message_key`, empty when it gave none.
  final String key;
}

/// The unread counts of the exchange messages last told for an account (`hhmsg` of `notify`, `counts` of the list and
/// the detail): the badge of the entry. Kept with the account's uid, so another account never shows them.
abstract final class ExchangeCountsStore {
  /// The counts and the account they are of; null until an answer told them.
  static final ValueNotifier<({int uid, ExchangeCounts counts})?> latest = ValueNotifier(null);

  /// Keep [counts] for [uid]; nothing for no account or no counts.
  static void note(int uid, ExchangeCounts? counts) {
    if (uid <= 0 || counts == null) {
      return;
    }
    latest.value = (uid: uid, counts: counts);
  }

  /// Keep the counts of the first page of a `notify` answer [json] (only that page names them; a later page and the
  /// web page path name none, which tells nothing).
  static void noteNotify(Map<String, dynamic>? json) {
    if (json == null || json['ok'] != 1) {
      return;
    }
    note(tsdmAppInt(json['uid']), ExchangeCounts.fromApi(json['hhmsg']));
  }

  static final Set<int> _opened = {};

  /// The message [hhid] was opened in this run of the app, which marked it read on the forum.
  static void noteOpened(int hhid) => _opened.add(hhid);

  /// Whether the message [hhid] was opened in this run of the app ([noteOpened]).
  static bool wasOpened(int hhid) => _opened.contains(hhid);

  /// The unread exchange messages of [uid] last told, 0 when nothing was told for that account.
  static int unreadOf(int? uid) {
    final v = latest.value;
    return uid != null && v != null && v.uid == uid ? v.counts.unread : 0;
  }

  /// The number of the entry of [uid] last told, as the forum's navigation bar adds it up ([ExchangeCounts.total]);
  /// 0 when nothing was told for that account.
  static int totalOf(int? uid) {
    final v = latest.value;
    return uid != null && v != null && v.uid == uid ? v.counts.total : 0;
  }
}

/// Reads the exchange messages of the account logged in from the app API (`action=hhmsg`, `action=hhmsgview`,
/// plugin 4.3.0) and, with plugin 4.4.0, the mirrors an author received (`hhmirrors`, `hhmirror`); with plugin 4.5.0
/// the account's own mirrors (`hhmymirrors`), the rankings (`hhranking`), the dead-link reports it received
/// (`hhalerts`, `hhalert`), the moderators' management (`hhstaff`) and the history of a content (the thread page with
/// `hhhistory=1`). Sends the exchange plugin's own forms back to its page (a mirror submitted, a dead link reported, a
/// mirror confirmed or cancelled, a report repaired, a mirror confirmed, cancelled or revoked by a moderator).
///
/// Only asked once `status` said the plugin has them ([TsdmAppApi.knowsExchangeMessages],
/// [TsdmAppApi.knowsExchangeMirrors], [TsdmAppApi.knowsExchangeTools]); the pages open the forum's web page otherwise. Opening a message marks it read
/// on the forum, as the web page does: [detail] is sent only when the member opens one, never ahead of it. Every
/// write is sent once ([postTsdmAppV4]: no transport retry) and only when the member asked for it.
final class ExchangeMessageRepository {
  /// Transports are injected so the pages are tested without a forum.
  ExchangeMessageRepository({
    Future<Map<String, dynamic>?> Function(String action, Map<String, String> query)? ask,
    Future<Object?> Function(String url, Map<String, String> data)? post,
    Future<Object?> Function(String url)? page,
    void Function()? onUnknown,
    int Function()? currentUid,
  }) : _ask = ask ?? ((action, query) => TsdmAppApi.askWaiting(getIt.get<NetClientProvider>(), action, query)),
       _post = post ?? _networkPost,
       _page = page ?? _networkPage,
       _onUnknown = onUnknown ?? (ask == null ? _forgetStatus : null),
       _currentUid = currentUid ?? currentLoginUid;

  static Future<Object?> _networkPost(String url, Map<String, String> data) async =>
      switch (await postTsdmAppV4(getIt.get<NetClientProvider>(), url, data).run()) {
        Right(:final value) => value,
        // The forum's HTTP 503 page of a stale form hash is an answer (not JSON); a timeout is none.
        Left() => throw const ExchangeNoAnswer(),
      };

  /// A forum page asked in the JSON mode of plugin 4.0.0 ([withTsdmAppV4Page]); the answer as it came.
  static Future<Object?> _networkPage(String url) async =>
      switch (await getIt.get<NetClientProvider>().get(withTsdmAppV4Page(url)).run()) {
        Right(:final value) when value.statusCode == HttpStatus.ok => value.data,
        Right(:final value) => throw HttpRequestFailedException(value.statusCode),
        Left(:final value) => throw value,
      };

  /// A write answered with something that is not a write result: the plugin or the exchange plugin may have changed
  /// (switched off, updated), so what `status` says is asked again.
  static void _forgetStatus() {
    TsdmAppApi.forgetStatus();
    unawaited(TsdmAppApi.ensureStatus(getIt.get<NetClientProvider>()));
  }

  final Future<Map<String, dynamic>?> Function(String action, Map<String, String> query) _ask;
  final Future<Object?> Function(String url, Map<String, String> data) _post;
  final Future<Object?> Function(String url) _page;
  final void Function()? _onUnknown;
  final int Function() _currentUid;

  /// Page [page] of the list, only the unread ones with [unreadOnly].
  ///
  /// Throws [ExchangeLoginRequired] when the forum asked to log in, [IdentityChangedException] when the account
  /// changed meanwhile (or the answer was served to another one), [ExchangeNotAnswered] for anything else that is no
  /// list.
  Future<ExchangeMessageList> list({int page = 1, bool unreadOnly = false}) async {
    final uid = _accountUid();
    final json = await _ask('hhmsg', {if (page > 1) 'page': '$page', if (unreadOnly) 'unread': '1'});
    _checkAnswer(uid, json);
    final answer = ExchangeMessageList.fromApi(json);
    if (answer == null) {
      throw const ExchangeNotAnswered();
    }
    _checkServed(uid, answer.viewerUid);
    ExchangeCountsStore.note(uid, answer.counts);
    return answer;
  }

  /// The message [hhid], marked read on the forum by this very request.
  ///
  /// Throws as [list] does, and [ExchangeMessageNotFound] for a message that is none of the account's.
  Future<ExchangeMessageDetail> detail(int hhid) async {
    final uid = _accountUid();
    final json = await _ask('hhmsgview', {'hhid': '$hhid'});
    _checkAnswer(uid, json);
    if (json != null && json['ok'] == 0 && json['message_key'] == 'hhmsg_not_found') {
      throw ExchangeMessageNotFound(tsdmAppText(json['message']));
    }
    final answer = ExchangeMessageDetail.fromApi(json);
    if (answer == null) {
      throw const ExchangeNotAnswered();
    }
    _checkServed(uid, answer.viewerUid);
    ExchangeCountsStore.note(uid, answer.counts);
    ExchangeCountsStore.noteOpened(answer.hhid);
    return answer;
  }

  /// Page [page] of the mirrors the account received as a thread author (pending first).
  ///
  /// Throws as [list] does.
  Future<ExchangeReceivedMirrors> received({int page = 1}) async {
    final uid = _accountUid();
    final json = await _ask('hhmirrors', {if (page > 1) 'page': '$page'});
    _checkAnswer(uid, json);
    final answer = ExchangeReceivedMirrors.fromApi(json);
    if (answer == null) {
      throw const ExchangeNotAnswered();
    }
    _checkServed(uid, answer.viewerUid);
    ExchangeCountsStore.note(uid, answer.counts);
    return answer;
  }

  /// The review of mirror [id] of one of the account's threads. Only reads.
  ///
  /// Throws as [list] does, and [ExchangeMessageNotFound] for a mirror that is none of the account's threads'.
  Future<ExchangeMirrorReview> review(int id) async {
    final uid = _accountUid();
    final json = await _ask('hhmirror', {'hhsubmission': '$id'});
    _checkAnswer(uid, json);
    if (json != null && json['ok'] == 0 && json['message_key'] == 'hhmsg_mirror_not_found') {
      throw ExchangeMessageNotFound(tsdmAppText(json['message']));
    }
    final answer = ExchangeMirrorReview.fromApi(json);
    if (answer == null) {
      throw const ExchangeNotAnswered();
    }
    _checkServed(uid, answer.viewerUid);
    ExchangeCountsStore.note(uid, answer.counts);
    return answer;
  }

  /// Page [page] of the mirrors the account submitted (the latest first), with their totals.
  ///
  /// Throws as [list] does.
  Future<ExchangeMyMirrors> myMirrors({int page = 1}) async {
    final uid = _accountUid();
    final json = await _ask('hhmymirrors', {if (page > 1) 'page': '$page'});
    _checkAnswer(uid, json);
    final answer = ExchangeMyMirrors.fromApi(json);
    if (answer == null) {
      throw const ExchangeNotAnswered();
    }
    _checkServed(uid, answer.viewerUid);
    ExchangeCountsStore.note(uid, answer.counts);
    return answer;
  }

  /// The rankings.
  ///
  /// Throws as [list] does.
  Future<ExchangeRanking> ranking() async {
    final uid = _accountUid();
    final json = await _ask('hhranking', const {});
    _checkAnswer(uid, json);
    final answer = ExchangeRanking.fromApi(json);
    if (answer == null) {
      throw const ExchangeNotAnswered();
    }
    _checkServed(uid, answer.viewerUid);
    ExchangeCountsStore.note(uid, answer.counts);
    return answer;
  }

  /// Page [page] of the dead-link reports the account received (the pending ones first).
  ///
  /// Throws as [list] does.
  Future<ExchangeAlerts> alerts({int page = 1}) async {
    final uid = _accountUid();
    final json = await _ask('hhalerts', {if (page > 1) 'page': '$page'});
    _checkAnswer(uid, json);
    final answer = ExchangeAlerts.fromApi(json);
    if (answer == null) {
      throw const ExchangeNotAnswered();
    }
    _checkServed(uid, answer.viewerUid);
    ExchangeCountsStore.note(uid, answer.counts);
    return answer;
  }

  /// The dead-link report [id] the account received, with the form handling it. Only reads.
  ///
  /// Throws as [list] does, and [ExchangeMessageNotFound] for a report that is none of the account's.
  Future<ExchangeAlertDetail> alert(int id) async {
    final uid = _accountUid();
    final json = await _ask('hhalert', {'hhalert': '$id'});
    _checkAnswer(uid, json);
    _checkRefused(uid, json, const {'hhmsg_alert_not_found'});
    final answer = ExchangeAlertDetail.fromApi(json);
    if (answer == null) {
      throw const ExchangeNotAnswered();
    }
    _checkServed(uid, answer.viewerUid);
    ExchangeCountsStore.note(uid, answer.counts);
    return answer;
  }

  /// Page [page] of tab [mode] of the moderators' management of the mirrors, in [sort] order.
  ///
  /// Throws as [list] does, and [ExchangeMessageNotFound] when the account manages no forum's mirrors.
  Future<ExchangeStaffPage> staff({
    ExchangeStaffMode mode = ExchangeStaffMode.pending,
    ExchangeStaffSort sort = ExchangeStaffSort.oldest,
    int page = 1,
  }) async {
    final uid = _accountUid();
    final json = await _ask('hhstaff', {'mode': mode.name, 'sort': sort.name, if (page > 1) 'page': '$page'});
    _checkAnswer(uid, json);
    _checkRefused(uid, json, const {'hhmsg_staff_denied'});
    final answer = ExchangeStaffPage.fromApi(json, mode: mode);
    if (answer == null) {
      throw const ExchangeNotAnswered();
    }
    _checkServed(uid, answer.viewerUid);
    ExchangeCountsStore.note(uid, answer.counts);
    return answer;
  }

  /// The history of the exchanged content of thread [tid]: page [page] of its versions and the text of [version]
  /// (the current one when null). The forum keeps a copy of the current content with every such request, as the web
  /// page does: asked only when the member opens the page or picks a version, never ahead of it.
  ///
  /// Throws as [list] does, and [ExchangeMessageNotFound] with the forum's words when it shows no history (no
  /// permission, the history not set up, a version that is not the thread's, no such thread).
  Future<ExchangeHistory> history(int tid, {int? version, int page = 1}) async {
    final uid = _accountUid();
    final data = await _page(
      '$baseUrl/forum.php?mod=viewthread&tid=$tid&hhhistory=1'
      '${version != null && version > 0 ? '&hhversion=$version' : ''}${page > 1 ? '&page=$page' : ''}',
    );
    if (_currentUid() != uid) {
      throw IdentityChangedException();
    }
    // The exchange plugin failed on its side (keeping the current content): a failed load, not a page without the
    // history.
    if (tsdmAppAnswerJson(data) case {'ok': 0, 'error': 'unknown'}) {
      throw const ExchangePageFailed();
    }
    final answer = tsdmAppV4AnswerOf(data, type: 'hhmsg_history', schema: 90);
    switch (answer) {
      case TsdmAppV4Message(:final login) when login || (answer.uid == 0 && tsdmAppMessageAsksLogin(answer.json)):
        throw const ExchangeLoginRequired();
      case TsdmAppV4Message(:final message, :final messageKey):
        _checkServed(uid, answer.uid);
        throw ExchangeMessageNotFound(message, key: messageKey);
      case TsdmAppV4Page():
        _checkServed(uid, answer.uid);
        return ExchangeHistory.fromApi(answer.json);
      case TsdmAppV4Refused() || null:
        // The thread page itself (the plugin does not answer the history, or the forum did not show it).
        throw const ExchangeNotAnswered();
    }
  }

  Future<ExchangeWriteOutcome> _write(int uid, ExchangeMirrorWrite write, String url, Map<String, String> body) async {
    if (uid <= 0 || _currentUid() != uid) {
      throw IdentityChangedException();
    }
    final data = await _post(url, body);
    final outcome = exchangeWriteOutcomeOf(data, write, uid: uid);
    if (outcome == null || _currentUid() != uid) {
      throw IdentityChangedException();
    }
    if (outcome is ExchangeWriteUnknown && !outcome.answered) {
      _onUnknown?.call();
    }
    return outcome;
  }

  /// Submit (or update, while it waits) the account's mirror with [url] and [note], with the form of the message
  /// served to [uid]. Throws [ExchangeNoAnswer] when the forum did not answer, [IdentityChangedException] when the
  /// account changed.
  Future<ExchangeWriteOutcome> submitMirror(int uid, ExchangeMirrorSubmitForm form, String url, String note) =>
      _write(uid, ExchangeMirrorWrite.submit, form.form.url, form.body(url.trim(), note.trim()));

  /// Report a dead download link of mirror [mirrorId] to its provider, of the content itself to the thread's author
  /// when null, with the form of the message served to [uid].
  Future<ExchangeWriteOutcome> reportDeadLink(int uid, ExchangeAlertForm form, {int? mirrorId}) =>
      _write(uid, ExchangeMirrorWrite.report, form.form.url, form.body(mirrorId: mirrorId));

  /// Confirm a mirror with the form of its review served to [uid]: the forum rewards its provider (and the author).
  Future<ExchangeWriteOutcome> confirmMirror(int uid, ExchangeForm form) =>
      _write(uid, ExchangeMirrorWrite.confirm, form.url, form.body());

  /// Cancel a mirror for [reason] with the form of its review served to [uid].
  Future<ExchangeWriteOutcome> cancelMirror(int uid, ExchangeCancelForm form, String reason) =>
      _write(uid, ExchangeMirrorWrite.cancel, form.form.url, form.body(reason));

  /// Handle the dead-link report of [form] (served to [uid]): a mirror's address corrected to [url] with [note], the
  /// content itself marked repaired ([ExchangeAlertRepairForm.fillsMirror] false; [url] and [note] unused).
  Future<ExchangeWriteOutcome> repairAlert(
    int uid,
    ExchangeAlertRepairForm form, {
    String url = '',
    String note = '',
  }) => _write(uid, ExchangeMirrorWrite.repair, form.form.url, form.body(url: url.trim(), note: note.trim()));

  /// Confirm the pending mirror [id] as a moderator, with the form of the page served to [uid].
  Future<ExchangeWriteOutcome> staffConfirm(int uid, ExchangeStaffRowForm form, int id) =>
      _write(uid, ExchangeMirrorWrite.staffConfirm, form.form.url, form.body(id));

  /// Cancel the pending mirror [id] for [reason] as a moderator, with the form of the page served to [uid].
  Future<ExchangeWriteOutcome> staffCancel(int uid, ExchangeStaffCancelForm form, int id, String reason) =>
      _write(uid, ExchangeMirrorWrite.staffCancel, form.row.form.url, form.body(id, reason));

  /// Cancel the mirror [id] reported dead and take its reward back, as a moderator, with the form of the page served
  /// to [uid].
  Future<ExchangeWriteOutcome> staffRevoke(int uid, ExchangeStaffRowForm form, int id) =>
      _write(uid, ExchangeMirrorWrite.revoke, form.form.url, form.body(id));

  int _accountUid() {
    final uid = _currentUid();
    if (uid <= 0) {
      throw const ExchangeLoginRequired();
    }
    return uid;
  }

  void _checkAnswer(int uid, Map<String, dynamic>? json) {
    if (_currentUid() != uid) {
      throw IdentityChangedException();
    }
    if (json != null && json['ok'] == 0 && json['error'] == 'login') {
      throw const ExchangeLoginRequired();
    }
  }

  /// The forum's refusal of a page in [json] whose `message_key` is one of [keys]: [ExchangeMessageNotFound]. The
  /// refusal names the account it was served to (`uid`) and whether it asks to log in (`login`), as the answers of
  /// the other actions do.
  void _checkRefused(int uid, Map<String, dynamic>? json, Set<String> keys) {
    if (json == null || json['ok'] != 0 || !keys.contains(json['message_key'])) {
      return;
    }
    if (json['login'] == 1) {
      throw const ExchangeLoginRequired();
    }
    _checkServed(uid, tsdmAppInt(json['uid']));
    throw ExchangeMessageNotFound(tsdmAppText(json['message']), key: tsdmAppText(json['message_key']));
  }

  void _checkServed(int uid, int servedUid) {
    if (servedUid > 0 && servedUid != uid) {
      throw IdentityChangedException();
    }
  }
}
