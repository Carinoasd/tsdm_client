import 'package:flutter/widgets.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:tsdm_client/extensions/string.dart';
import 'package:tsdm_client/features/local_notice/account_notice_id.dart';
import 'package:tsdm_client/features/local_notice/direct_reply.dart';
import 'package:tsdm_client/features/local_notice/keys.dart';
import 'package:tsdm_client/features/local_notice/opt_in_notifications.dart';
import 'package:tsdm_client/features/local_notice/take_back.dart';
import 'package:tsdm_client/features/notification/models/models.dart';
import 'package:tsdm_client/features/notification/utils/notice_info.dart';
import 'package:tsdm_client/features/notification/utils/notice_page_tab.dart';
import 'package:tsdm_client/features/notification/utils/push_rules.dart';
import 'package:tsdm_client/features/settings/repositories/settings_repository.dart';
import 'package:tsdm_client/i18n/strings.g.dart';
import 'package:tsdm_client/instance.dart';
import 'package:tsdm_client/shared/providers/storage_provider/storage_provider.dart';
import 'package:tsdm_client/utils/platform.dart';

export 'package:tsdm_client/features/local_notice/account_notice_id.dart';

/// Id of the notification channel carrying auto sync results.
///
/// Android creates a channel on the first show with the importance given then and never lets the app raise it
/// afterwards, so the first channel (`newNoticeChannel`, default importance, see [legacyLocalNoticeChannelId]) could
/// not be fixed in place: this is its replacement with high importance (#13). Keep the id stable from now on; a new
/// id is only worth it together with deleting the old channel at boot ([deleteLegacyLocalNoticeChannel]).
const localNoticeChannelId = 'newNoticeChannelV2';

/// The channel of [info]: the one of the newest item it announces, which its title and body name.
///
/// A notification announcing several items of different categories is posted in the channel of that headline item, as
/// it is one notification.
NoticeCategory noticeCategoryOfInfo(NotificationAutoSyncInfo info) => switch (info) {
  NotificationAutoSyncInfoPm() => NoticeCategory.pm,
  NotificationAutoSyncInfoBm() => NoticeCategory.system,
  NotificationAutoSyncInfoNotice(:final noticeType, :final fromIdType) => noticeCategoryOf(
    noticeKindOf(type: noticeType, fromIdType: fromIdType),
  ),
};

/// Name of the Android channel of [category] with the texts of [translations].
String noticeChannelName(Translations translations, NoticeCategory category) {
  final tr = translations.localNotification.channels;
  return switch (category) {
    NoticeCategory.reply => tr.reply,
    NoticeCategory.mention => tr.mention,
    NoticeCategory.rate => tr.rate,
    NoticeCategory.pm => tr.pm,
    NoticeCategory.system => tr.system,
    NoticeCategory.followedThread => tr.followedThread,
    NoticeCategory.forumNewThread => tr.forumNewThread,
    NoticeCategory.keywordAlert => tr.keywordAlert,
  };
}

/// Id of the channel used before [localNoticeChannelId].
///
/// Deleted at boot so the user does not keep a dead channel in the system notification settings.
const legacyLocalNoticeChannelId = 'newNoticeChannel';

/// Id of the notification carrying the auto sync result.
///
/// One id: a newer result replaces the previous notification instead of piling up.
const localNoticeId = 0;

/// Whether the auto sync posts system notifications now: always on Android and Windows; on iOS, macOS and Linux once
/// the user turned them on and they are allowed ([SystemNotificationGate.posts]).
///
/// Read when a notification is about to be posted (and by what only matters then, like the settings of the
/// notifications): elsewhere, or before, nothing is shown ([showLocalNotification]).
bool get autoSyncPostsNotifications => systemNotificationGate.posts;

/// Whether this platform always posted the notifications of the auto sync: Android and Windows.
///
/// For what is built once and only matters with notifications there: the in-app sync of the other logged-in accounts
/// and the setting to announce them. The opt-in platforms (iOS, macOS, Linux) announce the account in use only.
bool get alwaysPostsNotifications => systemNotificationGate.platform.alwaysPosts;

/// Whether [id] is the id of an auto sync notification: [localNoticeId], one of [localNoticeIdOf], or one offering the
/// direct reply ([directReplyNoticeIdOf]).
bool isLocalNoticeId(int? id) =>
    id == localNoticeId ||
    (id != null && (id & ~localNoticeAccountIdMask) == localNoticeAccountIdBase) ||
    isDirectReplyNoticeId(id);

/// The kind of the auto sync notification [id] in a log line, never the number (the id of an account's notification
/// holds its uid): `shared` ([localNoticeId]), `reply` (one offering the direct reply) or `own` ([localNoticeIdOf]).
String localNoticeIdKind(int id) => id == localNoticeId ? 'shared' : (isDirectReplyNoticeId(id) ? 'reply' : 'own');

/// Group (Android) of the notifications about account [uid] (0 when none is known): the auto sync's and the ones of
/// a reply typed in a notification that was not sent.
///
/// The persistent notification of the background message service (`backgroundSyncNotificationId`) is posted by its
/// plugin without a group, as the notifications of followed threads and watched forums are. Android bundles the
/// notifications an app posts without a group into one group of its own (from four of them on Android 7 on, sooner on
/// newer versions), that persistent notification included: a reply notification bundled with it showed its "reply"
/// only once the bundle was expanded, and a tap on the bundle opened the app without opening anything. A notification
/// posted in a group with its summary is never bundled that way. One group per account: the notifications of two
/// accounts are not bundled with each other either.
///
/// Every group holding a notification has its summary ([localNoticeGroupSummaryIdOf],
/// [syncLocalNoticeGroupSummaries]): Android shows a group without its summary as if it had none (and bundles it with
/// the others from Android 16 on). A group of one notification shows that notification alone, its actions on it.
String localNoticeGroupOf(int uid) => '$_groupPrefix${uid > 0 ? uid : 0}';

const _groupPrefix = 'tsdm.notice.';

/// The account of [group] ([localNoticeGroupOf]), null when it is not one of these groups.
int? _uidOfGroup(String? group) {
  if (group == null || !group.startsWith(_groupPrefix)) {
    return null;
  }
  final uid = int.tryParse(group.substring(_groupPrefix.length));
  return uid == null || uid < 0 ? null : uid;
}

/// Id of the summary of the group of account [uid] ([localNoticeGroupOf]).
int localNoticeGroupSummaryIdOf(int uid) => _summaryIdBase | ((uid > 0 ? uid : 0) & localNoticeAccountIdMask);

/// Whether [id] is the id of the summary of a group ([localNoticeGroupSummaryIdOf]).
bool isLocalNoticeGroupSummaryId(int? id) => id != null && (id & ~localNoticeAccountIdMask) == _summaryIdBase;

const _summaryIdBase = 0x70000000;

/// Post the summary of every group ([localNoticeGroupOf]) holding a notification in the shade of [plugin] and none
/// yet, with the texts of [translations]; take back the summary of every group holding none (its last notification was
/// replaced, answered, tapped or taken back). Android only, called after the app posts or takes back such
/// notifications and when it comes back to the front. Without [translations] only summaries are taken back. Never
/// throws: a shade that can not be read leaves everything as it is.
///
/// The summary is silent (the notifications of the group alert, not it), posted in the channel of a notification of
/// its group, and opens the notice page of its account.
Future<void> syncLocalNoticeGroupSummaries(FlutterLocalNotificationsPlugin plugin, {Translations? translations}) async {
  try {
    final shown = await plugin.getActiveNotifications();
    final summaries = <int>{};
    final channels = <int, String?>{};
    for (final n in shown) {
      if (isLocalNoticeGroupSummaryId(n.id)) {
        summaries.add(n.id!);
        continue;
      }
      final uid = _uidOfGroup(n.groupKey);
      if (uid != null) {
        channels.putIfAbsent(uid, () => n.channelId);
      }
    }
    final orphans = {
      for (final id in summaries)
        if (!channels.keys.any((uid) => localNoticeGroupSummaryIdOf(uid) == id)) id,
    };
    if (orphans.isNotEmpty) {
      // Android takes the notifications of a group back with its summary: another isolate (the background message
      // service, the reply's) may have posted one in the group since the shade was read. Read again right before.
      for (final n in await plugin.getActiveNotifications()) {
        final uid = isLocalNoticeGroupSummaryId(n.id) ? null : _uidOfGroup(n.groupKey);
        if (uid != null) {
          orphans.remove(localNoticeGroupSummaryIdOf(uid));
        }
      }
      for (final id in orphans) {
        await plugin.cancel(id: id);
      }
    }
    if (translations == null) {
      return;
    }
    for (final MapEntry(key: uid, value: channelId) in channels.entries) {
      final id = localNoticeGroupSummaryIdOf(uid);
      if (summaries.contains(id)) {
        continue;
      }
      final tr = translations.localNotification;
      final category = NoticeCategory.values.where((e) => e.channelId == channelId).firstOrNull;
      await plugin.show(
        id: id,
        title: tr.notice.title,
        payload: uid > 0 ? LocalNoticeKeys.openNotificationOf(uid) : LocalNoticeKeys.openNotification,
        notificationDetails: NotificationDetails(
          android: AndroidNotificationDetails(
            category?.channelId ?? localNoticeChannelId,
            category == null ? tr.channelName : noticeChannelName(translations, category),
            channelDescription: tr.channelDesc,
            importance: Importance.high,
            priority: Priority.high,
            visibility: NotificationVisibility.private,
            silent: true,
            groupKey: localNoticeGroupOf(uid),
            setAsGroupSummary: true,
            groupAlertBehavior: GroupAlertBehavior.children,
          ),
        ),
      );
    }
  } on Object catch (e) {
    talker.warning('local notice: group summaries not synced: $e');
  }
}

/// The account a notification is about, see [showLocalNotificationWith].
final class LocalNoticeAccount {
  /// Constructor.
  const LocalNoticeAccount({required this.uid, this.username, this.named = false});

  /// The account.
  final int uid;

  /// Its name, for the title of a [named] notification.
  final String? username;

  /// Whether every saved account is announced (`SettingsKeys.backgroundSyncAllAccounts`): the title names the account,
  /// the account gets a notification of its own ([localNoticeIdOf]) and the payload names it. Otherwise the
  /// notification is exactly what it always was, one for the account in use.
  final bool named;

  /// The name a title of a [named] notification starts with; null when it is not named or its name is not known.
  String? get namedAs => named && username != null && username!.isNotEmpty ? username : null;
}

/// [title] of a notification about [account]: `[name] title` when the account is named ([LocalNoticeAccount.namedAs]),
/// [title] as it is otherwise. The rule of every notification of the auto sync and of the outcomes of a direct reply.
String localNoticeTitleOf(LocalNoticeAccount? account, String title) => switch (account?.namedAs) {
  final username? => '[$username] $title',
  null => title,
};

/// What is posted for an auto sync result: id, title, body and payload of the notification, and the lines and the
/// summary of its expanded form (Android's inbox style; empty for a single new item).
typedef LocalNotificationContent = ({
  int id,
  String title,
  String body,
  String payload,
  List<String> lines,
  String? summary,
});

/// Build the notification of [info] with the texts of [translations], about [account] when known.
///
/// The title and the body say who did what: "A 回复了你的帖子" and the thread, "B 发来私信" and the message, the text
/// of the notice when its kind has no sentence of its own. With several new items the body adds the counts, and the
/// expanded notification lists them (the lines of the content, newest first) with the counts as its summary.
/// A result without the details (built elsewhere, the test notification of the settings page) keeps the old texts.
///
/// A [LocalNoticeAccount.named] notification (every logged-in account announced) names its account in the title, has
/// an id of its own ([localNoticeIdOf]) and a payload naming the account ([LocalNoticeKeys.openNotificationOf]): a tap
/// opens the notice page as that account, switching to it first when another one is in use by then. Any other
/// notification is the one it always was: one id, the payload of the account in use
/// ([LocalNoticeKeys.openNotification]).
///
/// A notification of a single new item also carries what it is about ([LocalNoticeKeys.withTarget]): the floor of the
/// notice, the conversation of the message, and always the account it is about, named or not. A tap opens that
/// instead of the notice page, as that account: switching to it first when another one is in use by then (an item of
/// one account must never be opened, nor marked read, as another one). Without an [account] there is no target.
///
/// With [hideContent] (`SettingsKeys.notificationHideContent`) the notification only says how many new items came:
/// the plain title (naming the account when [LocalNoticeAccount.named]), the counts, no list.
LocalNotificationContent localNotificationContentOf(
  Translations translations,
  NotificationAutoSyncInfo info, {
  LocalNoticeAccount? account,
  bool hideContent = false,
}) {
  final tr = translations.localNotification;
  final head = hideContent ? (title: null, body: _countsOf(translations, info)) : _headOf(translations, info);
  final named = account != null && account.named;
  final String title;
  if (head.title case final headTitle?) {
    title = localNoticeTitleOf(account, headTitle);
  } else if (account?.namedAs case final username?) {
    title = tr.notice.titleOf(username: username);
  } else {
    title = tr.notice.title;
  }
  final base = named ? LocalNoticeKeys.openNotificationOf(account.uid) : LocalNoticeKeys.openNotification;
  final target = info.total == 1 && account != null
      ? _targetOf(info, named: !hideContent && directReplyFits(info))
      : null;
  final several = !hideContent && info.total > 1 && info.lines.isNotEmpty;
  final counts = _countsOf(translations, info);
  return (
    id: named ? localNoticeIdOf(account.uid) : localNoticeId,
    title: title,
    body: several ? '${head.body}\n$counts' : head.body,
    payload: target == null
        ? LocalNoticeKeys.withTab(base, _tabOf(info))
        : LocalNoticeKeys.withTarget(LocalNoticeKeys.openNotificationOf(account!.uid), target),
    lines: several ? [for (final line in info.lines) _lineOf(translations, line)] : const [],
    summary: several
        ? (info.total > info.lines.length ? '$counts · ${tr.notice.more(n: info.total - info.lines.length)}' : counts)
        : null,
  );
}

/// Longest thread title written in a notification, in characters.
const _threadTitleLength = 24;

/// Title (null for the old generic one) and body of the notification of [info].
({String? title, String body}) _headOf(Translations translations, NotificationAutoSyncInfo info) {
  final tr = translations.localNotification.notice;
  switch (info) {
    case NotificationAutoSyncInfoPm(:final user, :final msg, :final peerUid, :final lines):
      // A result without the details keeps the old body: the counts and the message.
      if (peerUid == null && lines.isEmpty) {
        return (title: null, body: localNotificationBodyOf(translations, info));
      }
      return (title: tr.pmFrom(user: user), body: msg);
    case NotificationAutoSyncInfoBm(:final msg, :final lines):
      if (lines.isEmpty) {
        return (title: null, body: localNotificationBodyOf(translations, info));
      }
      return (title: tr.bmTitle, body: msg);
    case NotificationAutoSyncInfoNotice(
      :final msg,
      :final nid,
      :final author,
      :final noticeType,
      :final fromIdType,
      :final threadTitle,
      :final quote,
      :final tid,
      :final pid,
    ):
      if (nid == null) {
        return (title: null, body: localNotificationBodyOf(translations, info));
      }
      final kind = noticeKindOf(
        type: noticeType,
        fromIdType: fromIdType,
        target: tid == null && pid == null ? null : NoticeTarget(tid: tid, pid: pid),
      );
      final action = noticeActionOf(translations, kind, author);
      if (action == null) {
        // The forum's text already says who did what.
        return (title: tr.noticeTitle, body: msg);
      }
      final detail = [
        if (threadTitle != null) tr.threadTitle(title: threadTitle.truncate(_threadTitleLength, ellipsis: true)),
        ?quote,
      ].join(' ');
      return (title: action, body: detail.isEmpty ? msg : detail);
  }
}

/// What a tap on the notification of [info], a single new item, opens; null when it names nothing.
///
/// With [named] (a notification offering the direct reply, its content shown) the target also carries the title of the
/// thread or the name of the peer ([LocalNoticeTarget.title]): the draft kept from a reply typed in it that was not
/// sent is listed by that name, also for an account that never opened the thread on this device.
LocalNoticeTarget? _targetOf(NotificationAutoSyncInfo info, {bool named = false}) {
  String? nameOf(String? name) => named && name != null && name.trim().isNotEmpty ? name.trim() : null;
  final target = switch (info) {
    NotificationAutoSyncInfoNotice(:final nid, :final tid, :final pid, :final threadTitle) => LocalNoticeTarget(
      nid: nid,
      tid: tid,
      pid: pid,
      title: nameOf(threadTitle),
    ),
    NotificationAutoSyncInfoPm(:final peerUid, :final user) => LocalNoticeTarget(peerUid: peerUid, title: nameOf(user)),
    NotificationAutoSyncInfoBm() => null,
  };
  return target == null || target.isEmpty ? null : target;
}

/// The tab of the notice page a tap on the notification of [info] opens on when it names no single item to open: the
/// private messages or the broadcast messages when they are the only kind new. Notices name none: a pushed page starts
/// on them and the home shell's tab keeps the one it shows; such a payload stays the plain one every version reads.
NoticePageTab? _tabOf(NotificationAutoSyncInfo info) => switch (noticePageTabOfCounts(
  notice: info.notice,
  personalMessage: info.personalMessage,
  broadcastMessage: info.broadcastMessage,
)) {
  NoticePageTab.notice || null => null,
  final tab => tab,
};

/// The counts of new items of [info], the kinds with none left out: "2 条提醒 · 1 条私信".
String _countsOf(Translations translations, NotificationAutoSyncInfo info) {
  final tr = translations.localNotification.notice;
  return [
    if (info.notice > 0) tr.noticeCount(n: info.notice),
    if (info.personalMessage > 0) tr.pmCount(n: info.personalMessage),
    if (info.broadcastMessage > 0) tr.bmCount(n: info.broadcastMessage),
  ].join(' · ');
}

/// One line of the expanded notification.
String _lineOf(Translations translations, NotificationAutoSyncLine line) {
  final tr = translations.localNotification.notice;
  return switch (line.kind) {
    NotificationAutoSyncLineKind.notice => line.text,
    NotificationAutoSyncLineKind.personalMessage => tr.pmLine(user: line.user ?? '', msg: line.text),
    NotificationAutoSyncLineKind.broadcastMessage => tr.bmLine(msg: line.text),
  };
}

/// Windows 平台使用的系统预设提示音。
///
/// 可选值见 [WindowsNotificationSound] 枚举：
/// - defaultSound: 系统默认通知音
/// - im: IM 消息音（当前使用）
/// - mail: 邮件音
/// - reminder: 提醒音
/// - sms: 短信音
/// - alarm1 ~ alarm10: 10 种闹钟音
/// - call1 ~ call10: 10 种来电音
///
/// 注意：只有系统预设音才能在未 MSIX 打包时正常播放。自定义 mp3/wav 需要 MSIX，
/// 因为 Windows 只接受 `ms-appx://` 或 `ms-resource://` 协议引用音频文件。
const WindowsNotificationSound _windowsSound = WindowsNotificationSound.im;

/// Build the notification body text of [info].
String buildLocalNotificationBody(BuildContext context, NotificationAutoSyncInfo info) =>
    localNotificationBodyOf(context.t, info);

/// [buildLocalNotificationBody] for callers without a widget tree: the background message service passes the
/// translations of the locale it loaded from the settings (#80).
String localNotificationBodyOf(Translations translations, NotificationAutoSyncInfo info) {
  final tr = translations.localNotification;
  return switch (info) {
    NotificationAutoSyncInfoNotice(:final msg, :final notice, :final personalMessage, :final broadcastMessage) =>
      tr.notice.detail.notice(noticeCount: notice, pmCount: personalMessage, bmCount: broadcastMessage, msg: msg),
    NotificationAutoSyncInfoPm(
      :final user,
      :final msg,
      :final notice,
      :final personalMessage,
      :final broadcastMessage,
    ) =>
      tr.notice.detail.pm(
        noticeCount: notice,
        pmCount: personalMessage,
        bmCount: broadcastMessage,
        user: user,
        msg: msg,
      ),
    NotificationAutoSyncInfoBm(:final msg, :final notice, :final personalMessage, :final broadcastMessage) =>
      tr.notice.detail.bm(noticeCount: notice, pmCount: personalMessage, bmCount: broadcastMessage, msg: msg),
  };
}

/// Build the platform details of the auto sync notification.
///
/// Android: high importance and priority so the notification is shown (heads-up where the OEM allows it) instead of
/// landing silently in the shade, which is what a default-importance channel did on some devices (#13). The small
/// icon is not set here on purpose: the one given to `flnp.initialize` is used.
///
/// Windows: system toast with the IM preset sound (see [_windowsSound]).
///
/// iOS, macOS: grouped by category; Linux: the plain notification.
///
/// [title], [body], [lines] and [summary] are the texts of the notification ([LocalNotificationContent]): Android
/// shows [lines] in the inbox style when there are any, the whole [body] otherwise.
///
/// With a [category] the notification is posted in the channel of that category (named [channelName]), so the system
/// settings can switch each category off on its own; without one (the test notification of the settings page) in
/// [localNoticeChannelId].
///
/// [actions] are the Android actions of the notification (the direct reply, `direct_reply.dart`); [groupKey] its
/// Android group ([localNoticeGroupOf]).
NotificationDetails buildLocalNotificationDetails({
  required String channelName,
  required String channelDescription,
  required String ticker,
  String? title,
  String? body,
  List<String> lines = const [],
  String? summary,
  NoticeCategory? category,
  List<AndroidNotificationAction>? actions,
  String? tag,
  String? groupKey,
}) => NotificationDetails(
  android: AndroidNotificationDetails(
    category?.channelId ?? localNoticeChannelId,
    channelName,
    channelDescription: channelDescription,
    ticker: ticker,
    importance: Importance.high,
    priority: Priority.high,
    // Said once instead of left to the device's default: on a locked screen the content shows only where the user
    // allows private content of notifications; `SettingsKeys.notificationHideContent` keeps it out everywhere.
    visibility: NotificationVisibility.private,
    // Several new items are listed one per line when expanded; a single one shows its whole text.
    styleInformation: lines.isNotEmpty
        ? InboxStyleInformation(lines, contentTitle: title, summaryText: summary)
        : (body != null ? BigTextStyleInformation(body, contentTitle: title) : null),
    actions: actions,
    tag: tag,
    groupKey: groupKey,
  ),
  windows: WindowsNotificationDetails(
    audio: WindowsNotificationAudio.preset(sound: _windowsSound),
  ),
  // iOS, macOS, Linux (posted only once turned on, `opt_in_notifications.dart`): the system's banner with the title
  // and the body; the notifications of a category grouped together.
  iOS: DarwinNotificationDetails(threadIdentifier: category?.channelId ?? localNoticeChannelId),
  macOS: DarwinNotificationDetails(threadIdentifier: category?.channelId ?? localNoticeChannelId),
  linux: const LinuxNotificationDetails(),
);

/// Delete the channel that carried the notifications before [localNoticeChannelId] existed.
///
/// Android only, call once at boot after the plugin is initialized. Deleting a channel that does not exist is a no-op
/// on the platform; any failure is logged and swallowed because it must not block the boot.
Future<void> deleteLegacyLocalNoticeChannel() async {
  if (!isAndroid) {
    return;
  }
  try {
    await flnp
        .resolvePlatformSpecificImplementation<AndroidFlutterLocalNotificationsPlugin>()
        ?.deleteNotificationChannel(channelId: legacyLocalNoticeChannelId);
    talker.debug('deleted legacy local notification channel $legacyLocalNoticeChannelId');
  } on Exception catch (e, st) {
    talker.handle(e, st, 'delete legacy local notification channel $legacyLocalNoticeChannelId failed: ');
  }
}

/// Show the auto sync result [info] as a local notification.
///
/// Android: logs whether the OS reports notifications as enabled for this app before showing, because
/// `NotificationManager.notify` is a silent no-op when the app has no notification permission (#13).
///
/// Windows: shows a system toast; the IM preset sound is configured in [buildLocalNotificationDetails].
///
/// [account] is the account the result is about (the account in use for the in-app auto sync), see
/// [localNotificationContentOf].
Future<void> showLocalNotification(
  BuildContext context,
  NotificationAutoSyncInfo info, {
  LocalNoticeAccount? account,
}) async {
  if (!autoSyncPostsNotifications) {
    return;
  }
  // Taken before the await below: the context must not be used across it.
  final translations = context.t;
  try {
    // Android only: Windows has no per-app switch the plugin can read. Never log the body, it carries message text.
    final enabled = isAndroid
        ? await flnp
              .resolvePlatformSpecificImplementation<AndroidFlutterLocalNotificationsPlugin>()
              ?.areNotificationsEnabled()
        : null;
    talker.info(
      'push local notification channel=${noticeCategoryOfInfo(info).channelId} enabled=$enabled: ${info.runtimeType}',
    );
    await showLocalNotificationWith(
      plugin: flnp,
      translations: translations,
      info: info,
      account: account,
      hideContent:
          getIt.isRegistered<SettingsRepository>() &&
          getIt.get<SettingsRepository>().currentSettings.notificationHideContent,
    );
  } on Exception catch (e, st) {
    talker.handle(e, st, 'push local notification failed: ');
  }
}

/// Show [info] through [plugin] with the texts of [translations]: the same notification whoever fetched it.
///
/// The in-app auto sync calls it with the app's plugin and the widget tree's translations; the Android background
/// message service with its own plugin instance and the locale it loaded from the settings (#80). Same channel and
/// payload, so a tap is handled by the existing route logic in both cases. What is posted for [account] is
/// [localNotificationContentOf].
///
/// The notification of a single reply, quote, mention or private message about a known [account] offers the reply
/// typed in the notification ([directReplyFits], `direct_reply.dart`) when [directReply] says so (null: as the setting
/// and the app lock say now, [directReplyOffered]); never with [hideContent], which shows nothing to reply to.
///
/// Such a notification is posted under the id of its target ([directReplyNoticeIdOf]) with a tag naming its slot and
/// target ([directReplyTag]), never under the shared id of the slot: a later sync of the account posts its result
/// under another id (or updates this one for a newer item of the same target), so the target the action answers can
/// not change under a reply being typed. It gets the action only when that id holds no other target
/// ([DirectReplyPins.claim], read from [storage], the one of `getIt` by default) and the shade could be read. The
/// slot stays one notification as before: posting a result takes back the other notifications of its slot
/// ([replaceDirectReplySlot]). [android] (the platform by default) says whether the shade is read at all.
Future<void> showLocalNotificationWith({
  required FlutterLocalNotificationsPlugin plugin,
  required Translations translations,
  required NotificationAutoSyncInfo info,
  LocalNoticeAccount? account,
  bool hideContent = false,
  bool? directReply,
  StorageProvider? storage,
  @visibleForTesting bool? android,
}) async {
  final tr = translations.localNotification;
  final content = localNotificationContentOf(translations, info, account: account, hideContent: hideContent);
  final category = noticeCategoryOfInfo(info);
  var reply = account != null && !hideContent && directReplyFits(info) && (directReply ?? await directReplyOffered());
  List<({int? id, String? tag})>? shown;
  if (android ?? isAndroid) {
    try {
      shown = [for (final n in await plugin.getActiveNotifications()) (id: n.id, tag: n.tag)];
    } on Object catch (e) {
      talker.warning('read active notifications failed, no direct reply offered: $e');
    }
  }
  var id = content.id;
  String? tag;
  final slot = account != null && account.named ? account.uid : 0;
  if (reply) {
    final target = LocalNoticeKeys.parseTarget(content.payload);
    final key = target == null ? null : directReplyTargetKey(account.uid, target);
    final store = storage ?? (getIt.isRegistered<StorageProvider>() ? getIt.get<StorageProvider>() : null);
    if (key != null &&
        store != null &&
        shown != null &&
        await DirectReplyPins(store).claim(directReplyNoticeIdOf(key), key, slot: slot, shown: shown)) {
      id = directReplyNoticeIdOf(key);
      tag = directReplyTag(slot, key);
    } else {
      reply = false;
    }
  }
  if (shown != null) {
    await replaceDirectReplySlot(plugin, slot: slot, sharedId: content.id, id: id, tag: tag, shown: shown);
  }
  // Neither the target (the tag names it) nor the id (an account's holds its uid) goes in the log: only its kind.
  talker.debug('posting auto sync notification: ${localNoticeIdKind(id)}');
  if (tag == null) {
    // Which account the id announces from now on, for taking it back once read ([takeBackSyncNotifications]); one
    // offering the direct reply has its time in its pin.
    await recordLocalNoticePost(storage, id: id, uid: account?.uid);
  }
  final nd = buildLocalNotificationDetails(
    channelName: noticeChannelName(translations, category),
    category: category,
    channelDescription: tr.channelDesc,
    ticker: tr.ticker,
    title: content.title,
    body: content.body,
    lines: content.lines,
    summary: content.summary,
    actions: reply ? [directReplyActionOf(translations)] : null,
    tag: tag,
    groupKey: localNoticeGroupOf(account?.uid ?? 0),
  );
  await plugin.show(
    id: id,
    title: content.title,
    body: content.body,
    notificationDetails: nd,
    payload: content.payload,
  );
  if (shown != null) {
    await syncLocalNoticeGroupSummaries(plugin, translations: translations);
  }
}

/// Log whether the auto sync notification is still in the shade, Android only.
///
/// Read when the app comes back to the foreground. With the tap log it narrows a report down: a tap log means the
/// tap reached Dart; no tap log while the notification is still shown means nothing was tapped; no tap log and the
/// notification gone means either the user swiped it away or the tap never reached the app, which the log alone can
/// not tell apart (#14). Failures are logged and swallowed.
Future<void> logActiveLocalNotifications() async {
  if (!isAndroid) {
    return;
  }
  try {
    final active = await flnp
        .resolvePlatformSpecificImplementation<AndroidFlutterLocalNotificationsPlugin>()
        ?.getActiveNotifications();
    final shown = active?.any((e) => isLocalNoticeId(e.id)) ?? false;
    talker.debug('auto sync notification in shade: $shown');
    // A notification of a group may have gone meanwhile (tapped, swiped, timed out): its summary must not stay alone.
    await syncLocalNoticeGroupSummaries(flnp, translations: t);
  } on Exception catch (e, st) {
    talker.handle(e, st, 'read active notifications failed: ');
  }
}
