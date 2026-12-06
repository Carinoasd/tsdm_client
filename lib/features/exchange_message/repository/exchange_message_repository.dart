import 'package:flutter/foundation.dart';
import 'package:tsdm_client/exceptions/exceptions.dart';
import 'package:tsdm_client/features/exchange_message/models/exchange_message.dart';
import 'package:tsdm_client/features/tsdmapp/small_form.dart' show currentLoginUid;
import 'package:tsdm_client/features/tsdmapp/tsdmapp_api.dart';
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

/// The message is none of the account's, or there is no such message: the forum's own words in [message].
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
/// plugin 4.3.0).
///
/// Only asked once `status` said the plugin has them ([TsdmAppApi.knowsExchangeMessages]); the pages open the forum's
/// web page otherwise. Opening a message marks it read on the forum, as the web page does: [detail] is sent only
/// when the member opens one, never ahead of it.
final class ExchangeMessageRepository {
  /// Transports are injected so the pages are tested without a forum.
  ExchangeMessageRepository({
    Future<Map<String, dynamic>?> Function(String action, Map<String, String> query)? ask,
    int Function()? currentUid,
  }) : _ask = ask ?? ((action, query) => TsdmAppApi.askWaiting(getIt.get<NetClientProvider>(), action, query)),
       _currentUid = currentUid ?? currentLoginUid;

  final Future<Map<String, dynamic>?> Function(String action, Map<String, String> query) _ask;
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
