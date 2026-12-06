import 'package:flutter/foundation.dart';
import 'package:tsdm_client/constants/url.dart';
import 'package:tsdm_client/features/tsdmapp/tsdmapp_api.dart';

/// The web page of the exchange messages (the forum's exchange plugin), [hhid] the one message, the list without.
///
/// The fallback of every page here: a plugin without the exchange messages ([TsdmAppApi.knowsExchangeMessages]),
/// an answer the app cannot read, and what the app does not show itself (the mirrors a member submits or reviews).
String exchangeMessageWebUrl([int? hhid]) =>
    '$baseUrl/home.php?mod=space&do=pm&filter=hhmsg${hhid != null && hhid > 0 ? '&hhid=$hhid' : ''}';

/// The exchange block of a thread page (`exchange`, plugin 4.3.0, `schema` 82): a thread of a forum where buying the
/// thread is an exchange, whose content the buyer receives as an exchange message instead of in the thread.
@immutable
final class ThreadExchange {
  /// Constructor.
  const ThreadExchange({
    required this.price,
    required this.creditTitle,
    required this.buyers,
    required this.exchanged,
    required this.messageId,
    required this.needsReply,
  });

  /// The price of the exchange.
  final int price;

  /// Name of the credit the price is in, empty when the answer names none.
  final String creditTitle;

  /// Members who exchanged the thread, as the web page prints it.
  final int buyers;

  /// The account in use exchanged the thread: its content is an exchange message ([messageId]).
  final bool exchanged;

  /// The exchange message of the account in use (`hhid`), 0 when there is none to open.
  final int messageId;

  /// The exchange would be refused: the thread's paid part has content shown to repliers only, and the account has
  /// not replied yet. The forum takes no credits then; the member replies first.
  final bool needsReply;

  /// The block of a thread page answer's `exchange` [json]; null when the answer has none (the thread is no exchange,
  /// the plugin is older, or the page was asked without `tsdmv=4`) or it names no price.
  static ThreadExchange? fromApi(Object? json) {
    if (json is! Map<String, dynamic>) {
      return null;
    }
    final price = tsdmAppInt(json['price']);
    if (price <= 0) {
      return null;
    }
    final messageId = tsdmAppInt(json['message_id']);
    return ThreadExchange(
      price: price,
      creditTitle: tsdmAppText(tsdmAppMap(json['credit'])['title']).trim(),
      buyers: tsdmAppInt(json['buyers']),
      exchanged: tsdmAppInt(json['exchanged']) == 1,
      messageId: messageId > 0 ? messageId : 0,
      needsReply: tsdmAppInt(json['needs_reply']) == 1,
    );
  }

  @override
  bool operator ==(Object other) =>
      other is ThreadExchange &&
      other.price == price &&
      other.creditTitle == creditTitle &&
      other.buyers == buyers &&
      other.exchanged == exchanged &&
      other.messageId == messageId &&
      other.needsReply == needsReply;

  @override
  int get hashCode => Object.hash(price, creditTitle, buyers, exchanged, messageId, needsReply);
}

/// The unread counts of the exchange messages, as the forum's navigation bar adds them up ("互换消息 (N)"): plugin
/// 4.3.0, in `notify` and in the answers of the list and the detail.
@immutable
final class ExchangeCounts {
  /// Constructor.
  const ExchangeCounts({
    required this.unread,
    required this.mirrorPending,
    required this.alertPending,
    required this.cancelUnread,
  });

  /// Exchange messages not read yet.
  final int unread;

  /// Mirrors submitted to the account's threads, waiting for the author to confirm them.
  final int mirrorPending;

  /// Broken-link reports sent to the account, not handled yet.
  final int alertPending;

  /// Notices of the account's mirrors cancelled, not read yet.
  final int cancelUnread;

  /// The counts of [json] (`hhmsg` of `notify`, `counts` of the list and the detail); null when it names none.
  static ExchangeCounts? fromApi(Object? json) {
    if (json is! Map<String, dynamic> || !json.containsKey('unread')) {
      return null;
    }
    return ExchangeCounts(
      unread: tsdmAppInt(json['unread']),
      mirrorPending: tsdmAppInt(json['mirror_pending']),
      alertPending: tsdmAppInt(json['alert_pending']),
      cancelUnread: tsdmAppInt(json['cancel_unread']),
    );
  }

  @override
  bool operator ==(Object other) =>
      other is ExchangeCounts &&
      other.unread == unread &&
      other.mirrorPending == mirrorPending &&
      other.alertPending == alertPending &&
      other.cancelUnread == cancelUnread;

  @override
  int get hashCode => Object.hash(unread, mirrorPending, alertPending, cancelUnread);
}

/// Who sent an exchange message: the author of the thread. An anonymous author is the forum's anonymous name with no
/// uid, never resolved.
@immutable
final class ExchangeSender {
  /// Constructor.
  const ExchangeSender({required this.uid, required this.name, required this.avatarUrl});

  /// The sender of [json] (`sender` of a message).
  factory ExchangeSender.fromApi(Object? json) {
    final m = tsdmAppMap(json);
    final uid = tsdmAppInt(m['uid']);
    final avatar = tsdmAppText(m['avatar']).trim();
    return ExchangeSender(
      uid: uid > 0 ? uid : 0,
      name: tsdmAppText(m['name']).trim(),
      avatarUrl: uid > 0 && avatar.isNotEmpty ? avatar : null,
    );
  }

  /// The author's uid, 0 for an anonymous author.
  final int uid;

  /// The name as the forum shows it.
  final String name;

  /// The avatar, null when none is given (an anonymous author).
  final String? avatarUrl;

  @override
  bool operator ==(Object other) =>
      other is ExchangeSender && other.uid == uid && other.name == name && other.avatarUrl == avatarUrl;

  @override
  int get hashCode => Object.hash(uid, name, avatarUrl);
}

/// A row of the exchange message list.
@immutable
final class ExchangeMessageSummary {
  /// Constructor.
  const ExchangeMessageSummary({
    required this.hhid,
    required this.tid,
    required this.subject,
    required this.sender,
    required this.time,
    required this.read,
  });

  /// The message's id.
  final int hhid;

  /// The thread it was exchanged in.
  final int tid;

  /// The thread's subject (the forum's text for a thread no longer there).
  final String subject;

  /// The thread's author.
  final ExchangeSender sender;

  /// When it was delivered, the forum's wall clock; null when not known.
  final DateTime? time;

  /// Opened already.
  final bool read;

  /// This row read ([read] true): what opening it changed.
  ExchangeMessageSummary asRead() =>
      ExchangeMessageSummary(hhid: hhid, tid: tid, subject: subject, sender: sender, time: time, read: true);

  /// The row of [json], null when it names no message.
  static ExchangeMessageSummary? fromApi(Map<String, dynamic> json, {required num timeOffset}) {
    final hhid = tsdmAppInt(json['hhid']);
    if (hhid <= 0) {
      return null;
    }
    return ExchangeMessageSummary(
      hhid: hhid,
      tid: tsdmAppInt(json['tid']),
      subject: tsdmAppText(json['subject']).trim(),
      sender: ExchangeSender.fromApi(json['sender']),
      time: tsdmAppWallClockTime(json['dateline'], timeOffset),
      read: tsdmAppInt(json['isread']) == 1,
    );
  }

  @override
  bool operator ==(Object other) =>
      other is ExchangeMessageSummary &&
      other.hhid == hhid &&
      other.tid == tid &&
      other.subject == subject &&
      other.sender == sender &&
      other.time == time &&
      other.read == read;

  @override
  int get hashCode => Object.hash(hhid, tid, subject, sender, time, read);
}

/// A notice that a mirror of the account was cancelled, not read yet: shown above the list as the web page does.
@immutable
final class ExchangeCancelNotice {
  /// Constructor.
  const ExchangeCancelNotice({required this.hhid, required this.subject, required this.reason});

  /// The exchange message of the thread (opening it marks the notice read).
  final int hhid;

  /// The thread's subject.
  final String subject;

  /// Why it was cancelled, as the forum words it.
  final String reason;

  /// The notice of [json], null when it names no message.
  static ExchangeCancelNotice? fromApi(Map<String, dynamic> json) {
    final hhid = tsdmAppInt(json['hhid']);
    if (hhid <= 0) {
      return null;
    }
    return ExchangeCancelNotice(
      hhid: hhid,
      subject: tsdmAppText(json['subject']).trim(),
      reason: tsdmAppText(json['reason_text']).trim(),
    );
  }

  @override
  bool operator ==(Object other) =>
      other is ExchangeCancelNotice && other.hhid == hhid && other.subject == subject && other.reason == reason;

  @override
  int get hashCode => Object.hash(hhid, subject, reason);
}

/// The answer of the exchange message list (`hhmsg_list`, `schema` 80).
@immutable
final class ExchangeMessageList {
  /// Constructor.
  const ExchangeMessageList({
    required this.page,
    required this.pages,
    required this.messages,
    required this.cancelNotices,
    required this.counts,
    required this.viewerUid,
  });

  /// The page answered.
  final int page;

  /// Pages there are.
  final int pages;

  /// The rows of the page, the latest first.
  final List<ExchangeMessageSummary> messages;

  /// The unread notices of cancelled mirrors.
  final List<ExchangeCancelNotice> cancelNotices;

  /// The unread counts, null when the answer has none.
  final ExchangeCounts? counts;

  /// The account the answer was served to.
  final int viewerUid;

  /// There is a page after this one.
  bool get hasMore => page < pages;

  /// The list of [json]; null when it is no usable list (another answer, `supported 0`).
  static ExchangeMessageList? fromApi(Map<String, dynamic>? json) {
    if (json == null || json['ok'] != 1 || json['type'] != 'hhmsg_list' || json['supported'] != 1) {
      return null;
    }
    final rows = json['messages'];
    if (rows is! List) {
      return null;
    }
    final timeOffset = tsdmAppTimeOffset(json);
    final page = tsdmAppInt(json['page']);
    return ExchangeMessageList(
      page: page > 0 ? page : 1,
      pages: tsdmAppInt(json['pages']),
      messages: [
        for (final row in tsdmAppList(rows)) ?ExchangeMessageSummary.fromApi(row, timeOffset: timeOffset),
      ],
      cancelNotices: [for (final row in tsdmAppList(json['cancel_notices'])) ?ExchangeCancelNotice.fromApi(row)],
      counts: ExchangeCounts.fromApi(json['counts']),
      viewerUid: tsdmAppInt(json['uid']),
    );
  }
}

/// A mirror (another download address) of the thread, confirmed by its author or a moderator.
@immutable
final class ExchangeMirror {
  /// Constructor.
  const ExchangeMirror({required this.username, required this.url, required this.note, required this.confirmedAt});

  /// Who provided it.
  final String username;

  /// The address.
  final String url;

  /// The extraction code or a note, empty when none.
  final String note;

  /// When it was confirmed, the forum's wall clock.
  final DateTime? confirmedAt;

  @override
  bool operator ==(Object other) =>
      other is ExchangeMirror &&
      other.username == username &&
      other.url == url &&
      other.note == note &&
      other.confirmedAt == confirmedAt;

  @override
  int get hashCode => Object.hash(username, url, note, confirmedAt);
}

/// Where the account's own mirror of the thread stands.
enum ExchangeOwnMirrorStatus {
  /// Submitted, waiting for the author.
  pending,

  /// Confirmed, the reward given.
  confirmed,

  /// Cancelled before it was confirmed.
  cancelled,

  /// Cancelled by a moderator after it was confirmed, the reward taken back.
  revoked,
}

/// The mirrors of an exchange message's thread: the confirmed ones and the account's own.
@immutable
final class ExchangeMirrors {
  /// Constructor.
  const ExchangeMirrors({required this.approved, required this.ownStatus, required this.ownReason});

  /// The confirmed mirrors, the first confirmed first.
  final List<ExchangeMirror> approved;

  /// The account's own mirror, null when it submitted none.
  final ExchangeOwnMirrorStatus? ownStatus;

  /// Why the account's own mirror was cancelled, as the forum words it; empty otherwise.
  final String ownReason;

  /// The mirrors of [json] (`mirrors` of the detail), null when the answer has none.
  static ExchangeMirrors? fromApi(Object? json, {required num timeOffset}) {
    if (json is! Map<String, dynamic>) {
      return null;
    }
    final own = json['own'] is Map<String, dynamic> ? tsdmAppMap(json['own']) : null;
    return ExchangeMirrors(
      approved: [
        for (final m in tsdmAppList(json['approved']))
          if (tsdmAppText(m['url']).trim().isNotEmpty)
            ExchangeMirror(
              username: tsdmAppText(m['username']).trim(),
              url: tsdmAppText(m['url']).trim(),
              note: tsdmAppText(m['note']).trim(),
              confirmedAt: tsdmAppWallClockTime(m['confirmed'], timeOffset),
            ),
      ],
      ownStatus: own == null
          ? null
          : switch (tsdmAppInt(own['status'])) {
              0 => ExchangeOwnMirrorStatus.pending,
              1 => ExchangeOwnMirrorStatus.confirmed,
              3 => ExchangeOwnMirrorStatus.revoked,
              _ => ExchangeOwnMirrorStatus.cancelled,
            },
      ownReason: own == null ? '' : tsdmAppText(own['cancel_text']).trim(),
    );
  }
}

/// The answer of an exchange message (`hhmsg_message`, `schema` 81).
@immutable
final class ExchangeMessageDetail {
  /// Constructor.
  const ExchangeMessageDetail({
    required this.hhid,
    required this.tid,
    required this.subject,
    required this.sender,
    required this.time,
    required this.wasUnread,
    required this.bodyHtml,
    required this.deliveryNotice,
    required this.mirrors,
    required this.counts,
    required this.viewerUid,
  });

  /// The message's id.
  final int hhid;

  /// The thread it was exchanged in.
  final int tid;

  /// The thread's subject.
  final String subject;

  /// The thread's author.
  final ExchangeSender sender;

  /// When it was delivered, the forum's wall clock.
  final DateTime? time;

  /// It was unread before this opening, which marked it read.
  final bool wasUnread;

  /// The exchanged content as the forum renders it; the attachments are the forum's signed download links of the
  /// account in use.
  final String bodyHtml;

  /// The forum's notice under the content, empty when the forum shows none.
  final String deliveryNotice;

  /// The mirrors, null when the answer has none.
  final ExchangeMirrors? mirrors;

  /// The unread counts after this opening, null when the answer has none.
  final ExchangeCounts? counts;

  /// The account the answer was served to.
  final int viewerUid;

  /// The message of [json]; null when it is no usable message (another answer, `supported 0`).
  static ExchangeMessageDetail? fromApi(Map<String, dynamic>? json) {
    if (json == null || json['ok'] != 1 || json['type'] != 'hhmsg_message' || json['supported'] != 1) {
      return null;
    }
    final m = tsdmAppMap(json['message']);
    final hhid = tsdmAppInt(m['hhid']);
    if (hhid <= 0) {
      return null;
    }
    final timeOffset = tsdmAppTimeOffset(json);
    return ExchangeMessageDetail(
      hhid: hhid,
      tid: tsdmAppInt(m['tid']),
      subject: tsdmAppText(m['subject']).trim(),
      sender: ExchangeSender.fromApi(m['sender']),
      time: tsdmAppWallClockTime(m['dateline'], timeOffset),
      wasUnread: tsdmAppInt(m['was_unread']) == 1,
      bodyHtml: tsdmAppText(m['body_html']),
      deliveryNotice: tsdmAppText(m['delivery_notice']).trim(),
      mirrors: ExchangeMirrors.fromApi(json['mirrors'], timeOffset: timeOffset),
      counts: ExchangeCounts.fromApi(json['counts']),
      viewerUid: tsdmAppInt(json['uid']),
    );
  }
}
