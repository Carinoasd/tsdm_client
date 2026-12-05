import 'package:tsdm_client/exceptions/exceptions.dart';
import 'package:tsdm_client/features/online/models/online_members.dart';
import 'package:tsdm_client/features/tsdmapp/small_form.dart' show currentLoginUid;
import 'package:tsdm_client/features/tsdmapp/tsdmapp_api.dart';
import 'package:tsdm_client/instance.dart';
import 'package:tsdm_client/shared/providers/net_client_provider/net_client_provider.dart';

/// The forum asked to log in: the session of the account ended.
final class OnlineLoginRequired implements Exception {
  /// Constructor.
  const OnlineLoginRequired();
}

/// The forum gave no usable online list: the request failed, or the plugin answered something else (an older plugin
/// without the action, the API switched off).
final class OnlineNotAnswered implements Exception {
  /// Constructor.
  const OnlineNotAnswered();
}

/// Reads the online lists of the app API (`action=online`, plugin 4.2.0) for the account logged in.
///
/// Only asked once `status` said the plugin has them ([TsdmAppApi.knowsOnline]); the members online page falls back to
/// the forum's own page otherwise. The plugin leaves the invisible members out for anybody but the forum's
/// administrators and super moderators.
final class OnlineRepository {
  /// Transports are injected so the lists are tested without a forum.
  OnlineRepository({
    Future<Map<String, dynamic>?> Function(String action, Map<String, String> query)? ask,
    int Function()? currentUid,
  }) : _ask = ask ?? ((action, query) => TsdmAppApi.askWaiting(getIt.get<NetClientProvider>(), action, query)),
       _currentUid = currentUid ?? currentLoginUid;

  final Future<Map<String, dynamic>?> Function(String action, Map<String, String> query) _ask;
  final int Function() _currentUid;

  /// Most uids asked at once in [OnlineScope.uids] (the plugin reads no more).
  static const maxUids = 100;

  /// The list [scope]: page [page] of the members ([OnlineScope.members]), or the online ones of [uids]
  /// ([OnlineScope.uids], at most [maxUids]).
  ///
  /// Throws [OnlineLoginRequired] when the forum asked to log in, [IdentityChangedException] when the account changed
  /// meanwhile (or the answer was served to another one), [OnlineNotAnswered] for anything else that is no list.
  Future<OnlineAnswer> fetch(OnlineScope scope, {int page = 1, Iterable<int> uids = const []}) async {
    final uid = _currentUid();
    if (uid <= 0) {
      throw const OnlineLoginRequired();
    }
    final json = await _ask('online', {
      'scope': scope.name,
      if (scope == OnlineScope.members && page > 1) 'page': '$page',
      if (scope == OnlineScope.uids) 'uids': uids.where((e) => e > 0).take(maxUids).join(','),
    });
    if (_currentUid() != uid) {
      throw IdentityChangedException();
    }
    if (json != null && json['ok'] == 0 && json['error'] == 'login') {
      throw const OnlineLoginRequired();
    }
    final answer = OnlineAnswer.fromJson(json);
    if (answer == null) {
      throw const OnlineNotAnswered();
    }
    if (answer.viewerUid != null && answer.viewerUid != uid) {
      throw IdentityChangedException();
    }
    return answer;
  }

  /// The uids among the friends of the account in use that are online now; an empty set when the list could not be
  /// read (the marks are only a hint on the friends list).
  Future<Set<int>> onlineFriends() async {
    try {
      final answer = await fetch(OnlineScope.friends);
      return {for (final m in answer.members) m.uid};
    } on Object catch (e) {
      talker.debug('online friends not read: $e');
      return const {};
    }
  }
}
