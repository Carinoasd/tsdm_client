import 'dart:async';

import 'package:bloc/bloc.dart';
import 'package:collection/collection.dart';
import 'package:dart_mappable/dart_mappable.dart';
import 'package:tsdm_client/exceptions/exceptions.dart';
import 'package:tsdm_client/extensions/date_time.dart';
import 'package:tsdm_client/extensions/fp.dart';
import 'package:tsdm_client/extensions/string.dart';
import 'package:tsdm_client/features/authentication/repository/authentication_repository.dart';
import 'package:tsdm_client/features/blocking/utils/notice_block_filter.dart';
import 'package:tsdm_client/features/multi_user/utils/switch_account.dart';
import 'package:tsdm_client/features/notification/bloc/notification_state_cubit.dart';
import 'package:tsdm_client/features/notification/models/models.dart';
import 'package:tsdm_client/features/notification/repository/notification_info_repository.dart';
import 'package:tsdm_client/features/notification/repository/notification_repository.dart';
import 'package:tsdm_client/features/notification/utils/auto_sync_info.dart';
import 'package:tsdm_client/features/notification/utils/deleted_personal_messages.dart';
import 'package:tsdm_client/features/notification/utils/fetch_bound.dart';
import 'package:tsdm_client/features/notification/utils/personal_message_sent.dart';
import 'package:tsdm_client/features/notification/utils/push_rules.dart';
import 'package:tsdm_client/instance.dart';
import 'package:tsdm_client/shared/models/notification_type.dart';
import 'package:tsdm_client/shared/providers/storage_provider/models/database/database.dart';
import 'package:tsdm_client/shared/providers/storage_provider/storage_provider.dart';
import 'package:tsdm_client/utils/logger.dart';

part 'notification_bloc.mapper.dart';
part 'notification_event.dart';
part 'notification_state.dart';

/// Read state of freshly [fetched] notices reconciled with the copies already [stored] for the same user.
///
/// * A notice seen for the first time inside the window this device fetched [since] is unread: it is news to this
///   device. The server's flag cannot be trusted for it: Discuz! X5 shows the unread marker only until the notice
///   page is listed once, and the listing may have been another device of the same account (a phone syncing every
///   minute takes the marker away before the desktop ever sees the notice, GitHub #79). Which device the user reads
///   it on is up to the user; each device clears its own copy.
/// * Without a stored bound ([since] null: first fetch on this device, the last three days come back) a notice seen
///   for the first time keeps the flag the server rendered, so a fresh install does not turn the history unread.
/// * A notice already stored keeps the local flag (the user may have read it in the app meanwhile), unless the
///   server copy is newer: Discuz merges repeated replies in one thread into the same notice and bumps its time, so
///   a newer copy is a new event and becomes unread again.
List<NoticeV2> reconcileNoticeReadState({
  required List<NoticeV2> fetched,
  required List<NoticeEntity> stored,
  int? since,
}) {
  final byNid = {for (final e in stored) e.nid: e};
  return fetched.map((n) {
    final local = byNid[n.id];
    if (local == null) {
      if (since != null && n.timestamp >= since) {
        return n.copyWith(alreadyRead: false);
      }
      return n;
    }
    if (n.timestamp > local.timestamp) {
      return n.copyWith(alreadyRead: false);
    }
    return n.copyWith(alreadyRead: local.alreadyRead ?? false);
  }).toList();
}

/// Read state of freshly [fetched] personal message conversations reconciled with the copies already [stored] for
/// the same user.
///
/// A conversation is one entry per peer holding its last message. The server flag is trustworthy: Discuz keeps the
/// "new" marker until the conversation is viewed on the server. But the user may have read it in the app only (the
/// notice card menu), so:
///
/// * A conversation seen for the first time keeps the server flag.
/// * A newer copy, or the same time with another last message, carries a new message and keeps the server flag.
/// * Otherwise the conversation is read when either side says so.
List<PersonalMessageV2> reconcilePersonalMessageReadState({
  required List<PersonalMessageV2> fetched,
  required List<PersonalMessageEntity> stored,
}) {
  final byPeer = {for (final e in stored) e.peerUid: e};
  return fetched.map((m) {
    final local = byPeer[m.peerUid];
    if (local == null || m.timestamp > local.timestamp || m.data != local.data) {
      return m;
    }
    return m.copyWith(alreadyRead: m.alreadyRead || local.alreadyRead);
  }).toList();
}

/// Read state of freshly [fetched] broadcast messages reconciled with the copies already [stored] for the same user.
///
/// A broadcast message never changes once sent: a message seen for the first time is unread, a stored one keeps the
/// local flag. Saving every fetched copy as unread, as done before, resurrected read messages whenever the last three
/// days were listed again.
List<BroadcastMessageV2> reconcileBroadcastMessageReadState({
  required List<BroadcastMessageV2> fetched,
  required List<BroadcastMessageEntity> stored,
}) {
  final byPmid = {for (final e in stored) e.pmid: e};
  return fetched.map((m) {
    final local = byPmid[m.pmid];
    if (local == null) {
      return m.copyWith(alreadyRead: false);
    }
    return m.copyWith(alreadyRead: local.alreadyRead ?? false);
  }).toList();
}

/// The part of [fetched] that is news to the user: not [stored] yet, or stored as an older copy (a notice merged with
/// a later reply, a conversation with another last message from the peer).
///
/// Only these feed the push notification of the background sync. Copies fetched again (the newest minute is fetched
/// once more on purpose, see [NotificationBloc]) and the user's own replies must not notify. Neither does a stale
/// copy, one older than the stored row: two syncs run at once (the app and the background service), and the
/// response sent first can arrive last; its older last message differs from the stored one but is not news.
NotificationV2 freshNotifications({required NotificationV2 fetched, required NotificationGroup stored}) {
  final notices = {for (final e in stored.noticeList) e.nid: e};
  final conversations = {for (final e in stored.personalMessageList) e.peerUid: e};
  final broadcasts = {for (final e in stored.broadcastMessageList) e.pmid: e};
  return fetched.copyWith(
    noticeList: fetched.noticeList.where((n) {
      final local = notices[n.id];
      return local == null || n.timestamp > local.timestamp;
    }).toList(),
    personalMessageList: fetched.personalMessageList.where((m) {
      if (m.sender) {
        return false;
      }
      final local = conversations[m.peerUid];
      if (local == null || m.timestamp > local.timestamp) {
        return true;
      }
      // The same minute with another last message is a new message; an older minute is a stale response.
      return m.timestamp == local.timestamp && m.data != local.data;
    }).toList(),
    broadcastMessageList: fetched.broadcastMessageList.where((m) => !broadcasts.containsKey(m.pmid)).toList(),
  );
}

/// [fetched] without the copies that are older than the row already [stored] for the same notice or conversation.
///
/// Such a copy comes from a response that was sent before the one that stored the newer row and arrived after it.
/// Saving it would put the older last message and time back over the newer ones (and its read flag over what the
/// reconciliation decided), so it is not written at all. Broadcast messages never change once sent.
NotificationV2 dropStaleCopies({required NotificationV2 fetched, required NotificationGroup stored}) {
  final notices = {for (final e in stored.noticeList) e.nid: e.timestamp};
  final conversations = {for (final e in stored.personalMessageList) e.peerUid: e.timestamp};
  return fetched.copyWith(
    noticeList: fetched.noticeList.where((n) => n.timestamp >= (notices[n.id] ?? 0)).toList(),
    personalMessageList: fetched.personalMessageList
        .where((m) => m.timestamp >= (conversations[m.peerUid] ?? 0))
        .toList(),
  );
}

/// Result of [persistFetchedNotification]: what was news in the fetched copies, the copies as stored (read state
/// reconciled) and the unread counts of the user recounted from storage after saving.
typedef PersistedNotification = ({NotificationV2 fresh, NotificationV2 reconciled, NotificationStateInfo unread});

/// Store the notifications [fetched] for user [uid] into [storage], reconciling their read state with the copies
/// already stored, and recount the user's unread notifications from storage afterwards.
///
/// This is the one place that turns a fetch result into stored rows: the current-user sync ([NotificationBloc]) and
/// the sync of all accounts (`NotificationSyncAllRepository`) both go through it so the two store identically.
///
/// * `fresh` is [freshNotifications] decided before the reconciled copies overwrite the stored ones: the items that
///   are news to the user.
/// * `reconciled` is [fetched] with the read state as saved.
/// * `unread` is the recount from storage, the same numbers the unread badge shows when [uid] is the current user.
///
/// Saving the server copies as they come resurrected items the user had read in the app: the last three days are
/// listed again when the last fetch is older than that, and the newest minute is fetched again on purpose. See
/// [reconcileNoticeReadState], [reconcilePersonalMessageReadState] and [reconcileBroadcastMessageReadState].
///
/// [since] is the inclusive lower bound (seconds) the fetch was asked for, null when the device had none stored: it
/// decides whether a notice seen for the first time counts as unread here, see [reconcileNoticeReadState].
///
/// [window] is the lower bound the fetch actually used, after the repository's clamp to the last three days (also
/// when [since] is null, or ahead of the device clock, GitHub #71). A conversation older than it is stored and listed
/// (a refresh the user asked for keeps every conversation of the page, GitHub #193) but is no news. The raw [since]
/// must not decide it: null on the first fetch it made every old conversation news, and a bound days ahead kept every
/// new message from being announced.
///
/// Conversations the user deleted from the app's list and that did not change since are dropped first, see
/// [dropDeletedConversations].
///
/// The read of the stored copies, the decisions and the write happen under [StorageProvider.exclusively]: the
/// background service syncs from its own isolate, and without the lock both could read the same stored copies and
/// then write one over the other. Copies older than what is stored are dropped first ([dropStaleCopies]); the DAO
/// refuses them once more at the row, whatever order the writes land in.
Future<PersistedNotification> persistFetchedNotification({
  required StorageProvider storage,
  required int uid,
  required NotificationV2 fetched,
  int? since,
  int? window,
}) => storage.exclusively(
  () => _persistFetchedNotification(storage: storage, uid: uid, received: fetched, since: since, window: window),
);

Future<PersistedNotification> _persistFetchedNotification({
  required StorageProvider storage,
  required int uid,
  required NotificationV2 received,
  int? since,
  int? window,
}) async {
  // The account was removed from this device while this fetch of it was on the way (the manage accounts page, every
  // account removed after a forgotten PIN): the rows went with it and must not come back. Asked inside the lock, as
  // the removal deletes them in a transaction too.
  if (await storage.wasAccountRemoved(uid)) {
    talker.debug('account ${"$uid".obscured(4)} was removed, fetched notification dropped');
    return (
      fresh: NotificationV2.empty,
      reconciled: received,
      unread: await countUnreadNotification(storage: storage, uid: uid),
    );
  }
  final stored = await storage.fetchNotificationSince(uid: uid, timestamp: 0).run();
  final fetched = await dropDeletedConversations(
    storage: storage,
    uid: uid,
    fetched: dropStaleCopies(fetched: received, stored: stored),
  );
  // Notices of users blocked locally by [uid], and personal messages from them, are stored as they are (unblocking
  // shows them again, the conversations stay listed) but never count as news: no system notification, no auto sync
  // hint. For notices only the author from the notice's own ignore link is used, for conversations the peer.
  final blocked = await noticeBlockListOf(storage, uid);
  final news = withoutBlockedNotices(freshNotifications(fetched: fetched, stored: stored), blocked);
  // A refresh the user asked for keeps every conversation of the page (GitHub #193): one older than the window the
  // fetch used is stored and listed, but it is no news.
  final fresh = window == null
      ? news
      : news.copyWith(personalMessageList: news.personalMessageList.where((e) => e.timestamp >= window).toList());
  // 诊断日志：区分"服务器没返回"和"fresh 过滤了"。
  // fetched 是本次从服务器拿到的所有副本，fresh 是其中真正算"新消息"的。
  // 当 fetched > 0 但 fresh == 0，说明服务器返回的都被过滤（老副本 / 自己发的）；
  // 当 fetched == 0，说明服务器没返回任何内容；两者导致"没有通知"的原因不同。
  talker.debug(
    'fresh notification: fetched(notice=${received.noticeList.length} '
    'pm=${received.personalMessageList.length} bm=${received.broadcastMessageList.length}) '
    '-> current(notice=${fetched.noticeList.length} pm=${fetched.personalMessageList.length}) '
    '-> fresh(notice=${fresh.noticeList.length} '
    'pm=${fresh.personalMessageList.length} bm=${fresh.broadcastMessageList.length})',
  );
  final info = fetched.copyWith(
    noticeList: reconcileNoticeReadState(fetched: fetched.noticeList, stored: stored.noticeList, since: since),
    personalMessageList: reconcilePersonalMessageReadState(
      fetched: fetched.personalMessageList,
      stored: stored.personalMessageList,
    ),
    broadcastMessageList: reconcileBroadcastMessageReadState(
      fetched: fetched.broadcastMessageList,
      stored: stored.broadcastMessageList,
    ),
  );
  talker.debug(
    'saving notification: uid=${"$uid".obscured(4)} notice=${info.noticeList.length} '
    'personalMessage=${info.personalMessageList.length} '
    'broadcastMessage=${info.broadcastMessageList.length}',
  );
  await storage
      .saveNotification(
        uid: uid,
        notificationGroup: NotificationGroup(
          noticeList: info.noticeList
              .map(
                (e) => NoticeEntity(
                  uid: uid,
                  nid: e.id,
                  timestamp: e.timestamp,
                  data: e.data,
                  alreadyRead: e.alreadyRead,
                  ignoreType: e.ignoreType,
                  authorId: e.authorId,
                  author: e.author,
                  fromId: e.fromId,
                  fromIdType: e.fromIdType,
                ),
              )
              .toList(),
          personalMessageList: info.personalMessageList
              .map(
                (e) => PersonalMessageEntity(
                  uid: uid,
                  timestamp: e.timestamp,
                  data: e.data,
                  peerUid: e.peerUid,
                  peerUsername: e.peerUsername,
                  sender: e.sender,
                  alreadyRead: e.alreadyRead,
                ),
              )
              .toList(),
          broadcastMessageList: info.broadcastMessageList
              .map(
                (e) => BroadcastMessageEntity(
                  uid: uid,
                  timestamp: e.timestamp,
                  data: e.data,
                  pmid: e.pmid,
                  alreadyRead: e.alreadyRead,
                ),
              )
              .toList(),
        ),
      )
      .run();
  return (fresh: fresh, reconciled: info, unread: await countUnreadNotification(storage: storage, uid: uid));
}

/// Convert a stored notice into [NoticeV2], keeping the metadata of the ignore link and of the forum's app API (null
/// for old rows).
NoticeV2 noticeEntityToV2(NoticeEntity e) => NoticeV2(
  id: e.nid,
  timestamp: e.timestamp,
  data: e.data,
  alreadyRead: e.alreadyRead ?? false,
  ignoreType: e.ignoreType,
  authorId: e.authorId,
  author: e.author,
  fromId: e.fromId,
  fromIdType: e.fromIdType,
);

/// The number of unread notifications of [uid] in [storage], the same rules as [countUnreadNotification] (blocked
/// authors and muted peers left out) without reading the notification bodies: for the account list of the avatar
/// menu, an account at a time.
Future<int> countUnreadNotificationTotal({required StorageProvider storage, required int uid}) async {
  final unread = await storage.unreadNotificationOf(uid);
  final blocked = await noticeBlockListOf(storage, uid);
  return unread.noticeAuthors.where((e) => !isBlockedNoticeAuthor(e, blocked)).length +
      unread.personalMessagePeers.where((e) => !isMutedPersonalMessagePeer(e, blocked)).length +
      unread.broadcastMessages;
}

/// Recount the unread notifications of [uid] from [storage].
///
/// Storage is the source of truth of the unread badge; this is what `NotificationBloc` publishes for the current
/// user after every mark and every sync.
Future<NotificationStateInfo> countUnreadNotification({required StorageProvider storage, required int uid}) async {
  final group = await storage.fetchNotificationSince(uid: uid, timestamp: 0).run();
  // Hidden notices of locally blocked users and conversations with them do not show in the badge; their read state
  // is left untouched.
  final blocked = await noticeBlockListOf(storage, uid);
  return NotificationStateInfo(
    notice: group.noticeList
        .where((e) => !(e.alreadyRead ?? false) && !isBlockedNoticeAuthor(e.authorId, blocked))
        .length,
    personalMessage: group.personalMessageList
        .where((e) => !e.alreadyRead && !isMutedPersonalMessagePeer(e.peerUid, blocked))
        .length,
    broadcastMessage: group.broadcastMessageList.where((e) => !(e.alreadyRead ?? false)).length,
  );
}

/// Emitter
typedef _Emit = Emitter<NotificationState>;

/// Bloc of notification.
class NotificationBloc extends Bloc<NotificationEvent, NotificationState> with LoggerMixin {
  /// Constructor.
  ///
  /// [sentRefreshDelay] is how long after the last private message sent in the app ([PersonalMessageSent]) the list
  /// is refreshed: a burst of messages refreshes once. [switchingAccount] tells whether an account switch is running,
  /// [isSwitchingAccount] by default.
  NotificationBloc({
    required NotificationRepository notificationRepository,
    required NotificationInfoRepository infoRepository,
    required AuthenticationRepository authRepo,
    required StorageProvider storageProvider,
    Duration sentRefreshDelay = const Duration(seconds: 2),
    bool Function()? switchingAccount,
  }) : _notificationRepository = notificationRepository,
       _infoRepository = infoRepository,
       _authRepo = authRepo,
       _storageProvider = storageProvider,
       _sentRefreshDelay = sentRefreshDelay,
       _switchingAccount = switchingAccount ?? (() => isSwitchingAccount),
       super(const NotificationState()) {
    on<NotificationEvent>(
      (e, emit) => switch (e) {
        NotificationUpdateAllRequested(:final bypassGate, :final forUid) => _onUpdateAllRequested(
          emit,
          bypassGate: bypassGate,
          forUid: forUid,
        ),
        NotificationReloadFromStorageRequested() => _onReloadFromStorageRequested(emit),
        NotificationRecordFetchTimeRequested(:final time) => _onRecordFetchTimeRequested(time),
        NotificationMarkReadRequested(:final recordMark) => _onMarkReadRequested(emit, recordMark),
        NotificationInfoFetched(:final info) => _onNoticeInfoFetched(emit, info),
        NotificationMarkTypeReadRequested(:final markAsRead, :final markType, :final done) => _onMarkTypeReadRequested(
          emit,
          markType,
          markAsRead: markAsRead,
          done: done,
        ),
        NotificationMarkAllReadRequested(:final done) => _onMarkAllReadRequested(emit, done),
        NotificationDeleteNoticeRequested(:final uid, :final nid) => _onDeleteNotice(emit, uid: uid, nid: nid),
        NotificationDeletePersonalMessageRequested(:final uid, :final peerUid) => _onDeletePersonalMessage(
          emit,
          uid: uid,
          peerUid: peerUid,
        ),
        NotificationDeleteBroadcastMessageRequested(:final uid, :final pmid) => _onDeleteBroadcastMessage(
          emit,
          uid: uid,
          pmid: pmid,
        ),
      },
    );

    _notificationRepository.status.listen((info) => add(NotificationInfoFetched(info)));
    _sentSubscription = PersonalMessageSent.stream.listen(_scheduleSentRefresh);
  }

  final NotificationRepository _notificationRepository;
  final NotificationInfoRepository _infoRepository;
  final AuthenticationRepository _authRepo;
  final StorageProvider _storageProvider;
  final Duration _sentRefreshDelay;
  final bool Function() _switchingAccount;

  late final StreamSubscription<int?> _sentSubscription;

  /// The pending refresh after a private message was sent.
  Timer? _sentRefreshTimer;

  /// Whether the refresh for a private message account [senderUid] sent must be skipped: the account changed since,
  /// or a switch is running and is about to change it (GitHub #193 review). It would fetch and store the pages of the
  /// other account, which sent nothing.
  bool _sentRefreshStale(int? senderUid) =>
      senderUid == null || _switchingAccount() || _authRepo.currentUser?.uid != senderUid;

  /// Refresh the conversation list of [senderUid] once, [_sentRefreshDelay] after the last private message sent
  /// (GitHub #193).
  void _scheduleSentRefresh(int? senderUid) {
    _sentRefreshTimer?.cancel();
    _sentRefreshTimer = Timer(_sentRefreshDelay, () {
      if (isClosed) {
        return;
      }
      if (_sentRefreshStale(senderUid)) {
        debug('private message sent, refresh skipped: the account changed or is switching');
        return;
      }
      debug('private message sent, refreshing the conversation list');
      add(NotificationUpdateAllRequested(bypassGate: true, forUid: senderUid));
    });
  }

  Future<void> _onUpdateAllRequested(_Emit emit, {required bool bypassGate, int? forUid}) async {
    if (state.status == NotificationStatus.loading) {
      if (!bypassGate) {
        debug('update all notifications, skipped because already loading one');
        return;
      }
      // The running fetch may be a poll the app API told to skip the pages: wait for it, then fetch them.
      debug('update all notifications bypassing the gate, waiting for the running one');
      try {
        // Closed meanwhile: the stream ends without such a state, the current one is taken.
        await stream
            .firstWhere((s) => s.status != NotificationStatus.loading, orElse: () => state)
            .timeout(const Duration(seconds: 30));
      } on TimeoutException catch (_) {
        // Still loading, checked below.
      }
      if (isClosed || state.status == NotificationStatus.loading) {
        debug('update all notifications bypassing the gate, skipped because still loading');
        return;
      }
    }
    // Checked before the state turns loading: nothing is fetched for a guest, and a state left loading would skip
    // every later sync and reload, also after logging in.
    final uid = _authRepo.currentUser?.uid;
    if (uid == null) {
      info('skip request of update notification: uid is null, not authorized');
      return;
    }
    // Asked for one account (the refresh after sending): it may have waited for a running fetch above.
    if (forUid != null && _sentRefreshStale(forUid)) {
      debug('skip request of update notification: asked for another account, or switching');
      return;
    }
    debug('updating all notifications...');

    emit(state.copyWith(status: NotificationStatus.loading));
    final lastFetchTimeEither = await _storageProvider.fetchLastFetchNoticeTime(uid).run();
    int? timestamp;
    if (lastFetchTimeEither.isRight()) {
      final datetime = lastFetchTimeEither.unwrap();
      if (datetime != null) {
        // Inclusive bound: notification times carry minute precision only, so a message arriving later in the same
        // minute as the newest one fetched last time is stamped with that very minute and an exclusive bound would
        // never fetch it. Copies fetched twice are reconciled with the stored ones, not duplicated.
        timestamp = datetime.millisecondsSinceEpoch ~/ 1000;
      }
      debug('fetch notification since ${datetime?.yyyyMMDDHHMMSS()}');
    } else {
      debug('fetch notification with default duration');
    }

    // The final state will be triggered inside repository, do NOT manually
    // update here.
    await _notificationRepository.fetchNotificationV2(uid: uid, timestamp: timestamp, bypassGate: bypassGate).run();
  }

  Future<void> _onNoticeInfoFetched(_Emit emit, NotificationInfoState infoState) async {
    late NotificationV2 info;
    late final int uid;
    int? since;
    int? window;
    DateTime? serverTime;
    DateTime? startedAt;
    switch (infoState) {
      case NotificationInfoStateFailure():
        emit(state.copyWith(status: NotificationStatus.failure));
        // The badge may still hold the header hint of the homepage: fall back to what is stored so the hint does not
        // outlive a failed sync.
        final currentUid = _authRepo.currentUser?.uid;
        if (currentUid != null) {
          await _publishUnreadCounts(currentUid);
        }
        return;
      case NotificationInfoStateLoading():
        emit(state.copyWith(status: NotificationStatus.loading));
        return;
      case NotificationInfoStateSuccess(
        uid: final u,
        info: final i,
        since: final s,
        window: final w,
        serverTime: final t,
        startedAt: final a,
      ):
        info = i;
        uid = u;
        since = s;
        window = w;
        serverTime = t;
        startedAt = a;
    }

    emit(state.copyWith(status: NotificationStatus.loading));

    // The bound of the next fetch, from the forum's clock as the auto sync and the sync of all accounts record it.
    // Not the time of the newest item: since plugin 1.9.0 the items carry the time the page path reads (the member's
    // wall clock taken as the device's local time, `apiTimeOf`), hours in the future on a device west of the member's
    // forum offset, and such a bound made the next polls find nothing new. That time is only the fallback when the
    // forum did not tell its clock, as before.
    final latestMessageTime = serverTime != null
        ? nextFetchBound(startedAt: startedAt ?? DateTime.now(), serverTime: serverTime)
        : info.latestTimestamp();

    // Store and reconcile through the shared helper, the same path the sync of all accounts uses.
    final persisted = await persistFetchedNotification(
      storage: _storageProvider,
      uid: uid,
      fetched: info,
      since: since,
      window: window,
    );
    // What is actually news, and the copies as stored.
    final fresh = persisted.fresh;
    info = persisted.reconciled;

    final currentUid = _authRepo.currentUser?.uid;
    if (currentUid != uid) {
      _dropAfterAccountChange(emit);
      return;
    }

    // Load local notice cache.
    // Here fetch all cached notice, no matter what time is it when last fetch
    // notice happened.
    final localNoticeData = await _storageProvider.fetchNotificationSince(uid: uid, timestamp: 0).run();
    debug(
      'load local notification: '
      'notice=${localNoticeData.noticeList.length} '
      'personalMessage=${localNoticeData.personalMessageList.length} '
      'broadcastMessage=${localNoticeData.broadcastMessageList.length}',
    );

    // Filter all outdated messages.
    localNoticeData.personalMessageList.removeWhere(
      (x) => x.uid == uid && info.personalMessageList.any((y) => y.peerUid == x.peerUid),
    );

    // Filter all duplicate messages.
    localNoticeData.noticeList.removeWhere((x) => info.noticeList.any((y) => x.uid == uid && x.nid == y.id));
    localNoticeData.broadcastMessageList.removeWhere(
      (x) => info.broadcastMessageList.any((y) => x.uid == uid && x.pmid == y.pmid),
    );

    // The fetched notifications and the stored ones, each list newest first ([_newestFirst]). The fetched ones used
    // to be put before the stored ones as they came, taken to be newer, which they need not be: a broadcast message
    // carries the time it was written, not when it came (#154), and the bound of a fetch reaches back a margin. The
    // notification page sorts what it shows; the search page showed the lists in this order.

    final allNotice = _newestFirst([
      ...info.noticeList,
      ...localNoticeData.noticeList.map(
        noticeEntityToV2,
      ),
    ], (e) => e.timestamp);
    final allPersonalMessage = _newestFirst([
      ...info.personalMessageList,
      ...localNoticeData.personalMessageList.map(
        (e) => PersonalMessageV2(
          timestamp: e.timestamp,
          data: e.data,
          peerUid: e.peerUid,
          peerUsername: e.peerUsername,
          sender: e.sender,
          alreadyRead: e.alreadyRead,
        ),
      ),
    ], (e) => e.timestamp);
    final allBroadcastMessage = _newestFirst([
      ...info.broadcastMessageList,
      ...localNoticeData.broadcastMessageList.map(
        (e) =>
            BroadcastMessageV2(timestamp: e.timestamp, data: e.data, pmid: e.pmid, alreadyRead: e.alreadyRead ?? false),
      ),
    ], (e) => e.timestamp);

    // Post the latest unread notification info to global state cubit: recounted from storage like every other path,
    // so notices of locally blocked users and conversations with them (or all attributed ones while the list can not
    // be read) never reach the badge. Counting the raw lists above overwrote the filtered badge whenever the notification page was not open to
    // correct it. Skipped when the account changed meanwhile.
    //
    // The push rules are read before the account check: nothing between the check and the emit may await.
    final rules = await NotificationPushRules.read(_storageProvider);
    await _publishUnreadCounts(uid);
    if (_authRepo.currentUser?.uid != uid) {
      _dropAfterAccountChange(emit);
      return;
    }

    // Post the latest sync result in the action to global auto sync info state
    // cubit.
    //
    // Here the state posted only including ones received from server in this
    // sync action that are news to the user, not former ones, local storage
    // ones or copies fetched again.
    //
    // MARK: flnp
    final latest = autoSyncInfoOf(fresh, rules: rules);
    if (latest != null) {
      _infoRepository.updateAutoSyncInfo(latest);
    }

    emit(
      state.copyWith(
        status: NotificationStatus.success,
        noticeList: allNotice,
        personalMessageList: allPersonalMessage,
        broadcastMessageList: allBroadcastMessage,
        latestTime: latestMessageTime,
        ownerUid: uid,
      ),
    );
  }

  /// [list] newest first by [timeOf], the order among the same time kept, as the notification page sorts its tabs.
  static List<T> _newestFirst<T>(List<T> list, int Function(T) timeOf) {
    mergeSort<T>(list, compare: (a, b) => timeOf(b).compareTo(timeOf(a)));
    return list;
  }

  /// The current account changed while a fetch result of another account was handled: nothing of that result is
  /// shown, and the state is reset instead of left loading.
  ///
  /// A state left loading made the later syncs and reloads of the current account skip themselves. The lists and the
  /// latest time in the state may belong to the previous account and are dropped as well: a mark as read keeps the
  /// latest time it finds in the state, and the latest time of a success is recorded as the fetch time of the current
  /// account.
  void _dropAfterAccountChange(_Emit emit) {
    debug('Async gap meets uid changes, do NOT update state.');
    emit(const NotificationState());
  }

  Future<void> _onMarkTypeReadRequested(
    _Emit emit,
    NotificationType markType, {
    required bool markAsRead,
    Completer<bool>? done,
  }) async {
    // [done] always ends: false when nothing was written or the write failed, the page says so.
    try {
      await _markTypeRead(emit, markType, markAsRead: markAsRead, done: done);
    } on Object catch (e, st) {
      error('failed to mark all ${markType.name} as read: $e');
      handleRaw(e, st);
      if (done != null && !done.isCompleted) {
        done.complete(false);
      }
    }
  }

  /// Mark every item of [markType] of the current account as [markAsRead], the way [_markAllRead] marks all three
  /// kinds: the lists on screen change only once the marks are written, and only while they are still the lists of
  /// the account the marks were written for.
  ///
  /// The lists were changed before, whatever the write said, and the status set to success even after an account
  /// switch had reset the state: the next reload brought the unread items back, or the new account saw empty lists.
  Future<void> _markTypeRead(
    _Emit emit,
    NotificationType markType, {
    required bool markAsRead,
    Completer<bool>? done,
  }) async {
    final uid = _authRepo.currentUser?.uid;
    if (uid == null) {
      error('intend to mark all notice for user but uid not found');
      done?.complete(false);
      return;
    }

    final written = await _storageProvider
        .markTypeAsRead(notificationType: markType, uid: uid, alreadyRead: markAsRead)
        .run();
    if (written.isLeft()) {
      error('failed to mark all ${markType.name} as read');
      done?.complete(false);
      return;
    }
    if (_authRepo.currentUser?.uid != uid) {
      // Written for the account it was asked for; the lists on screen are another one's now.
      debug('Async gap meets uid changes, do NOT update state.');
      done?.complete(true);
      return;
    }
    await _publishUnreadCounts(uid);
    // The lists on screen are another account's (switched, its lists not in yet): they are rebuilt for the new one,
    // nothing to update in place.
    if (state.ownerUid == null || state.ownerUid == uid) {
      switch (markType) {
        case NotificationType.notice:
          final list = state.noticeList.map((e) => e.copyWith(alreadyRead: markAsRead)).toList();
          emit(state.copyWith(noticeList: list));
        case NotificationType.personalMessage:
          final list = state.personalMessageList.map((e) => e.copyWith(alreadyRead: markAsRead)).toList();
          emit(state.copyWith(personalMessageList: list));
        case NotificationType.broadcastMessage:
          final list = state.broadcastMessageList.map((e) => e.copyWith(alreadyRead: markAsRead)).toList();
          emit(state.copyWith(broadcastMessageList: list));
      }
    }
    done?.complete(true);
  }

  Future<void> _onMarkAllReadRequested(_Emit emit, Completer<bool>? done) async {
    // [done] always ends: false when nothing was written or the write failed, the page says so.
    try {
      await _markAllRead(emit, done);
    } on Object catch (e, st) {
      error('failed to mark all notifications as read: $e');
      handleRaw(e, st);
      if (done != null && !done.isCompleted) {
        done.complete(false);
      }
    }
  }

  Future<void> _markAllRead(_Emit emit, Completer<bool>? done) async {
    final uid = _authRepo.currentUser?.uid;
    if (uid == null) {
      error('intend to mark all notifications as read but uid not found');
      done?.complete(false);
      return;
    }
    for (final type in NotificationType.values) {
      final written = await _storageProvider.markTypeAsRead(notificationType: type, uid: uid, alreadyRead: true).run();
      if (written.isLeft()) {
        error('failed to mark all ${type.name} as read');
        done?.complete(false);
        return;
      }
    }
    if (_authRepo.currentUser?.uid != uid) {
      // Written for the account it was asked for; the lists on screen are another one's now.
      debug('Async gap meets uid changes, do NOT update state.');
      done?.complete(true);
      return;
    }
    await _publishUnreadCounts(uid);
    // The lists on screen are another account's (switched, its lists not in yet): they are rebuilt for the new one,
    // nothing to update in place.
    if (state.ownerUid == null || state.ownerUid == uid) {
      emit(
        state.copyWith(
          noticeList: state.noticeList.map((e) => e.alreadyRead ? e : e.copyWith(alreadyRead: true)).toList(),
          personalMessageList: state.personalMessageList
              .map((e) => e.alreadyRead ? e : e.copyWith(alreadyRead: true))
              .toList(),
          broadcastMessageList: state.broadcastMessageList
              .map((e) => e.alreadyRead ? e : e.copyWith(alreadyRead: true))
              .toList(),
        ),
      );
    }
    done?.complete(true);
  }

  Future<void> _onRecordFetchTimeRequested(DateTime time) async {
    if (time.year < 2025) {
      warning('not going to record fetch time as we are in 2025, at least');
      return;
    }

    final uid = _authRepo.currentUser?.uid;
    if (uid == null) {
      error('failed to update last fetch notice time: uid not found');
      return;
    }
    // Never move the time backwards: the state keeps the bound of an earlier fetch and publishes it again on every
    // success of a mark as read, while the auto sync and the sync of all accounts may have moved the time on since.
    // A stored time too far ahead of the device clock is no bound (the fetch ignores it, see
    // `NotificationRepository.boundAheadTolerance`) and is replaced: older builds recorded the time of the newest
    // item, hours in the future on a device west of the member's forum offset.
    final stored = (await _storageProvider.fetchLastFetchNoticeTime(uid).run()).getOrElse((_) => null);
    if (stored != null &&
        !stored.isAfter(DateTime.now().add(NotificationRepository.boundAheadTolerance)) &&
        !time.isAfter(stored)) {
      debug('keep last fetch notification time ${stored.yyyyMMDDHHMMSS()}, ${time.yyyyMMDDHHMMSS()} is not later');
      return;
    }
    debug('update last fetch notification time to ${time.yyyyMMDDHHMMSS()}');
    await _storageProvider.updateLastFetchNoticeTime(uid, time).run();
  }

  /// The event handler of marking some kind of notice as read or unread.
  ///
  /// The mark is always written to storage, the source of truth for the unread badge, even when the item is not in
  /// the current state: the state is empty until a sync succeeded, while a conversation can be opened from a profile
  /// or a friend card at any time. The state copy, when there is one, is updated in place for the list on screen and
  /// the unread counts are recounted from storage afterwards, see [_publishUnreadCounts].
  Future<void> _onMarkReadRequested(_Emit emit, RecordMark recordMark) async {
    // A conversation is told by the account and the read state, without the other member: logs go into bug reports.
    final markLogged = recordMark is RecordMarkPersonalMessage
        ? 'RecordMarkPersonalMessage(uid: ${recordMark.uid}, alreadyRead: ${recordMark.alreadyRead})'
        : '$recordMark';
    debug('mark notice: $markLogged');
    final int uid;
    final AsyncVoidEither task;
    switch (recordMark) {
      case RecordMarkNotice(uid: final u, :final nid, alreadyRead: final read):
        uid = u;
        final list = state.noticeList.toList();
        final targetIndex = list.indexWhere((e) => e.id == nid);
        if (targetIndex >= 0) {
          list[targetIndex] = list[targetIndex].copyWith(alreadyRead: read);
          emit(state.copyWith(noticeList: list));
        }
        task = _storageProvider.markNoticeAsRead(uid: uid, nid: nid, read: read);
      case RecordMarkPersonalMessage(uid: final u, :final peerUid, alreadyRead: final read):
        uid = u;
        final list = state.personalMessageList.toList();
        final targetIndex = list.indexWhere((e) => e.peerUid == peerUid);
        if (targetIndex >= 0) {
          list[targetIndex] = list[targetIndex].copyWith(alreadyRead: read);
          emit(state.copyWith(personalMessageList: list));
        }
        task = _storageProvider.markPersonalMessageAsRead(uid: uid, peerUid: peerUid, read: read);
      case RecordMarkBroadcastMessage(uid: final u, :final timestamp, alreadyRead: final read):
        uid = u;
        final list = state.broadcastMessageList.toList();
        final targetIndex = list.indexWhere((e) => e.timestamp == timestamp);
        if (targetIndex >= 0) {
          list[targetIndex] = list[targetIndex].copyWith(alreadyRead: read);
          emit(state.copyWith(broadcastMessageList: list));
        }
        task = _storageProvider.markBroadcastMessageAsRead(uid: uid, timestamp: timestamp, read: read);
    }
    await task.run();
    await _publishUnreadCounts(uid);
  }

  /// Recount the unread notifications of [uid] from storage and publish them to the global unread state.
  ///
  /// Cards adjust the badge by one for instant feedback, which drifts (a card tapped twice, a mark that never
  /// reached storage); the recount makes the badge follow what the notification page lists. Skipped when [uid] is no
  /// longer the current user.
  Future<void> _publishUnreadCounts(int uid) async {
    if (_authRepo.currentUser?.uid != uid) {
      debug('skip publishing unread counts: not the current user');
      return;
    }
    final unread = await countUnreadNotification(storage: _storageProvider, uid: uid);
    if (_authRepo.currentUser?.uid != uid) {
      return;
    }
    _infoRepository.updateInfo(
      unreadNoticeCount: unread.notice,
      unreadPersonalMessageCount: unread.personalMessage,
      unreadBroadcastMessageCount: unread.broadcastMessage,
    );
  }

  /// Rebuild the lists in state from what is stored for the current user, without a network fetch.
  ///
  /// Used after the sync of all accounts wrote the current user's rows through [persistFetchedNotification]: the page
  /// then lists them right away instead of on its next pull-to-refresh. Skipped while a fetch is in flight, its result
  /// rebuilds the lists anyway.
  Future<void> _onReloadFromStorageRequested(_Emit emit) async {
    if (state.status == NotificationStatus.loading) {
      debug('reload notification from storage, skipped because already loading');
      return;
    }
    final uid = _authRepo.currentUser?.uid;
    if (uid == null) {
      debug('skip reload notification from storage: uid is null, not authorized');
      return;
    }
    final group = await _storageProvider.fetchNotificationSince(uid: uid, timestamp: 0).run();
    if (_authRepo.currentUser?.uid != uid) {
      debug('Async gap meets uid changes, do NOT update state.');
      return;
    }
    final noticeList = group.noticeList.map(noticeEntityToV2).toList();
    final personalMessageList = group.personalMessageList
        .map(
          (e) => PersonalMessageV2(
            timestamp: e.timestamp,
            data: e.data,
            peerUid: e.peerUid,
            peerUsername: e.peerUsername,
            sender: e.sender,
            alreadyRead: e.alreadyRead,
          ),
        )
        .toList();
    final broadcastMessageList = group.broadcastMessageList
        .map(
          (e) => BroadcastMessageV2(
            timestamp: e.timestamp,
            data: e.data,
            pmid: e.pmid,
            alreadyRead: e.alreadyRead ?? false,
          ),
        )
        .toList();
    debug(
      'reload notification from storage: notice=${noticeList.length} personalMessage=${personalMessageList.length} '
      'broadcastMessage=${broadcastMessageList.length}',
    );
    emit(
      state.copyWith(
        status: NotificationStatus.success,
        noticeList: noticeList,
        personalMessageList: personalMessageList,
        broadcastMessageList: broadcastMessageList,
        // Nothing was fetched here, so there is no fetch time to record. The latest time in the state may come from a
        // fetch of the previous account (a change of the block list reloads right after every account switch), and
        // the latest time of a success is recorded as the fetch time of the current account.
        latestTime: null,
        ownerUid: uid,
      ),
    );
    // Also after a change of the local block list: hidden notices and muted conversations do not count.
    await _publishUnreadCounts(uid);
  }

  Future<void> _onDeleteNotice(_Emit emit, {required int uid, required int nid}) async {
    emit(state.copyWith(noticeList: state.noticeList.toList()..removeWhere((e) => e.id == nid)));
    await _storageProvider.deleteNotice(uid: uid, nid: nid).run();
  }

  /// The delete is local only: it is remembered so the next fetch of the same conversation does not store it again,
  /// see [deletePersonalMessageRemembered].
  Future<void> _onDeletePersonalMessage(_Emit emit, {required int uid, required int peerUid}) async {
    final shown = state.personalMessageList.where((e) => e.peerUid == peerUid).firstOrNull;
    emit(
      state.copyWith(personalMessageList: state.personalMessageList.toList()..removeWhere((e) => e.peerUid == peerUid)),
    );
    await deletePersonalMessageRemembered(storage: _storageProvider, uid: uid, peerUid: peerUid, shown: shown);
  }

  Future<void> _onDeleteBroadcastMessage(_Emit emit, {required int uid, required int pmid}) async {
    emit(state.copyWith(broadcastMessageList: state.broadcastMessageList.toList()..removeWhere((e) => e.pmid == pmid)));
    await _storageProvider.deleteBroadcastMessage(uid: uid, pmid: pmid).run();
  }

  /// Do NOT dispose [_infoRepository] here because the state cubit owns it.
  @override
  Future<void> close() async {
    _sentRefreshTimer?.cancel();
    await _sentSubscription.cancel();
    await _notificationRepository.dispose();
    return super.close();
  }
}
