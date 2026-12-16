/// The notification of the auto sync about an account ("Bob: …", "2 条提醒") is taken back once its items were read in
/// the app: "mark all read" on the notice page, or the notice page shown for that account, while the app is resumed
/// and the auto sync posts notifications (usability audit, notify-3). It stayed in the shade, and kept the launcher's
/// dot, until it was tapped, swiped away or replaced by a newer result, while the notification of a followed thread
/// already went away once the thread was read.
///
/// * The account's own notification, and the shared one only when it was last posted about that account (the app and
///   the background message service record which account and when, both posting under the same ids), or, posted by
///   an older version, when that account is the only one saved.
/// * One offering the reply typed in the notification is closed as the isolate of a reply closes it (posted again
///   without the reply, then taken back), never cancelled with its reply still open.
/// * What was posted after the read stays; followed threads, watched forums, the outcome of a reply and the service's
///   notification are never touched; the group summaries follow.
/// * The page counts as seen once it stayed in front for a moment: a resume whose tap pushes another page shows it
///   for a few frames only. Nothing is seen while the app lock or the screen of a required update covers the app; a
///   switch of the account while the page stays in front starts it again for the account switched to.
/// * The record of a post names its account only in the database: a write the database refuses still posts, and no
///   log line holds the account or the id of its notification. The record of an account's own notification goes with
///   the account.
///
/// Synthetic accounts and a recording plugin only: nothing reaches a forum or the system.
library;

import 'dart:async';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:talker_flutter/talker_flutter.dart';
import 'package:tsdm_client/constants/constants.dart';
import 'package:tsdm_client/features/app_lock/cubit/app_lock_cubit.dart';
import 'package:tsdm_client/features/app_lock/models/app_lock_config.dart';
import 'package:tsdm_client/features/app_lock/repository/app_lock_store.dart';
import 'package:tsdm_client/features/app_lock/repository/biometric_authenticator.dart';
import 'package:tsdm_client/features/app_lock/repository/pin_hasher.dart';
import 'package:tsdm_client/features/app_lock/widgets/app_lock_gate.dart';
import 'package:tsdm_client/features/authentication/repository/authentication_repository.dart';
import 'package:tsdm_client/features/authentication/repository/models/models.dart';
import 'package:tsdm_client/features/blocking/cubit/user_block_cubit.dart';
import 'package:tsdm_client/features/blocking/repository/user_block_repository.dart';
import 'package:tsdm_client/features/forum_watch/utils/forum_watch_notice.dart';
import 'package:tsdm_client/features/local_notice/direct_reply.dart';
import 'package:tsdm_client/features/local_notice/keys.dart';
import 'package:tsdm_client/features/local_notice/opt_in_notifications.dart';
import 'package:tsdm_client/features/local_notice/show.dart';
import 'package:tsdm_client/features/local_notice/take_back.dart';
import 'package:tsdm_client/features/multi_user/cubit/current_account_cubit.dart';
import 'package:tsdm_client/features/notification/bloc/auto_notification_cubit.dart';
import 'package:tsdm_client/features/notification/bloc/notification_bloc.dart';
import 'package:tsdm_client/features/notification/bloc/notification_state_cubit.dart';
import 'package:tsdm_client/features/notification/models/models.dart';
import 'package:tsdm_client/features/notification/repository/notification_info_repository.dart';
import 'package:tsdm_client/features/notification/repository/notification_repository.dart';
import 'package:tsdm_client/features/notification/view/notification_page.dart';
import 'package:tsdm_client/features/notification/widgets/sync_notice_take_back.dart';
import 'package:tsdm_client/features/settings/bloc/settings_bloc.dart';
import 'package:tsdm_client/features/settings/repositories/settings_repository.dart';
import 'package:tsdm_client/features/thread_follow/utils/followed_thread_notice.dart';
import 'package:tsdm_client/features/tsdmapp/tsdmapp_api.dart';
import 'package:tsdm_client/features/update/widgets/forced_update_gate.dart';
import 'package:tsdm_client/i18n/strings.g.dart';
import 'package:tsdm_client/instance.dart';
import 'package:tsdm_client/routes/screen_paths.dart';
import 'package:tsdm_client/shared/models/models.dart';
import 'package:tsdm_client/shared/models/notification_type.dart';
import 'package:tsdm_client/shared/providers/cookie_provider/cookie_provider.dart';
import 'package:tsdm_client/shared/providers/image_cache_provider/image_cache_provider.dart';
import 'package:tsdm_client/shared/providers/net_client_provider/net_client_provider.dart';
import 'package:tsdm_client/shared/providers/net_client_provider/net_error_saver.dart';
import 'package:tsdm_client/shared/providers/providers.dart';
import 'package:tsdm_client/shared/providers/storage_provider/models/database/database.dart';
import 'package:tsdm_client/shared/providers/storage_provider/storage_provider.dart';
import 'package:tsdm_client/shared/repositories/fragments_repository/fragments_repository.dart';
import 'package:tsdm_client/utils/redacting_talker.dart';

const _alice = UserLoginInfo(username: 'Alice', uid: 1000);
const _bob = UserLoginInfo(username: 'Bob', uid: 1001);

/// Id of the persistent notification of the background message service (`backgroundSyncNotificationId`).
const _serviceId = 888;

Translations get _tr => LocaleSettings.instance.currentTranslations;

StorageProvider _storage() {
  final db = AppDatabase(NativeDatabase.memory());
  addTearDown(db.close);
  return StorageProvider(db, {}, {});
}

/// A store whose database refuses to write what a notification of the auto sync announces
/// ([recordLocalNoticePost]), as a busy or full database refuses a write: its error names what the write held.
Future<StorageProvider> _storageRefusingRecords() async {
  final db = AppDatabase(NativeDatabase.memory());
  addTearDown(db.close);
  for (final op in ['INSERT', 'UPDATE']) {
    await db.customStatement(
      'CREATE TRIGGER refuse_record_$op BEFORE $op ON settings '
      "WHEN NEW.name LIKE 'localNoticePosted.%' BEGIN SELECT RAISE(ABORT, 'refused'); END",
    );
  }
  return StorageProvider(db, {}, {});
}

/// Save the accounts [uids] on [storage] (1000 Alice, 1001 Bob), as a login does.
Future<void> _saveAccounts(StorageProvider storage, List<int> uids) async {
  for (final uid in uids) {
    final username = uid == 1000 ? 'Alice' : 'Bob';
    await storage.saveCookie(username: username, uid: uid, cookie: {'${cookiePrefix}_auth': 'synthetic'});
  }
}

/// Two new notices: no target, no direct reply, posted under the id of the slot.
const _several = NotificationAutoSyncInfoNotice(
  msg: 'm',
  notice: 2,
  personalMessage: 0,
  broadcastMessage: 0,
  timestamp: 1700000000,
);

/// A single new reply: offers the direct reply, under the id of its target with a tag.
NotificationAutoSyncInfoNotice _reply({int pid = 2}) => NotificationAutoSyncInfoNotice(
  msg: 'Bob 回复了您的帖子',
  notice: 1,
  personalMessage: 0,
  broadcastMessage: 0,
  timestamp: 1700000000,
  nid: 5,
  author: 'Bob',
  noticeType: 'post',
  fromIdType: 'post',
  threadTitle: 'T',
  tid: 1,
  pid: pid,
);

typedef _Shown = ({int id, String? title, String? body, NotificationDetails? details, String? payload});

/// The shade as Android keeps it: a notification is (id, tag). Records every post and cancel, in order.
final class _Plugin extends Fake implements FlutterLocalNotificationsPlugin {
  final shown = <_Shown>[];
  final shade = <(int, String?), _Shown>{};
  final cancelled = <(int, String?)>[];

  /// Every post and cancel in order: `show` with whether it offered an action, `cancel`.
  final log = <({String op, int id, String? tag, bool actions})>[];

  /// The shade can not be read (Linux).
  bool unreadable = false;
  int reads = 0;

  void reset() {
    shown.clear();
    shade.clear();
    cancelled.clear();
    log.clear();
    unreadable = false;
    reads = 0;
  }

  @override
  Future<void> show({
    required int id,
    String? title,
    String? body,
    NotificationDetails? notificationDetails,
    String? payload,
  }) async {
    final n = (id: id, title: title, body: body, details: notificationDetails, payload: payload);
    final tag = notificationDetails?.android?.tag;
    shown.add(n);
    shade[(id, tag)] = n;
    log.add((op: 'show', id: id, tag: tag, actions: notificationDetails?.android?.actions?.isNotEmpty ?? false));
  }

  @override
  Future<void> cancel({required int id, String? tag}) async {
    cancelled.add((id, tag));
    shade.remove((id, tag));
    log.add((op: 'cancel', id: id, tag: tag, actions: false));
  }

  @override
  Future<List<ActiveNotification>> getActiveNotifications() async {
    reads++;
    if (unreadable) {
      throw UnimplementedError('no shade');
    }
    return [
      for (final MapEntry(key: (id, tag), value: n) in shade.entries)
        ActiveNotification(
          id: id,
          tag: tag,
          channelId: n.details?.android?.channelId,
          groupKey: n.details?.android?.groupKey,
          title: n.title,
          body: n.body,
        ),
    ];
  }

  /// A notification of another kind, as its own code posts it: no tag.
  void postOther(int id, {String? groupKey}) => shade[(id, null)] = (
    id: id,
    title: 'other',
    body: null,
    details: NotificationDetails(android: AndroidNotificationDetails('other', 'other', groupKey: groupKey)),
    payload: null,
  );

  _Shown? summaryOf(int uid) => shade[(localNoticeGroupSummaryIdOf(uid), null)];

  bool has(int id, [String? tag]) => shade.containsKey((id, tag));
}

/// The plugin of the app ([flnp]) in the widget tests.
final _appPlugin = _Plugin();

final class _OfflineAdapter implements HttpClientAdapter {
  @override
  Future<ResponseBody> fetch(RequestOptions options, Stream<Uint8List>? requestStream, Future<void>? cancelFuture) =>
      throw DioException.connectionError(requestOptions: options, reason: 'offline');

  @override
  void close({bool force = false}) {}
}

/// Answers every request with [body], as the forum answers JSON: as text/html.
final class _HtmlJsonAdapter implements HttpClientAdapter {
  _HtmlJsonAdapter(this.body);

  final String body;

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async => ResponseBody.fromString(
    body,
    200,
    headers: {
      Headers.contentTypeHeader: ['text/html; charset=utf-8'],
    },
  );

  @override
  void close({bool force = false}) {}
}

final class _Auth extends Fake implements AuthenticationRepository {
  _Auth(this.currentUser);

  @override
  UserLoginInfo? currentUser;

  final _controller = StreamController<AuthStatus>.broadcast(sync: true);

  @override
  Stream<AuthStatus> get status => _controller.stream;

  @override
  AuthStatus? get latestStatus => null;

  @override
  int? get effectiveCurrentUid => currentUser?.uid;

  @override
  UserLoginInfo? get effectiveCurrentUser => currentUser;

  /// Another account in use, as a switch ends.
  void switchTo(UserLoginInfo user) {
    currentUser = user;
    _controller.add(AuthStatusAuthed(user));
  }

  Future<void> close() => _controller.close();
}

final class _NoBiometrics implements BiometricAuthenticator {
  @override
  Future<bool> authenticate(String reason) async => false;

  @override
  Future<bool> isAvailable() async => false;
}

const _hasher = PinHasher(iterations: 10, offUiIsolate: false);

/// The notification bloc of the page: its state is pushed by the test, its events recorded.
final class _Notifications extends Fake implements NotificationBloc {
  _Notifications(this._state);

  NotificationState _state;
  final _controller = StreamController<NotificationState>.broadcast(sync: true);
  final events = <NotificationEvent>[];

  @override
  NotificationState get state => _state;

  @override
  Stream<NotificationState> get stream => _controller.stream;

  @override
  bool get isClosed => false;

  void push(NotificationState next) {
    _state = next;
    _controller.add(next);
  }

  @override
  void add(NotificationEvent event) => events.add(event);

  @override
  Future<void> close() => _controller.close();
}

Future<void> _settle(WidgetTester tester, {int rounds = 6}) async {
  for (var i = 0; i < rounds; i++) {
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
    await tester.pump(const Duration(milliseconds: 50));
  }
}

/// Past the time the page must stay seen ([syncNoticeSeenFor]), then what it started settles.
Future<void> _pastSeenFor(WidgetTester tester) async {
  // The frames bringing the page in front, or taking it away, come first: the time starts with them.
  await _settle(tester, rounds: 2);
  await tester.pump(syncNoticeSeenFor + const Duration(milliseconds: 100));
  await _settle(tester);
}

NotificationState _listsOf(int uid) => NotificationState(
  status: NotificationStatus.success,
  ownerUid: uid,
  noticeList: [NoticeV2(id: 1, timestamp: 1700000000, data: 'notice of $uid')],
);

/// Every line the app's logger writes in this file ([buildRedactingTalker]), its console output included.
final _log = <String>[];

void main() {
  setUpAll(() async {
    talker = buildRedactingTalker(console: _log.add, writeLine: _log.add);
    await LocaleSettings.setLocale(AppLocale.zhCn);
    flnp = _appPlugin;
  });

  Future<_Shown> post(
    _Plugin plugin,
    StorageProvider storage,
    NotificationAutoSyncInfo info, {
    LocalNoticeAccount account = const LocalNoticeAccount(uid: 1000),
  }) async {
    await showLocalNotificationWith(
      plugin: plugin,
      translations: _tr,
      info: info,
      account: account,
      directReply: true,
      storage: storage,
      android: true,
    );
    return plugin.shown.lastWhere((e) => !(e.details?.android?.setAsGroupSummary ?? false));
  }

  Future<void> takeBack(
    _Plugin plugin,
    StorageProvider storage, {
    int uid = 1000,
    DateTime? readAt,
    bool resumed = true,
    bool android = true,
  }) => takeBackSyncNotifications(
    plugin: plugin,
    translations: _tr,
    uid: uid,
    readAt: readAt ?? DateTime.now(),
    resumed: () => resumed,
    storage: storage,
    android: android,
    sealedFor: Duration.zero,
  );

  group('taken back', () {
    test('the notification of the account in use (the shared id) goes with the summary of its group', () async {
      final plugin = _Plugin();
      final storage = _storage();
      // Two accounts saved: the record of the shared id says which one it announces.
      await _saveAccounts(storage, [1000, 1001]);
      await post(plugin, storage, _several);
      expect(plugin.has(localNoticeId), isTrue);
      expect(plugin.summaryOf(1000), isNotNull);

      await takeBack(plugin, storage);
      expect(plugin.cancelled, contains((localNoticeId, null)));
      expect(plugin.has(localNoticeId), isFalse);
      expect(plugin.summaryOf(1000), isNull, reason: 'its group holds nothing any more');
    });

    test('the shared id announcing another account stays', () async {
      final plugin = _Plugin();
      final storage = _storage();
      await _saveAccounts(storage, [1000, 1001]);
      await post(plugin, storage, _several, account: const LocalNoticeAccount(uid: 1001));

      await takeBack(plugin, storage);
      expect(plugin.cancelled, isNot(contains((localNoticeId, null))));
      expect(plugin.has(localNoticeId), isTrue);
      expect(plugin.summaryOf(1001), isNotNull);
    });

    test('every account announced: the account read loses its own notification, the others keep theirs', () async {
      final plugin = _Plugin();
      final storage = _storage();
      await _saveAccounts(storage, [1000, 1001]);
      await post(
        plugin,
        storage,
        _several,
        account: const LocalNoticeAccount(uid: 1000, username: 'Alice', named: true),
      );
      await post(plugin, storage, _several, account: const LocalNoticeAccount(uid: 1001, username: 'Bob', named: true));

      await takeBack(plugin, storage);
      expect(plugin.has(localNoticeIdOf(1000)), isFalse);
      expect(plugin.summaryOf(1000), isNull);
      expect(plugin.has(localNoticeIdOf(1001)), isTrue);
      expect(plugin.summaryOf(1001), isNotNull);
      expect(plugin.cancelled, isNot(contains((localNoticeIdOf(1001), null))));
    });

    test(
      'posted by an older version (nothing recorded): the shared id only when the account is the one saved',
      () async {
        final plugin = _Plugin();
        final storage = _storage();
        await _saveAccounts(storage, [1000, 1001]);
        await post(plugin, storage, _several);
        await post(
          plugin,
          storage,
          _several,
          account: const LocalNoticeAccount(uid: 1000, username: 'Alice', named: true),
        );
        await storage.deleteKey(StorageProvider.localNoticePostedKey(localNoticeId));
        await storage.deleteKey(StorageProvider.localNoticePostedKey(localNoticeIdOf(1000)));

        await takeBack(plugin, storage);
        expect(plugin.has(localNoticeId), isTrue, reason: 'it may announce the other account');
        expect(plugin.has(localNoticeIdOf(1000)), isFalse, reason: 'the id names its account');

        await storage.deleteCookieByUid(1001);
        await takeBack(plugin, storage);
        expect(plugin.has(localNoticeId), isFalse, reason: 'one account saved: it can only be about that one');
      },
    );

    test('the one offering the reply typed in it is closed first (posted again without the reply), then taken '
        'back', () async {
      final plugin = _Plugin();
      final storage = _storage();
      final n = await post(plugin, storage, _reply());
      final tag = n.details!.android!.tag!;
      expect(n.details!.android!.actions, isNotEmpty, reason: 'it offers the reply');
      final posted = plugin.log.length;

      await takeBack(plugin, storage);
      final ops = [
        for (final e in plugin.log.skip(posted))
          if (e.id == n.id && e.tag == tag) (e.op, e.actions),
      ];
      expect(ops, [('show', false), ('cancel', false)], reason: 'never cancelled while its reply is still open');
      expect(plugin.has(n.id, tag), isFalse);
      expect(plugin.summaryOf(1000), isNull);
    });

    test('Windows, iOS, macOS, Linux: taken back by its id, the shade is not needed', () async {
      final plugin = _Plugin()..unreadable = true;
      final storage = _storage();
      await post(plugin, storage, _several);
      plugin.reads = 0;

      await takeBack(plugin, storage, android: false);
      expect(plugin.cancelled, contains((localNoticeId, null)));
      expect(plugin.reads, 0);
    });

    test('a shade that can not be read: the notifications by id still go, nothing throws', () async {
      final plugin = _Plugin();
      final storage = _storage();
      await post(plugin, storage, _several);
      plugin.unreadable = true;

      await takeBack(plugin, storage);
      expect(plugin.cancelled, contains((localNoticeId, null)));
    });

    test('a record of the own notification that can not be read: taken back as one an older version posted', () async {
      final plugin = _Plugin();
      final storage = _storage();
      await _saveAccounts(storage, [1000, 1001]);
      for (final record in ['garbage', '{"u":1000,"at":0}']) {
        await post(
          plugin,
          storage,
          _several,
          account: const LocalNoticeAccount(uid: 1000, username: 'Alice', named: true),
        );
        await storage.saveString(StorageProvider.localNoticePostedKey(localNoticeIdOf(1000)), record);

        await takeBack(plugin, storage);
        expect(plugin.has(localNoticeIdOf(1000)), isFalse, reason: record);
      }
    });
  });

  group('left alone', () {
    test('what a sync posted after the read (the app or the background message service)', () async {
      final plugin = _Plugin();
      final storage = _storage();
      final read = DateTime.now().subtract(const Duration(minutes: 1));
      await post(plugin, storage, _several);
      final n = await post(plugin, storage, _reply(), account: const LocalNoticeAccount(uid: 1000, named: true));
      final tag = n.details!.android!.tag!;
      final posted = plugin.log.length;

      await takeBack(plugin, storage, readAt: read);
      expect(plugin.has(localNoticeId), isTrue);
      expect(plugin.has(n.id, tag), isTrue);
      expect(plugin.log.skip(posted).where((e) => e.op == 'cancel' && e.id != localNoticeIdOf(1000)), isEmpty);
      expect(plugin.log.skip(posted).where((e) => e.op == 'show' && !isLocalNoticeGroupSummaryId(e.id)), isEmpty);
    });

    test('the own notification of the account read, posted after the read', () async {
      final plugin = _Plugin();
      final storage = _storage();
      await _saveAccounts(storage, [1000, 1001]);
      final read = DateTime.now().subtract(const Duration(minutes: 1));
      await post(
        plugin,
        storage,
        _several,
        account: const LocalNoticeAccount(uid: 1000, username: 'Alice', named: true),
      );

      await takeBack(plugin, storage, readAt: read);
      expect(plugin.has(localNoticeIdOf(1000)), isTrue);
      expect(plugin.cancelled, isNot(contains((localNoticeIdOf(1000), null))));
    });

    test('the one offering the reply of another account', () async {
      final plugin = _Plugin();
      final storage = _storage();
      final n = await post(plugin, storage, _reply(), account: const LocalNoticeAccount(uid: 1001));
      final tag = n.details!.android!.tag!;
      final posted = plugin.log.length;

      await takeBack(plugin, storage);
      expect(plugin.has(n.id, tag), isTrue);
      expect(plugin.log.skip(posted).where((e) => e.id == n.id), isEmpty);
    });

    test('followed threads, watched forums, the outcome of a reply and the service', () async {
      final plugin = _Plugin();
      final storage = _storage();
      await post(plugin, storage, _several);
      const request = DirectReplyRequest(
        uid: 1000,
        target: LocalNoticeTarget(nid: 5, tid: 1, pid: 2),
        message: '好的',
      );
      await showDirectReplyOutcome(
        plugin: plugin,
        translations: _tr,
        request: request,
        outcome: const DirectReplyNotSent('x'),
        android: true,
      );
      final others = [
        followedThreadNoticeId(7),
        forumWatchForumNoticeId(3),
        forumWatchKeywordNoticeId(1000),
        _serviceId,
      ]..forEach(plugin.postOther);

      await takeBack(plugin, storage);
      expect(plugin.has(localNoticeId), isFalse);
      for (final id in [...others, request.resultNoticeId]) {
        expect(plugin.has(id), isTrue, reason: '$id');
        expect(plugin.cancelled.where((e) => e.$1 == id), isEmpty, reason: '$id');
      }
      expect(plugin.summaryOf(1000), isNotNull, reason: 'the outcome of the reply is still in the group');
    });

    test('nothing while the app is not resumed', () async {
      final plugin = _Plugin();
      final storage = _storage();
      await post(plugin, storage, _several);
      await post(plugin, storage, _reply());
      final posted = plugin.log.length;

      await takeBack(plugin, storage, resumed: false);
      expect(plugin.log.skip(posted), isEmpty);
    });

    test('nothing more once the app left the front while it ran', () async {
      final plugin = _Plugin();
      final storage = _storage();
      await post(plugin, storage, _several);
      final n = await post(plugin, storage, _reply());
      final posted = plugin.log.length;

      var asked = 0;
      await takeBackSyncNotifications(
        plugin: plugin,
        translations: _tr,
        uid: 1000,
        readAt: DateTime.now(),
        // In front when it starts, gone right after.
        resumed: () => asked++ == 0,
        storage: storage,
        android: true,
        sealedFor: Duration.zero,
      );
      expect(plugin.log.skip(posted).where((e) => !isLocalNoticeGroupSummaryId(e.id)), isEmpty);
      expect(plugin.has(n.id, n.details!.android!.tag), isTrue);
      expect(asked, greaterThan(2), reason: 'asked again before each one');
    });
  });

  group('the record of a post', () {
    test('refused by the database: posted all the same; the warning names neither the account nor the id', () async {
      _log.clear();
      talker.cleanHistory();
      final plugin = _Plugin();
      final storage = await _storageRefusingRecords();

      await post(
        plugin,
        storage,
        _several,
        account: const LocalNoticeAccount(uid: 1000, username: 'Alice', named: true),
      );
      await post(plugin, storage, _several);
      expect(plugin.has(localNoticeIdOf(1000)), isTrue);
      expect(plugin.has(localNoticeId), isTrue);
      expect(await storage.getString(StorageProvider.localNoticePostedKey(localNoticeId)), isNull, reason: 'refused');

      final log = _log.join('\n');
      expect(log, contains('not recorded'));
      expect(log, isNot(contains('1000')), reason: 'the account');
      expect(log, isNot(contains('${localNoticeIdOf(1000)}')), reason: 'the id of its own notification');
      final warnings = [
        for (final e in talker.history)
          if (e.logLevel == LogLevel.warning) e.message ?? '',
      ];
      expect(warnings.where((e) => e.contains('not recorded')), hasLength(2));
      expect(warnings, contains(contains('own notification')));
      expect(warnings, contains(contains('shared notification')));
    });

    test('none kept (posted by an older version): taken back, and no log line names the record or its id', () async {
      final plugin = _Plugin();
      final storage = _storage();
      await _saveAccounts(storage, [1000, 1001]);
      await post(
        plugin,
        storage,
        _several,
        account: const LocalNoticeAccount(uid: 1000, username: 'Alice', named: true),
      );
      await storage.deleteKey(StorageProvider.localNoticePostedKey(localNoticeIdOf(1000)));
      _log.clear();

      await takeBack(plugin, storage);
      expect(plugin.has(localNoticeIdOf(1000)), isFalse);
      final log = _log.join('\n');
      expect(log, isNot(contains('localNoticePosted')), reason: log);
      expect(log, isNot(contains('${localNoticeIdOf(1000)}')), reason: log);
    });

    test('removing an account removes the record of its own notification; the shared one stays', () async {
      final plugin = _Plugin();
      final storage = _storage();
      await _saveAccounts(storage, [1000, 1001]);
      await post(plugin, storage, _several, account: const LocalNoticeAccount(uid: 1001, username: 'Bob', named: true));
      await post(plugin, storage, _several, account: const LocalNoticeAccount(uid: 1001));
      final own = StorageProvider.localNoticePostedKey(localNoticeIdOf(1001));
      expect(await storage.getString(own), isNotNull);

      await storage.deleteCookieByUid(1001);
      expect(await storage.getString(own), isNull);
      expect(await storage.getString(StorageProvider.localNoticePostedKey(localNoticeId)), isNotNull);
    });
  });

  group('in the app', () {
    late SystemNotificationGate savedGate;

    setUp(() {
      savedGate = systemNotificationGate;
      _appPlugin.reset();
    });

    tearDown(() => systemNotificationGate = savedGate);

    testWidgets('only while the auto sync posts notifications and the app is resumed', (tester) async {
      final storage = _storage();
      getIt.registerSingleton<StorageProvider>(storage);
      addTearDown(getIt.reset);
      await tester.runAsync(() => post(_appPlugin, storage, _several));
      final posted = _appPlugin.log.length;

      systemNotificationGate = SystemNotificationGate(platform: NoticePlatform.linux, enabled: () => false);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.runAsync(() => takeBackSyncNotificationsInApp(1000, readAt: DateTime.now()));
      expect(_appPlugin.log.skip(posted), isEmpty, reason: 'turned off');

      systemNotificationGate = SystemNotificationGate(platform: NoticePlatform.android);
      [
        AppLifecycleState.inactive,
        AppLifecycleState.hidden,
        AppLifecycleState.paused,
      ].forEach(tester.binding.handleAppLifecycleStateChanged);
      await tester.runAsync(() => takeBackSyncNotificationsInApp(1000, readAt: DateTime.now()));
      expect(_appPlugin.log.skip(posted), isEmpty, reason: 'in the background');

      [
        AppLifecycleState.hidden,
        AppLifecycleState.inactive,
        AppLifecycleState.resumed,
      ].forEach(tester.binding.handleAppLifecycleStateChanged);
      await tester.runAsync(() => takeBackSyncNotificationsInApp(1000, readAt: DateTime.now()));
      expect(_appPlugin.cancelled, contains((localNoticeId, null)));
    });
  });

  group('the notice page', () {
    late AppDatabase db;
    late StorageProvider storage;
    late SettingsRepository settings;
    late SettingsBloc settingsBloc;
    late UserBlockRepository blocks;
    late _Auth auth;
    late NotificationInfoRepository info;
    late NotificationStateCubit counts;
    late SystemNotificationGate savedGate;

    setUp(() async {
      savedGate = systemNotificationGate;
      systemNotificationGate = SystemNotificationGate(platform: NoticePlatform.android);
      _appPlugin.reset();
      db = AppDatabase(NativeDatabase.memory());
      storage = StorageProvider(db, {}, {});
      settings = SettingsRepository(storage);
      getIt
        ..registerSingleton<StorageProvider>(storage)
        ..registerSingleton<SettingsRepository>(settings)
        ..registerSingleton<NetErrorSaver>(NetErrorSaver())
        ..registerSingleton<CookieProvider>(CookieProvider.buildEmpty())
        ..registerFactory<CookieProvider>(CookieProvider.buildEmpty, instanceName: ServiceKeys.empty)
        ..registerSingleton<NetClientProvider>(
          NetClientProvider.buildNoCookie(dio: Dio()..httpClientAdapter = _OfflineAdapter()),
        )
        ..registerSingleton<ImageCacheProvider>(
          ImageCacheProvider(NetClientProvider.buildNoCookie(dio: Dio()..httpClientAdapter = _OfflineAdapter())),
        );
      await settings.init();
      settingsBloc = SettingsBloc(settingsRepository: settings, fragmentsRepository: FragmentsRepository());
      blocks = UserBlockRepository(storage);
      auth = _Auth(_alice);
      info = NotificationInfoRepository();
      counts = NotificationStateCubit(info);
    });

    tearDown(() async {
      systemNotificationGate = savedGate;
      TsdmAppApi.appRequired.value = 0;
      await info.dispose();
      await counts.close();
      await settingsBloc.close();
      await blocks.dispose();
      await auth.close();
      await getIt.get<ImageCacheProvider>().dispose();
      await getIt.reset();
      await settings.dispose();
      await db.close();
    });

    /// The notice page of Alice under [tabSelected] (the home shell turns the ticker of a tab off while another one
    /// is selected), a page to push above it, and its lists loading; [builder] wraps the app as the app's gates do.
    Future<(GoRouter, _Notifications)> open(
      WidgetTester tester, {
      ValueNotifier<bool>? tabSelected,
      TransitionBuilder? builder,
    }) async {
      tester.view
        ..physicalSize = const Size(390, 844)
        ..devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final notifications = _Notifications(const NotificationState(status: NotificationStatus.loading));
      final blockCubit = UserBlockCubit(
        repository: blocks,
        currentUid: () => auth.currentUser?.uid,
        authStatus: auth.status,
        retryDelays: const [],
      );
      final auto = AutoNotificationCubit(
        authenticationRepository: auth,
        notificationRepository: NotificationRepository(storageProvider: storage),
        storageProvider: storage,
      );
      final accounts = CurrentAccountCubit(
        currentUser: () => auth.currentUser,
        authStatus: auth.status,
        accounts: const Stream.empty(),
      );
      addTearDown(() async {
        await blockCubit.close();
        await auto.close();
        await accounts.close();
        await notifications.close();
      });
      final selected = tabSelected ?? ValueNotifier(true);
      final router = GoRouter(
        routes: [
          GoRoute(
            path: '/',
            builder: (_, _) => ValueListenableBuilder(
              valueListenable: selected,
              builder: (_, on, child) => TickerMode(enabled: on, child: child!),
              child: NotificationPage(asTab: tabSelected != null),
            ),
          ),
          GoRoute(
            path: ScreenPaths.threadV1,
            name: ScreenPaths.threadV1,
            builder: (_, _) => const Scaffold(body: Text('thread')),
          ),
        ],
      );
      addTearDown(router.dispose);
      await tester.pumpWidget(
        TranslationProvider(
          child: MultiRepositoryProvider(
            providers: [
              RepositoryProvider<AuthenticationRepository>.value(value: auth),
              RepositoryProvider<NotificationInfoRepository>.value(value: info),
            ],
            child: MultiBlocProvider(
              providers: [
                BlocProvider<SettingsBloc>.value(value: settingsBloc),
                BlocProvider<UserBlockCubit>.value(value: blockCubit),
                BlocProvider<NotificationBloc>.value(value: notifications),
                BlocProvider<NotificationStateCubit>.value(value: counts),
                BlocProvider<AutoNotificationCubit>.value(value: auto),
                BlocProvider<CurrentAccountCubit>.value(value: accounts),
              ],
              // The app's messenger: the page tells through it.
              child: MaterialApp.router(routerConfig: router, builder: builder, scaffoldMessengerKey: snackbarKey),
            ),
          ),
        ),
      );
      await _settle(tester);
      return (router, notifications);
    }

    /// A result of the auto sync about Alice, posted now.
    Future<void> postNow(WidgetTester tester) async {
      await tester.runAsync(() => post(_appPlugin, storage, _several));
      expect(_appPlugin.has(localNoticeId), isTrue);
    }

    int takenBack() => _appPlugin.cancelled.where((e) => e == (localNoticeId, null)).length;

    void toBackground(WidgetTester tester) => [
      AppLifecycleState.inactive,
      AppLifecycleState.hidden,
      AppLifecycleState.paused,
    ].forEach(tester.binding.handleAppLifecycleStateChanged);

    void toFront(WidgetTester tester) => [
      AppLifecycleState.hidden,
      AppLifecycleState.inactive,
      AppLifecycleState.resumed,
    ].forEach(tester.binding.handleAppLifecycleStateChanged);

    testWidgets('seen for the account: its notification goes; not before its lists are in, nor in the background', (
      tester,
    ) async {
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await postNow(tester);
      final (_, notifications) = await open(tester);
      await _pastSeenFor(tester);
      expect(takenBack(), 0, reason: 'its lists are not in yet');

      toBackground(tester);
      notifications.push(_listsOf(1000));
      await _pastSeenFor(tester);
      expect(takenBack(), 0, reason: 'the app is in the background');

      toFront(tester);
      await _pastSeenFor(tester);
      expect(takenBack(), 1);
      expect(_appPlugin.has(localNoticeId), isFalse);

      // What comes while the page stays in front stays until it is seen again.
      await postNow(tester);
      await _pastSeenFor(tester);
      expect(takenBack(), 1);
      toBackground(tester);
      await _pastSeenFor(tester);
      expect(takenBack(), 1);
      toFront(tester);
      await _pastSeenFor(tester);
      expect(takenBack(), 2, reason: 'back from the background');
    });

    testWidgets('back in front for a moment: taken back once it stayed, not before, and once', (tester) async {
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      final (_, notifications) = await open(tester);
      notifications.push(_listsOf(1000));
      await _pastSeenFor(tester);
      toBackground(tester);
      await _settle(tester);
      await postNow(tester);

      toFront(tester);
      // The frame showing it again, then most of the time it must stay.
      await tester.pump();
      await tester.pump(syncNoticeSeenFor - const Duration(milliseconds: 300));
      await _settle(tester, rounds: 2);
      expect(takenBack(), 0, reason: 'not before it stayed in front');

      await _pastSeenFor(tester);
      expect(takenBack(), 1);
      await _pastSeenFor(tester);
      expect(takenBack(), 1, reason: 'once');
    });

    testWidgets('a resume whose tap pushes another page shows it for a few frames only: nothing taken back', (
      tester,
    ) async {
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      final (router, notifications) = await open(tester);
      notifications.push(_listsOf(1000));
      await _pastSeenFor(tester);

      // The page pushed in the frame of the resume, as a tap on a notification of a followed thread does.
      toBackground(tester);
      await _settle(tester);
      await postNow(tester);
      toFront(tester);
      unawaited(router.pushNamed(ScreenPaths.threadV1));
      await _settle(tester, rounds: 12);
      await _pastSeenFor(tester);
      expect(takenBack(), 0);
      expect(_appPlugin.has(localNoticeId), isTrue);

      // Back to it, and it stays: what was posted before goes.
      router.pop();
      await _settle(tester, rounds: 12);
      await _pastSeenFor(tester);
      expect(takenBack(), 1);

      // The page pushed two frames after the resume.
      toBackground(tester);
      await _settle(tester);
      await postNow(tester);
      toFront(tester);
      await tester.pump();
      await tester.pump();
      unawaited(router.pushNamed(ScreenPaths.threadV1));
      await _settle(tester, rounds: 12);
      await _pastSeenFor(tester);
      expect(takenBack(), 1);
      expect(_appPlugin.has(localNoticeId), isTrue);
    });

    testWidgets('the lists of another account: nothing taken back', (tester) async {
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await postNow(tester);
      final (_, notifications) = await open(tester);
      notifications.push(_listsOf(1001));
      await _pastSeenFor(tester);
      expect(takenBack(), 0);
    });

    testWidgets('switched to another account while the page stays in front: what was posted for it goes', (
      tester,
    ) async {
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      final (_, notifications) = await open(tester);
      notifications.push(_listsOf(1000));
      await _pastSeenFor(tester);
      // Every account announced: the notification of Bob under his own id.
      await tester.runAsync(
        () => post(
          _appPlugin,
          storage,
          _several,
          account: const LocalNoticeAccount(uid: 1001, username: 'Bob', named: true),
        ),
      );
      expect(_appPlugin.has(localNoticeIdOf(1001)), isTrue);

      // The account in use and its lists change before a single frame: the page stays seen throughout.
      auth.switchTo(_bob);
      notifications.push(_listsOf(1001));
      await _pastSeenFor(tester);
      expect(_appPlugin.cancelled.where((e) => e == (localNoticeIdOf(1001), null)), hasLength(1));
      expect(_appPlugin.has(localNoticeIdOf(1001)), isFalse);
    });

    testWidgets("private messages off: the forum's words belong to the account they were asked for", (tester) async {
      Future<void> answer(String body) async {
        await getIt.unregister<NetClientProvider>();
        getIt.registerSingleton<NetClientProvider>(
          NetClientProvider.buildNoCookie(dio: Dio()..httpClientAdapter = _HtmlJsonAdapter(body)),
        );
      }

      Future<void> showPersonalMessages() async {
        await tester.tap(find.text('私人消息').first);
        await _settle(tester);
      }

      const closed = '{"ok":0,"error":"message","message":"抱歉，私信功能尚未开启","login":0}';
      const listed = '{"ok":1,"login":1,"list":[]}';
      await answer(listed);
      final (_, notifications) = await open(tester);
      notifications.push(_listsOf(1000));
      await _settle(tester);
      await showPersonalMessages();
      expect(find.text('还没有私人消息'), findsOneWidget);

      // Bob's private messages are off: asked again for him (the old page had asked once, for Alice).
      await answer(closed);
      auth.switchTo(_bob);
      notifications.push(_listsOf(1001));
      await _settle(tester);
      await showPersonalMessages();
      expect(find.text('抱歉，私信功能尚未开启'), findsOneWidget);

      // Back to Alice: Bob's answer goes (the old page kept showing it).
      await answer(listed);
      auth.switchTo(_alice);
      notifications.push(_listsOf(1000));
      await _settle(tester);
      await showPersonalMessages();
      expect(find.text('抱歉，私信功能尚未开启'), findsNothing);
      expect(find.text('还没有私人消息'), findsOneWidget);
    });

    testWidgets('under the app lock: nothing taken back; once unlocked, taken back once', (tester) async {
      final pin = await tester.runAsync(() => _hasher.hash('1234'));
      final lock = AppLockCubit(
        config: AppLockConfig(method: AppLockMethod.pin, pin: pin),
        store: AppLockStore.memory(),
        biometrics: _NoBiometrics(),
        hasher: _hasher,
      );
      addTearDown(lock.close);
      getIt.registerSingleton<AppLockCubit>(lock);
      await tester.runAsync(() => lock.unlockWithPin('1234'));
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      // As the app wraps its navigator.
      final (_, notifications) = await open(
        tester,
        builder: (_, child) => AppLockGate(cubit: lock, child: child!),
      );
      notifications.push(_listsOf(1000));
      await _pastSeenFor(tester);

      toBackground(tester);
      await _settle(tester);
      await postNow(tester);
      lock.lock();
      toFront(tester);
      await _pastSeenFor(tester);
      expect(lock.state.covering, isTrue);
      expect(takenBack(), 0, reason: 'nobody read it under the lock');
      expect(_appPlugin.has(localNoticeId), isTrue);

      await tester.runAsync(() => lock.unlockWithPin('1234'));
      await tester.pump();
      expect(lock.state.covering, isFalse);
      await _pastSeenFor(tester);
      expect(takenBack(), 1);
      await _pastSeenFor(tester);
      expect(takenBack(), 1, reason: 'once');
    });

    testWidgets('under the screen of a required update: nothing taken back; once it is gone, taken back', (
      tester,
    ) async {
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      final (_, notifications) = await open(tester, builder: (_, child) => ForcedUpdateGate(child: child!));
      notifications.push(_listsOf(1000));
      await _pastSeenFor(tester);

      toBackground(tester);
      await _settle(tester);
      await postNow(tester);
      TsdmAppApi.appRequired.value = runningBuildNumber + 1;
      toFront(tester);
      await _pastSeenFor(tester);
      expect(takenBack(), 0, reason: 'only the way to update is shown');
      expect(_appPlugin.has(localNoticeId), isTrue);

      TsdmAppApi.appRequired.value = 0;
      await _pastSeenFor(tester);
      expect(takenBack(), 1);
    });

    testWidgets('under another page, or in a tab not selected: taken back once it is in front again', (tester) async {
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      final selected = ValueNotifier(false);
      addTearDown(selected.dispose);
      await postNow(tester);
      final (router, notifications) = await open(tester, tabSelected: selected);
      notifications.push(_listsOf(1000));
      await _pastSeenFor(tester);
      expect(takenBack(), 0, reason: 'another tab is selected');

      selected.value = true;
      await _pastSeenFor(tester);
      expect(takenBack(), 1);

      unawaited(router.pushNamed(ScreenPaths.threadV1));
      await _settle(tester, rounds: 12);
      await postNow(tester);
      await _pastSeenFor(tester);
      expect(takenBack(), 1, reason: 'a page is above it');

      router.pop();
      await _settle(tester, rounds: 12);
      await _pastSeenFor(tester);
      expect(takenBack(), 2);
    });

    testWidgets('mark all read: what was posted before it goes once the marks are written; what came after stays', (
      tester,
    ) async {
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      final (_, notifications) = await open(tester);
      notifications.push(_listsOf(1000));
      await _pastSeenFor(tester);
      await postNow(tester);

      Future<Completer<bool>> markAllRead() async {
        notifications.events.clear();
        await tester.tap(find.byKey(const ValueKey('notice-mark-all-read')));
        await _settle(tester, rounds: 2);
        return notifications.events.whereType<NotificationMarkAllReadRequested>().single.done!;
      }

      final failed = await markAllRead();
      failed.complete(false);
      await _settle(tester);
      expect(takenBack(), 0, reason: 'nothing was written');

      final written = await markAllRead();
      expect(takenBack(), 0, reason: 'not before the marks are written');
      written.complete(true);
      await _settle(tester);
      expect(takenBack(), 1);

      final late = await markAllRead();
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 5)));
      await postNow(tester);
      late.complete(true);
      await _settle(tester);
      expect(takenBack(), 1, reason: 'posted after the button was pressed');
      expect(_appPlugin.has(localNoticeId), isTrue);
    });

    testWidgets("the menu's mark all of a kind read: told once written or failed, taken back once written", (
      tester,
    ) async {
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      final (_, notifications) = await open(tester);
      notifications.push(_listsOf(1000));
      await _pastSeenFor(tester);
      await postNow(tester);

      Future<Completer<bool>> markPersonalMessagesRead() async {
        notifications.events.clear();
        // The menu of the app bar, not one of a card's.
        await tester.tap(
          find.descendant(of: find.byType(AppBar), matching: find.byWidgetPredicate((w) => w is PopupMenuButton)),
        );
        await _settle(tester);
        await tester.tap(find.text('标记所有私人消息为已读'));
        await _settle(tester, rounds: 2);
        final event = notifications.events.whereType<NotificationMarkTypeReadRequested>().single;
        expect(event.markType, NotificationType.personalMessage);
        // The old menu sent no completer: nothing was told, nothing taken back.
        return event.done!;
      }

      final failed = await markPersonalMessagesRead();
      failed.complete(false);
      await _settle(tester);
      expect(takenBack(), 0, reason: 'nothing was written');
      expect(find.text('标记已读失败，请稍后再试'), findsOneWidget);
      snackbarKey.currentState!.removeCurrentSnackBar();
      await _settle(tester);

      final written = await markPersonalMessagesRead();
      expect(takenBack(), 0, reason: 'not before the marks are written');
      written.complete(true);
      await _settle(tester);
      expect(takenBack(), 1);
      expect(find.text('已全部标为已读'), findsOneWidget);
    });
  });
}
