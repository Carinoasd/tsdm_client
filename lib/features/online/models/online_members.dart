import 'package:flutter/foundation.dart';
import 'package:tsdm_client/features/tsdmapp/tsdmapp_api.dart';

/// Which members an online list of the app API (`action=online`, plugin 4.2.0) is asked for.
enum OnlineScope {
  /// Every member online now, page by page, the latest active first.
  members,

  /// The friends of the account in use that are online now.
  friends,

  /// The members of a list of uids that are online now.
  uids,
}

/// A member online now, from the online lists of the app API.
@immutable
final class OnlineMember {
  /// Constructor.
  const OnlineMember({
    required this.uid,
    required this.username,
    required this.groupTitle,
    required this.lastActivity,
    required this.invisible,
  });

  /// Uid.
  final int uid;

  /// Username as the forum shows it.
  final String username;

  /// Title of the member's user group, null when the plugin gave none.
  final String? groupTitle;

  /// The member's last activity, null when not known.
  final DateTime? lastActivity;

  /// The member is online invisibly. Only told to the forum's administrators and super moderators: for anybody else
  /// the plugin leaves such members out altogether.
  final bool invisible;

  /// The member of a row [json], null when it names no member.
  static OnlineMember? fromJson(Object? json) {
    if (json is! Map) {
      return null;
    }
    final uid = tsdmAppInt(json['uid']);
    final username = tsdmAppText(json['username']).trim();
    if (uid <= 0 || username.isEmpty) {
      return null;
    }
    final groupTitle = tsdmAppText(json['grouptitle']).trim();
    return OnlineMember(
      uid: uid,
      username: username,
      groupTitle: groupTitle.isEmpty ? null : groupTitle,
      lastActivity: tsdmAppTime(json['lastactivity']),
      invisible: tsdmAppInt(json['invisible']) == 1,
    );
  }

  @override
  bool operator ==(Object other) =>
      other is OnlineMember &&
      other.uid == uid &&
      other.username == username &&
      other.groupTitle == groupTitle &&
      other.lastActivity == lastActivity &&
      other.invisible == invisible;

  @override
  int get hashCode => Object.hash(uid, username, groupTitle, lastActivity, invisible);
}

/// An answer of the online lists of the app API (`type: online`, `schema` 79).
@immutable
final class OnlineAnswer {
  /// Constructor.
  const OnlineAnswer({
    required this.scope,
    required this.members,
    required this.memberCount,
    required this.seeInvisible,
    this.invisibleCount,
    this.guestCount,
    this.page = 1,
    this.total,
    this.hasMore = false,
    this.viewerUid,
  });

  /// The list asked for.
  final OnlineScope scope;

  /// The members of this answer.
  final List<OnlineMember> members;

  /// Members online on the whole forum, the invisible ones left out unless [seeInvisible].
  final int memberCount;

  /// Invisible members online, told to administrators and super moderators only.
  final int? invisibleCount;

  /// Guests online; null when the forum does not keep them (sessions in the member table).
  final int? guestCount;

  /// The account in use sees the invisible members ([OnlineMember.invisible]).
  final bool seeInvisible;

  /// The page of [OnlineScope.members] answered.
  final int page;

  /// Every member of [OnlineScope.members] there is to list.
  final int? total;

  /// There is a next page of [OnlineScope.members].
  final bool hasMore;

  /// The account the answer was served to, null when it did not say.
  final int? viewerUid;

  /// The answer of [json], null when it is not an online list.
  static OnlineAnswer? fromJson(Map<String, dynamic>? json) {
    if (json == null || json['ok'] != 1 || json['type'] != 'online') {
      return null;
    }
    final scope = OnlineScope.values.where((e) => e.name == json['scope']).firstOrNull;
    final rows = json['members'];
    if (scope == null || rows is! List) {
      return null;
    }
    final counts = json['counts'] is Map ? json['counts'] as Map : const <String, dynamic>{};
    final viewer = tsdmAppInt(json['uid']);
    return OnlineAnswer(
      scope: scope,
      members: rows.map(OnlineMember.fromJson).whereType<OnlineMember>().toList(),
      memberCount: tsdmAppInt(counts['members']),
      invisibleCount: counts.containsKey('invisible') ? tsdmAppInt(counts['invisible']) : null,
      guestCount: counts['guests'] == null ? null : tsdmAppInt(counts['guests']),
      seeInvisible: tsdmAppInt(json['see_invisible']) == 1,
      page: json.containsKey('page') ? tsdmAppInt(json['page']) : 1,
      total: json.containsKey('total') ? tsdmAppInt(json['total']) : null,
      hasMore: tsdmAppInt(json['has_more']) == 1,
      viewerUid: viewer > 0 ? viewer : null,
    );
  }
}
