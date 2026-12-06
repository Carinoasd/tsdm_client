import 'package:flutter/foundation.dart';
import 'package:tsdm_client/constants/url.dart';
import 'package:tsdm_client/features/tsdmapp/tsdmapp_api.dart';

part 'exchange_tools.dart';

/// The web page of the exchange messages (the forum's exchange plugin), [hhid] the one message, the list without.
///
/// The fallback of every page here: a plugin without the exchange messages ([TsdmAppApi.knowsExchangeMessages]),
/// an answer the app cannot read, and what the app does not show itself (the mirrors a member submits or reviews).
String exchangeMessageWebUrl([int? hhid]) =>
    '$baseUrl/home.php?mod=space&do=pm&filter=hhmsg${hhid != null && hhid > 0 ? '&hhid=$hhid' : ''}';

/// The web page of the mirrors an author received ([id] the review of one of them, the list without): the fallback
/// of the mirror pages ([TsdmAppApi.knowsExchangeMirrors]).
String exchangeMirrorWebUrl([int? id]) =>
    '$baseUrl/home.php?mod=space&do=pm&filter=hhmsg&hhreviews=1${id != null && id > 0 ? '&hhsubmission=$id' : ''}';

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
    this.mirrors,
    this.history = false,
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

  /// The mirrors of the thread (`mirrors`, the web page's panel under the first floor), given to its author and to the
  /// moderators who may manage them; null for anybody else, and unless the tools are used ([fromApi]).
  final ThreadExchangeMirrors? mirrors;

  /// The account may read the history of the exchanged content (`history`, a moderator who may edit the thread's
  /// posts); false unless the tools are used ([fromApi]).
  final bool history;

  /// The block of a thread page answer's `exchange` [json]; null when the answer has none (the thread is no exchange,
  /// the plugin is older, or the page was asked without `tsdmv=4`) or it names no price.
  ///
  /// [mirrors] and [history] are read only with [tools] (the plugin answers the tools, `hhmsg_tools: 1`): the answers
  /// of plugin 4.3.0 and 4.4.0 carry the summary of the mirrors and `history` too, which the app leaves to the web page
  /// there, as before.
  static ThreadExchange? fromApi(Object? json, {bool tools = false}) {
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
      mirrors: tools ? ThreadExchangeMirrors.fromApi(json['mirrors']) : null,
      history: tools && tsdmAppInt(json['history']) == 1,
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
      other.needsReply == needsReply &&
      other.mirrors == mirrors &&
      other.history == history;

  @override
  int get hashCode => Object.hash(price, creditTitle, buyers, exchanged, messageId, needsReply, mirrors, history);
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

  /// The number the forum's navigation bar shows ("互换消息 (N)"): the four added up.
  int get total => unread + mirrorPending + alertPending + cancelUnread;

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
    this.staff,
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

  /// What waits in the moderators' management of the mirrors (`staff`, plugin 4.5.0); null when the account manages
  /// no forum's, or the plugin does not tell.
  final ExchangeStaffTabs? staff;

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
      staff: ExchangeStaffTabs.fromApi(json['staff']),
    );
  }
}

/// A mirror (another download address) of the thread, confirmed by its author or a moderator.
@immutable
final class ExchangeMirror {
  /// Constructor.
  const ExchangeMirror({
    required this.username,
    required this.url,
    required this.note,
    required this.confirmedAt,
    this.id = 0,
    this.uid = 0,
    this.alertable = false,
  });

  /// The mirror's id, 0 when the answer names none (plugin 4.3.0).
  final int id;

  /// Who provided it, 0 when the answer names none.
  final int uid;

  /// A dead link of it can be reported to its provider ([ExchangeMessageDetail.alert]): it is not the account's own
  /// (plugin 4.4.0; false for an older plugin, which has no form).
  final bool alertable;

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
      other.id == id &&
      other.uid == uid &&
      other.username == username &&
      other.url == url &&
      other.note == note &&
      other.confirmedAt == confirmedAt &&
      other.alertable == alertable;

  @override
  int get hashCode => Object.hash(id, uid, username, url, note, confirmedAt, alertable);
}

/// Where a mirror stands: the account's own of a thread, or one an author received (`status` 0 to 3).
enum ExchangeMirrorStatus {
  /// Submitted, waiting for the author.
  pending,

  /// Confirmed, the reward given.
  confirmed,

  /// Cancelled before it was confirmed.
  cancelled,

  /// Cancelled by a moderator after it was confirmed, the reward taken back.
  revoked
  ;

  /// The status of the plugin's number [status]: 0 pending, 1 confirmed, 3 revoked, any other cancelled.
  static ExchangeMirrorStatus of(Object? status) => switch (tsdmAppInt(status)) {
    0 => pending,
    1 => confirmed,
    3 => revoked,
    _ => cancelled,
  };
}

/// The mirrors of an exchange message's thread: the confirmed ones and the account's own.
@immutable
final class ExchangeMirrors {
  /// Constructor.
  const ExchangeMirrors({
    required this.approved,
    required this.ownStatus,
    required this.ownReason,
    this.ownUrl = '',
    this.enabled = false,
    this.limit = 0,
    this.accepted = 0,
    this.remaining = 0,
    this.priceBlocked = false,
    this.rewards = const [],
    this.rewardError = '',
    this.submit,
    this.formsKnown = false,
  });

  /// The answer is plugin 4.4.0's, which gives the forms ([submit] null then means the web page shows none either).
  final bool formsKnown;

  /// The address of the account's own mirror, empty when it submitted none.
  final String ownUrl;

  /// The forum takes mirrors with a reward at all.
  final bool enabled;

  /// How many mirrors of the thread can be confirmed.
  final int limit;

  /// How many mirrors of the thread are confirmed.
  final int accepted;

  /// How many more can be confirmed.
  final int remaining;

  /// The thread's price is below the forum's minimum for the mirror reward.
  final bool priceBlocked;

  /// What the account gets when the author confirms its mirror (the reward of its own one, once submitted).
  final List<ExchangeReward> rewards;

  /// The forum's words when its reward settings are wrong, empty otherwise.
  final String rewardError;

  /// The form submitting or updating the account's mirror (plugin 4.4.0); null when the web page shows none (no more
  /// taken, the price too low, the account's own mirror handled already…) or the plugin is older.
  final ExchangeMirrorSubmitForm? submit;

  /// The confirmed mirrors, the first confirmed first.
  final List<ExchangeMirror> approved;

  /// The account's own mirror, null when it submitted none.
  final ExchangeMirrorStatus? ownStatus;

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
              id: tsdmAppInt(m['id']),
              uid: tsdmAppInt(m['uid']),
              username: tsdmAppText(m['username']).trim(),
              url: tsdmAppText(m['url']).trim(),
              note: tsdmAppText(m['note']).trim(),
              confirmedAt: tsdmAppWallClockTime(m['confirmed'], timeOffset),
              alertable: tsdmAppInt(m['alertable']) == 1 && tsdmAppInt(m['id']) > 0,
            ),
      ],
      ownStatus: own == null ? null : ExchangeMirrorStatus.of(own['status']),
      ownReason: own == null ? '' : tsdmAppText(own['cancel_text']).trim(),
      ownUrl: own == null ? '' : tsdmAppText(own['url']).trim(),
      enabled: tsdmAppInt(json['enabled']) == 1,
      limit: tsdmAppInt(json['limit']),
      accepted: tsdmAppInt(json['accepted']),
      remaining: tsdmAppInt(json['remaining']),
      priceBlocked: tsdmAppInt(json['price_blocked']) == 1,
      rewards: ExchangeReward.listOf(json['rewards']),
      rewardError: tsdmAppText(json['reward_error']).trim(),
      submit: ExchangeMirrorSubmitForm.fromApi(json['submit']),
      formsKnown: json.containsKey('submit'),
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
    this.alert,
  });

  /// The form reporting a dead download link (plugin 4.4.0): of the content itself ([ExchangeAlertForm.original]) or
  /// of a confirmed mirror ([ExchangeMirror.alertable]); null when the plugin has none.
  final ExchangeAlertForm? alert;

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
      alert: ExchangeAlertForm.fromApi(json['alert']),
    );
  }
}

// ---------------------------------------------------------------- mirrors (plugin 4.4.0)

/// A reward of the exchange plugin: an amount of one of the forum's credits.
@immutable
final class ExchangeReward {
  /// Constructor.
  const ExchangeReward({required this.creditTitle, required this.amount});

  /// The rewards of [json] (`rewards` of the mirrors, `rewards`/`author_rewards` of a review), those with an amount.
  static List<ExchangeReward> listOf(Object? json) => [
    for (final r in tsdmAppList(json))
      if (tsdmAppInt(r['amount']) > 0)
        ExchangeReward(
          creditTitle: tsdmAppText(tsdmAppMap(r['credit'])['title']).trim(),
          amount: tsdmAppInt(r['amount']),
        ),
  ];

  /// Name of the credit, empty when the answer names none.
  final String creditTitle;

  /// How much.
  final int amount;

  @override
  bool operator ==(Object other) =>
      other is ExchangeReward && other.creditTitle == creditTitle && other.amount == amount;

  @override
  int get hashCode => Object.hash(creditTitle, amount);
}

/// [rewards] as the web page writes them: `10 天使币 + 2 威望`.
String exchangeRewardsText(List<ExchangeReward> rewards) =>
    rewards.map((r) => r.creditTitle.isEmpty ? '${r.amount}' : '${r.amount} ${r.creditTitle}').join(' + ');

final _formFieldName = RegExp(r'^[A-Za-z_][A-Za-z0-9_]{0,63}$');
final _formFieldValue = RegExp(r'^[A-Za-z0-9_:.\-]{0,64}$');
final _formNumber = RegExp(r'^[0-9]{1,10}$');

/// The url of a form [raw] of an answer resolved on the forum, null unless it is the exchange plugin's page of this
/// forum (`home.php?mod=space&do=pm&filter=hhmsg`) with no other parameter than a message (`hhid`), the review of a
/// mirror (`hhreviews`, `hhsubmission`), a dead-link report received (`hhalerts`, `hhalert`), each a number, or the
/// moderators' management (`hhmanage` pending or invalid, `hhsort` oldest or newest): a tampered answer can never send
/// a write anywhere else. Each form checks the parameters of its own page besides ([ExchangeAlertRepairForm],
/// [ExchangeStaffRowForm]).
Uri? exchangeFormUri(String raw) {
  if (raw.isEmpty) {
    return null;
  }
  final relative = Uri.tryParse(raw);
  if (relative == null) {
    return null;
  }
  final uri = Uri.parse('$baseUrl/').resolveUri(relative);
  // `origin` throws for a scheme other than http(s).
  if (!{'http', 'https'}.contains(uri.scheme) || uri.userInfo.isNotEmpty) {
    return null;
  }
  final query = uri.queryParametersAll;
  const numbers = ['hhid', 'hhreviews', 'hhsubmission', 'hhalerts', 'hhalert'];
  const allowed = {'mod', 'do', 'filter', ...numbers, 'hhmanage', 'hhsort'};
  if (uri.origin != Uri.parse(baseUrl).origin ||
      uri.path != '/home.php' ||
      uri.fragment.isNotEmpty ||
      query.values.any((v) => v.length != 1) ||
      query.keys.any((k) => !allowed.contains(k)) ||
      query['mod']?.single != 'space' ||
      query['do']?.single != 'pm' ||
      query['filter']?.single != 'hhmsg' ||
      numbers.any((k) => query[k] != null && !_formNumber.hasMatch(query[k]!.single)) ||
      !const {null, 'pending', 'invalid'}.contains(query['hhmanage']?.single) ||
      !const {null, 'oldest', 'newest'}.contains(query['hhsort']?.single)) {
    return null;
  }
  return uri;
}

/// One of the exchange plugin's own forms, as the app API gives it (plugin 4.4.0): sent back to the plugin's page as
/// it came ([fields]) with what the user filled in.
@immutable
final class ExchangeForm {
  const ExchangeForm._(this.uri, this.fields);

  /// The form of [json]; null unless it posts to the exchange plugin's page of this forum ([exchangeFormUri]) with
  /// plain fields, the form hash among them. Only a form of the tools ([tools], plugin 4.5.0) posts to the pages of
  /// the dead-link reports received or of the moderators' management: a form of a message or a review never does.
  static ExchangeForm? fromApi(Object? json, {bool tools = false}) {
    if (json is! Map<String, dynamic> || tsdmAppText(json['method']).toUpperCase() != 'POST') {
      return null;
    }
    final uri = exchangeFormUri(tsdmAppText(json['url']).trim());
    final raw = json['fields'];
    if (uri == null || raw is! Map) {
      return null;
    }
    if (!tools && const ['hhalerts', 'hhalert', 'hhmanage', 'hhsort'].any(uri.queryParameters.containsKey)) {
      return null;
    }
    final fields = <String, String>{};
    for (final e in raw.entries) {
      final name = '${e.key}';
      final value = e.value is String || e.value is num ? '${e.value}' : null;
      if (!_formFieldName.hasMatch(name) || value == null || !_formFieldValue.hasMatch(value)) {
        return null;
      }
      fields[name] = value;
    }
    if ((fields['formhash'] ?? '').isEmpty) {
      return null;
    }
    return ExchangeForm._(uri, Map.unmodifiable(fields));
  }

  /// Where it goes.
  final Uri uri;

  /// The fields sent as they came: the form hash of the account served, the thread, the mirror…
  final Map<String, String> fields;

  /// The address to post to.
  String get url => uri.toString();

  /// The body: [fields] and the ones the user filled in ([filled]).
  Map<String, String> body([Map<String, String> filled = const {}]) => {...fields, ...filled};

  @override
  bool operator ==(Object other) => other is ExchangeForm && other.uri == uri && mapEquals(other.fields, fields);

  @override
  int get hashCode => Object.hash(uri, Object.hashAllUnordered(fields.entries.map((e) => Object.hash(e.key, e.value))));
}

/// The form submitting the account's mirror of the thread, or updating it while it waits (`mirrors.submit`).
@immutable
final class ExchangeMirrorSubmitForm {
  const ExchangeMirrorSubmitForm._({
    required this.form,
    required this.urlField,
    required this.noteField,
    required this.url,
    required this.note,
    required this.urlMaxLength,
    required this.noteMaxLength,
    required this.update,
  });

  /// The form of [json], null when there is none ([ExchangeForm.fromApi]) or it names no field to fill in.
  static ExchangeMirrorSubmitForm? fromApi(Object? json) {
    final form = ExchangeForm.fromApi(json);
    if (form == null) {
      return null;
    }
    final m = tsdmAppMap(json);
    final urlField = tsdmAppText(m['url_field']);
    final noteField = tsdmAppText(m['note_field']);
    if (!_formFieldName.hasMatch(urlField) || !_formFieldName.hasMatch(noteField) || urlField == noteField) {
      return null;
    }
    final values = tsdmAppMap(m['values']);
    final urlMax = tsdmAppInt(m['url_maxlength']);
    final noteMax = tsdmAppInt(m['note_maxlength']);
    return ExchangeMirrorSubmitForm._(
      form: form,
      urlField: urlField,
      noteField: noteField,
      url: tsdmAppText(values[urlField]),
      note: tsdmAppText(values[noteField]),
      urlMaxLength: urlMax > 0 ? urlMax : 2048,
      noteMaxLength: noteMax > 0 ? noteMax : 1000,
      update: tsdmAppInt(m['update']) == 1,
    );
  }

  /// The form.
  final ExchangeForm form;

  /// The field of the download address.
  final String urlField;

  /// The field of the extraction code or note.
  final String noteField;

  /// The address of the mirror waiting ([update]), empty otherwise.
  final String url;

  /// Its code or note.
  final String note;

  /// The web page's limit of the address.
  final int urlMaxLength;

  /// The web page's limit of the note.
  final int noteMaxLength;

  /// The account's mirror waits for the author: sending changes it.
  final bool update;

  /// The body of [url] with [note].
  Map<String, String> body(String url, String note) => form.body({urlField: url, noteField: note});

  @override
  bool operator ==(Object other) =>
      other is ExchangeMirrorSubmitForm &&
      other.form == form &&
      other.urlField == urlField &&
      other.noteField == noteField &&
      other.url == url &&
      other.note == note &&
      other.urlMaxLength == urlMaxLength &&
      other.noteMaxLength == noteMaxLength &&
      other.update == update;

  @override
  int get hashCode => Object.hash(form, urlField, noteField, url, note, urlMaxLength, noteMaxLength, update);
}

/// Whether [url] is a download address the exchange plugin takes: a whole `http://` or `https://` address without
/// spaces, quotes, angle brackets or credentials, within [maxLength] bytes.
bool exchangeMirrorUrlValid(String url, {int maxLength = 2048}) {
  final u = url.trim();
  if (u.isEmpty || u.length > maxLength || RegExp('[\\x00-\\x20<>"\']').hasMatch(u)) {
    return false;
  }
  final uri = Uri.tryParse(u);
  return uri != null && {'http', 'https'}.contains(uri.scheme) && uri.host.isNotEmpty && uri.userInfo.isEmpty;
}

/// The form reporting a dead download link (`alert`): of the content itself or of a confirmed mirror.
@immutable
final class ExchangeAlertForm {
  const ExchangeAlertForm._({required this.form, required this.mirrorField, required this.original});

  /// The form of [json], null when there is none.
  static ExchangeAlertForm? fromApi(Object? json) {
    final form = ExchangeForm.fromApi(json);
    if (form == null) {
      return null;
    }
    final m = tsdmAppMap(json);
    final mirrorField = tsdmAppText(m['mirror_field']);
    final original = tsdmAppText(m['original']);
    if (!_formFieldName.hasMatch(mirrorField) || !_formNumber.hasMatch(original)) {
      return null;
    }
    return ExchangeAlertForm._(form: form, mirrorField: mirrorField, original: original);
  }

  /// The form.
  final ExchangeForm form;

  /// The field naming what is reported.
  final String mirrorField;

  /// Its value for the content itself (to the thread's author).
  final String original;

  /// The body reporting the mirror [mirrorId] (to its provider), the content itself when null.
  Map<String, String> body({int? mirrorId}) => form.body({mirrorField: mirrorId == null ? original : '$mirrorId'});

  @override
  bool operator ==(Object other) =>
      other is ExchangeAlertForm &&
      other.form == form &&
      other.mirrorField == mirrorField &&
      other.original == original;

  @override
  int get hashCode => Object.hash(form, mirrorField, original);
}

/// A reason an author gives for cancelling a mirror.
@immutable
final class ExchangeCancelReason {
  /// Constructor.
  const ExchangeCancelReason({required this.value, required this.label});

  /// What is sent (`earlier`, `invalid`).
  final String value;

  /// The forum's words.
  final String label;

  @override
  bool operator ==(Object other) => other is ExchangeCancelReason && other.value == value && other.label == label;

  @override
  int get hashCode => Object.hash(value, label);
}

/// The form cancelling a mirror waiting for its author (`cancel` of a review).
@immutable
final class ExchangeCancelForm {
  const ExchangeCancelForm._({required this.form, required this.reasonField, required this.reasons});

  /// The form of [json], null when there is none or it offers no reason; [tools] as [ExchangeForm.fromApi] takes it.
  static ExchangeCancelForm? fromApi(Object? json, {bool tools = false}) {
    final form = ExchangeForm.fromApi(json, tools: tools);
    if (form == null) {
      return null;
    }
    final m = tsdmAppMap(json);
    final reasonField = tsdmAppText(m['reason_field']);
    final reasons = [
      for (final r in tsdmAppList(m['reasons']))
        if (_formFieldValue.hasMatch(tsdmAppText(r['value'])) && tsdmAppText(r['value']).isNotEmpty)
          ExchangeCancelReason(value: tsdmAppText(r['value']), label: tsdmAppText(r['label']).trim()),
    ];
    if (!_formFieldName.hasMatch(reasonField) || reasons.isEmpty) {
      return null;
    }
    return ExchangeCancelForm._(form: form, reasonField: reasonField, reasons: List.unmodifiable(reasons));
  }

  /// The form.
  final ExchangeForm form;

  /// The field of the reason.
  final String reasonField;

  /// The reasons offered.
  final List<ExchangeCancelReason> reasons;

  /// The body with [reason] (one of [reasons]).
  Map<String, String> body(String reason) => form.body({reasonField: reason});

  @override
  bool operator ==(Object other) =>
      other is ExchangeCancelForm &&
      other.form == form &&
      other.reasonField == reasonField &&
      listEquals(other.reasons, reasons);

  @override
  int get hashCode => Object.hash(form, reasonField, Object.hashAll(reasons));
}

/// A row of the mirrors an author received.
@immutable
final class ExchangeReceivedMirror {
  /// Constructor.
  const ExchangeReceivedMirror({
    required this.id,
    required this.tid,
    required this.subject,
    required this.provider,
    required this.time,
    required this.status,
  });

  /// The row of [json], null when it names no mirror.
  static ExchangeReceivedMirror? fromApi(Map<String, dynamic> json, {required num timeOffset}) {
    final id = tsdmAppInt(json['id']);
    if (id <= 0) {
      return null;
    }
    return ExchangeReceivedMirror(
      id: id,
      tid: tsdmAppInt(json['tid']),
      subject: tsdmAppText(json['subject']).trim(),
      provider: ExchangeSender.fromApi(json['buyer']),
      time: tsdmAppWallClockTime(json['created'], timeOffset),
      status: ExchangeMirrorStatus.of(json['status']),
    );
  }

  /// The mirror's id.
  final int id;

  /// The thread.
  final int tid;

  /// The thread's subject.
  final String subject;

  /// Who submitted it (a buyer of the thread).
  final ExchangeSender provider;

  /// When it was submitted, the forum's wall clock.
  final DateTime? time;

  /// Where it stands.
  final ExchangeMirrorStatus status;

  @override
  bool operator ==(Object other) =>
      other is ExchangeReceivedMirror &&
      other.id == id &&
      other.tid == tid &&
      other.subject == subject &&
      other.provider == provider &&
      other.time == time &&
      other.status == status;

  @override
  int get hashCode => Object.hash(id, tid, subject, provider, time, status);
}

/// The answer of the mirrors an author received (`hhmsg_mirrors`, `schema` 83): the pending ones first.
@immutable
final class ExchangeReceivedMirrors {
  /// Constructor.
  const ExchangeReceivedMirrors({
    required this.page,
    required this.pages,
    required this.pending,
    required this.mirrors,
    required this.counts,
    required this.viewerUid,
  });

  /// The list of [json]; null when it is no usable list (another answer, `supported 0`).
  static ExchangeReceivedMirrors? fromApi(Map<String, dynamic>? json) {
    if (json == null || json['ok'] != 1 || json['type'] != 'hhmsg_mirrors' || json['supported'] != 1) {
      return null;
    }
    final rows = json['mirrors'];
    if (rows is! List) {
      return null;
    }
    final timeOffset = tsdmAppTimeOffset(json);
    final page = tsdmAppInt(json['page']);
    return ExchangeReceivedMirrors(
      page: page > 0 ? page : 1,
      pages: tsdmAppInt(json['pages']),
      pending: tsdmAppInt(json['pending']),
      mirrors: [for (final row in tsdmAppList(rows)) ?ExchangeReceivedMirror.fromApi(row, timeOffset: timeOffset)],
      counts: ExchangeCounts.fromApi(json['counts']),
      viewerUid: tsdmAppInt(json['uid']),
    );
  }

  /// This page.
  final int page;

  /// How many pages there are.
  final int pages;

  /// How many wait for the author.
  final int pending;

  /// The rows of this page.
  final List<ExchangeReceivedMirror> mirrors;

  /// The unread counts, null when the answer has none.
  final ExchangeCounts? counts;

  /// The account the answer was served to.
  final int viewerUid;

  /// There is a page after this one.
  bool get hasMore => page < pages;
}

/// The review of a mirror by the thread's author (`hhmsg_mirror`, `schema` 84).
@immutable
final class ExchangeMirrorReview {
  /// Constructor.
  const ExchangeMirrorReview({
    required this.id,
    required this.tid,
    required this.subject,
    required this.provider,
    required this.url,
    required this.note,
    required this.time,
    required this.status,
    required this.confirmedByStaff,
    required this.cancelReason,
    required this.rewards,
    required this.rewardError,
    required this.authorRewards,
    required this.authorRewardPaid,
    required this.authorRewardNotice,
    required this.accepted,
    required this.limit,
    required this.enabled,
    required this.priceBlocked,
    required this.confirm,
    required this.cancel,
    required this.counts,
    required this.viewerUid,
  });

  /// The review of [json]; null when it is no usable review (another answer, `supported 0`).
  static ExchangeMirrorReview? fromApi(Map<String, dynamic>? json) {
    if (json == null || json['ok'] != 1 || json['type'] != 'hhmsg_mirror' || json['supported'] != 1) {
      return null;
    }
    final m = tsdmAppMap(json['mirror']);
    final id = tsdmAppInt(m['id']);
    if (id <= 0) {
      return null;
    }
    final timeOffset = tsdmAppTimeOffset(json);
    final status = ExchangeMirrorStatus.of(m['status']);
    return ExchangeMirrorReview(
      id: id,
      tid: tsdmAppInt(m['tid']),
      subject: tsdmAppText(m['subject']).trim(),
      provider: ExchangeSender.fromApi(m['buyer']),
      url: tsdmAppText(m['url']).trim(),
      note: tsdmAppText(m['note']).trim(),
      time: tsdmAppWallClockTime(m['created'], timeOffset),
      status: status,
      confirmedByStaff: status == ExchangeMirrorStatus.confirmed && tsdmAppText(m['confirmer']) == 'staff',
      cancelReason: tsdmAppText(m['cancel_text']).trim(),
      rewards: ExchangeReward.listOf(m['rewards']),
      rewardError: tsdmAppText(m['reward_error']).trim(),
      authorRewards: ExchangeReward.listOf(m['author_rewards']),
      authorRewardPaid: tsdmAppInt(m['author_reward_paid']) == 1,
      authorRewardNotice: tsdmAppText(m['author_reward_notice']).trim(),
      accepted: tsdmAppInt(m['accepted']),
      limit: tsdmAppInt(m['limit']),
      enabled: tsdmAppInt(m['enabled']) == 1,
      priceBlocked: tsdmAppInt(m['price_blocked']) == 1,
      // Only a pending mirror is confirmed or cancelled, whatever a form says.
      confirm: status == ExchangeMirrorStatus.pending ? ExchangeForm.fromApi(json['confirm']) : null,
      cancel: status == ExchangeMirrorStatus.pending ? ExchangeCancelForm.fromApi(json['cancel']) : null,
      counts: ExchangeCounts.fromApi(json['counts']),
      viewerUid: tsdmAppInt(json['uid']),
    );
  }

  /// The mirror's id.
  final int id;

  /// The thread.
  final int tid;

  /// The thread's subject.
  final String subject;

  /// Who submitted it.
  final ExchangeSender provider;

  /// The download address.
  final String url;

  /// The extraction code or note, empty when none.
  final String note;

  /// When it was submitted, the forum's wall clock.
  final DateTime? time;

  /// Where it stands.
  final ExchangeMirrorStatus status;

  /// It was confirmed by a moderator, not the author.
  final bool confirmedByStaff;

  /// Why it was cancelled, as the forum words it; empty otherwise.
  final String cancelReason;

  /// What its provider gets (got) when confirmed: the system pays it.
  final List<ExchangeReward> rewards;

  /// The forum's words when the reward recorded with it is broken, empty otherwise.
  final String rewardError;

  /// The author's own reward: what confirming would give (pending), what was given ([authorRewardPaid]).
  final List<ExchangeReward> authorRewards;

  /// [authorRewards] were given.
  final bool authorRewardPaid;

  /// The forum's words about the author's reward when there is none to give or none was given, empty otherwise.
  final String authorRewardNotice;

  /// How many mirrors of the thread are confirmed.
  final int accepted;

  /// How many can be.
  final int limit;

  /// The forum takes mirrors with a reward at all.
  final bool enabled;

  /// The thread's price is below the forum's minimum for the mirror reward.
  final bool priceBlocked;

  /// The form confirming it; null when it can not be confirmed (handled already, no more taken, the price too low,
  /// the rewards switched off or broken).
  final ExchangeForm? confirm;

  /// The form cancelling it with a reason; null unless it waits.
  final ExchangeCancelForm? cancel;

  /// The unread counts, null when the answer has none.
  final ExchangeCounts? counts;

  /// The account the answer was served to.
  final int viewerUid;
}

/// One of the exchange plugin's forms sent with `tsdmapp=json&tsdmv=4` (plugin 4.4.0, 4.5.0).
enum ExchangeMirrorWrite {
  /// A mirror submitted or updated (`hhmsg_mirror_submitted`).
  submit('hhmsg_mirror_submitted'),

  /// A dead link reported (`hhmsg_alert_sent`).
  report('hhmsg_alert_sent'),

  /// A mirror confirmed by the author (`hhmsg_mirror_confirmed`).
  confirm('hhmsg_mirror_confirmed'),

  /// A mirror cancelled by the author (`hhmsg_mirror_cancelled`).
  cancel('hhmsg_mirror_cancelled'),

  /// A dead-link report received handled: the mirror's address corrected, or the content marked repaired
  /// (`hhmsg_alert_repaired`, plugin 4.5.0).
  repair('hhmsg_alert_repaired'),

  /// A mirror confirmed by a moderator (`hhmsg_mirror_confirmed`, plugin 4.5.0).
  staffConfirm('hhmsg_mirror_confirmed'),

  /// A mirror cancelled by a moderator (`hhmsg_mirror_cancelled`, plugin 4.5.0).
  staffCancel('hhmsg_mirror_cancelled'),

  /// A confirmed mirror reported dead for more than 7 days cancelled by a moderator, its reward taken back
  /// (`hhmsg_mirror_revoked`, plugin 4.5.0).
  revoke('hhmsg_mirror_revoked')
  ;

  const ExchangeMirrorWrite(this.successKey);

  /// The only `message_key` that is a success.
  final String successKey;
}

/// What a write of the exchange plugin came to.
sealed class ExchangeWriteOutcome {
  const ExchangeWriteOutcome();
}

/// Done.
final class ExchangeWriteDone extends ExchangeWriteOutcome {
  /// Constructor.
  const ExchangeWriteDone();
}

/// The forum refused it: [key] is the plugin's `message_key` (maybe empty), [message] the exchange plugin's words.
final class ExchangeWriteRefused extends ExchangeWriteOutcome {
  /// Constructor.
  const ExchangeWriteRefused({required this.key, required this.message, required this.login});

  /// The `message_key`.
  final String key;

  /// The forum's words.
  final String message;

  /// The forum asks to log in.
  final bool login;
}

/// Nothing is known: the answer was not a write result (the forum's HTTP 503 page for a stale form hash, the page of
/// a plugin switched off, no answer at all), or the plugin could not tell the exchange plugin's answer
/// (`hhmsg_unknown`). The write may or may not have been done; it is never sent again by itself.
final class ExchangeWriteUnknown extends ExchangeWriteOutcome {
  /// Constructor.
  const ExchangeWriteUnknown({this.answered = false});

  /// The plugin answered with a write result (`hhmsg_unknown`); false for an answer that is not one.
  final bool answered;
}

/// The `message_key` of a write result the plugin could not tell (plugin 4.4.0): not known to be done nor refused.
const exchangeUnknownKey = 'hhmsg_unknown';

/// The outcome of [write] from the answer [data] of a write sent for account [uid]; null when the answer was served
/// to another account.
ExchangeWriteOutcome? exchangeWriteOutcomeOf(Object? data, ExchangeMirrorWrite write, {required int uid}) {
  final result = tsdmAppWriteResultOf(data);
  if (result == null) {
    return const ExchangeWriteUnknown();
  }
  if (result.uid != uid && !(result.uid == 0 && result.login)) {
    return null;
  }
  if (result.ok && !result.login && result.messageKey == write.successKey) {
    return const ExchangeWriteDone();
  }
  if (!result.login && result.messageKey == exchangeUnknownKey) {
    return const ExchangeWriteUnknown(answered: true);
  }
  return ExchangeWriteRefused(key: result.messageKey, message: result.message, login: result.login);
}

/// Whether the account's mirror sent with [url] is what [after] (the message read again) holds: true when its own
/// mirror has that address, false when it has none or another, null when the answer has no mirrors.
bool? exchangeMirrorSubmitted(ExchangeMessageDetail? after, String url) {
  final mirrors = after?.mirrors;
  if (mirrors == null) {
    return null;
  }
  return mirrors.ownStatus != null && mirrors.ownUrl.trim() == url.trim();
}

/// Whether [write] (a confirmation or a cancellation) is what [after] (the review read again) shows: true when the
/// mirror is confirmed (cancelled), false when it still waits, null when it went another way.
bool? exchangeMirrorReviewed(ExchangeMirrorReview? after, ExchangeMirrorWrite write) {
  if (after == null) {
    return null;
  }
  return switch ((write, after.status)) {
    (_, ExchangeMirrorStatus.pending) => false,
    (ExchangeMirrorWrite.confirm, ExchangeMirrorStatus.confirmed) => true,
    (ExchangeMirrorWrite.cancel, ExchangeMirrorStatus.cancelled) => true,
    _ => null,
  };
}
