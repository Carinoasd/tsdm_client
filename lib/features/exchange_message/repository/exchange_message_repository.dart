import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:fpdart/fpdart.dart';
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

/// A write got no answer at all (a timeout, no network): the forum may still be carrying it out.
final class ExchangeNoAnswer implements Exception {
  /// Constructor.
  const ExchangeNoAnswer();
}

/// The message (the mirror under review) is none of the account's, or there is no such one: the forum's own words in
/// [message].
final class ExchangeMessageNotFound implements Exception {
  /// Constructor.
  const ExchangeMessageNotFound(this.message);

  /// The forum's message.
  final String message;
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
}

/// Reads the exchange messages of the account logged in from the app API (`action=hhmsg`, `action=hhmsgview`,
/// plugin 4.3.0) and, with plugin 4.4.0, the mirrors an author received (`hhmirrors`, `hhmirror`); sends the exchange
/// plugin's own forms back to its page (a mirror submitted, a dead link reported, a mirror confirmed or cancelled).
///
/// Only asked once `status` said the plugin has them ([TsdmAppApi.knowsExchangeMessages],
/// [TsdmAppApi.knowsExchangeMirrors]); the pages open the forum's web page otherwise. Opening a message marks it read
/// on the forum, as the web page does: [detail] is sent only when the member opens one, never ahead of it. Every
/// write is sent once ([postTsdmAppV4]: no transport retry) and only when the member asked for it.
final class ExchangeMessageRepository {
  /// Transports are injected so the pages are tested without a forum.
  ExchangeMessageRepository({
    Future<Map<String, dynamic>?> Function(String action, Map<String, String> query)? ask,
    Future<Object?> Function(String url, Map<String, String> data)? post,
    void Function()? onUnknown,
    int Function()? currentUid,
  }) : _ask = ask ?? ((action, query) => TsdmAppApi.askWaiting(getIt.get<NetClientProvider>(), action, query)),
       _post = post ?? _networkPost,
       _onUnknown = onUnknown ?? (ask == null ? _forgetStatus : null),
       _currentUid = currentUid ?? currentLoginUid;

  static Future<Object?> _networkPost(String url, Map<String, String> data) async =>
      switch (await postTsdmAppV4(getIt.get<NetClientProvider>(), url, data).run()) {
        Right(:final value) => value,
        // The forum's HTTP 503 page of a stale form hash is an answer (not JSON); a timeout is none.
        Left() => throw const ExchangeNoAnswer(),
      };

  /// A write answered with something that is not a write result: the plugin or the exchange plugin may have changed
  /// (switched off, updated), so what `status` says is asked again.
  static void _forgetStatus() {
    TsdmAppApi.forgetStatus();
    unawaited(TsdmAppApi.ensureStatus(getIt.get<NetClientProvider>()));
  }

  final Future<Map<String, dynamic>?> Function(String action, Map<String, String> query) _ask;
  final Future<Object?> Function(String url, Map<String, String> data) _post;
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

  void _checkServed(int uid, int servedUid) {
    if (servedUid > 0 && servedUid != uid) {
      throw IdentityChangedException();
    }
  }
}
