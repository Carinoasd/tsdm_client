import 'dart:async';
import 'dart:io';

import 'package:dio/dio.dart';
import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:talker_flutter/talker_flutter.dart';
import 'package:tsdm_client/constants/url.dart';
import 'package:tsdm_client/features/authentication/repository/authentication_repository.dart';
import 'package:tsdm_client/features/checkin/bloc/auto_checkin_bloc.dart';
import 'package:tsdm_client/features/checkin/bloc/checkin_bloc.dart';
import 'package:tsdm_client/features/checkin/models/models.dart';
import 'package:tsdm_client/features/checkin/repository/auto_checkin_repository.dart';
import 'package:tsdm_client/features/checkin/repository/checkin_repository.dart';
import 'package:tsdm_client/features/checkin/utils/auto_checkin_summary.dart';
import 'package:tsdm_client/features/checkin/view/auto_checkin_page.dart';
import 'package:tsdm_client/features/checkin/widgets/checkin_day_watcher.dart';
import 'package:tsdm_client/features/multi_user/view/manage_account_page.dart';
import 'package:tsdm_client/features/notification/bloc/notification_sync_all_cubit.dart';
import 'package:tsdm_client/features/notification/repository/notification_info_repository.dart';
import 'package:tsdm_client/features/notification/repository/notification_repository.dart';
import 'package:tsdm_client/features/notification/repository/notification_sync_all_repository.dart';
import 'package:tsdm_client/features/settings/repositories/settings_repository.dart';
import 'package:tsdm_client/features/tsdmapp/tsdmapp_api.dart';
import 'package:tsdm_client/i18n/strings.g.dart';
import 'package:tsdm_client/instance.dart';
import 'package:tsdm_client/routes/screen_paths.dart';
import 'package:tsdm_client/shared/models/models.dart';
import 'package:tsdm_client/shared/providers/cookie_provider/cookie_provider.dart';
import 'package:tsdm_client/shared/providers/image_cache_provider/image_cache_provider.dart';
import 'package:tsdm_client/shared/providers/net_client_provider/net_client_provider.dart';
import 'package:tsdm_client/shared/providers/net_client_provider/net_error_saver.dart';
import 'package:tsdm_client/shared/providers/providers.dart';
import 'package:tsdm_client/shared/providers/storage_provider/models/database/database.dart';
import 'package:tsdm_client/shared/providers/storage_provider/storage_provider.dart';

/// An account the automatic check-in failed for (429, offline) stayed unchecked for the day: the manage accounts page
/// and the details page told the reason with no way to try again, and the rate-limit text said to wait for the next
/// app start. With the automatic check-in switched off there was no way to check in all saved accounts at once.
///
/// The action "check in the remaining accounts" starts the same run again, on the details page after a run with real
/// failures and in the app bar of the manage accounts page. The bloc skips the accounts checked in today, and drops a
/// start while a run is going: handlers run concurrently, and a second start reset the progress of the first and
/// checked its accounts in twice. The run keeps the pace of the repository: one account at a time, waits after a 429.
const _alice = UserLoginInfo(username: 'Alice', uid: 1000);
const _bob = UserLoginInfo(username: 'Bob', uid: 1001);
const _carol = UserLoginInfo(username: 'Carol', uid: 1002);

const _signPage =
    '<html><body><div id="um"><a href="home.php?mod=space&amp;uid=1000">Alice</a></div> '
    '<form id="qiandao" method="post"><input type="hidden" name="formhash" value="XXXXXXXX" /></form></body></html>';
const _successXml =
    '<?xml version="1.0" encoding="utf-8"?>\n<root><![CDATA[<div class="c">恭喜你签到成功!获得随机奖励 天使币 10 .</div> '
    '<script type="text/javascript" reload="1">hideWindow("qwindow");</script>]]></root>';

const _actionLabel = 'Check in accounts not checked in today';

/// The forum as the check-in meets it: the sign page, then the post that checks in.
///
/// Every request is recorded with the account it was sent for. An account in [rateLimited] is answered 429 as many
/// times as its count says before it gets through.
final class _Forum {
  _Forum({Map<int, int>? rateLimited, this.delay = Duration.zero}) : rateLimited = rateLimited ?? {};

  final Map<int, int> rateLimited;

  /// Time each answer takes.
  final Duration delay;

  /// While set, every answer waits for it: the test holds a run in the middle, for as long as it needs.
  Completer<void>? hold;

  final requests = <({int uid, String method, DateTime at})>[];

  /// The accounts the forum checked in, in order.
  List<int> get checkedIn => [
    for (final r in requests)
      if (r.method == 'POST') r.uid,
  ];

  List<({int uid, String method, DateTime at})> of(int uid) => requests.where((r) => r.uid == uid).toList();
}

/// The client of one account: each account gets its own client from the repository's factory.
final class _ForumAdapter implements HttpClientAdapter {
  _ForumAdapter(this.forum, this.uid);

  final _Forum forum;
  final int uid;

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    forum.requests.add((uid: uid, method: options.method, at: DateTime.now()));
    if (forum.delay > Duration.zero) {
      await Future<void>.delayed(forum.delay);
    }
    if (forum.hold case final hold?) {
      await hold.future;
    }
    final limited = forum.rateLimited[uid] ?? 0;
    if (limited > 0) {
      forum.rateLimited[uid] = limited - 1;
    }
    final (status, body) = limited > 0
        ? (429, 'Too Many Requests')
        : (200, options.method == 'POST' ? _successXml : _signPage);
    return ResponseBody.fromString(
      body,
      status,
      headers: {
        Headers.contentTypeHeader: ['text/html; charset=utf-8'],
      },
    );
  }

  @override
  void close({bool force = false}) {}
}

/// Never answers: avatars are not loaded in these tests.
final class _OfflineAdapter implements HttpClientAdapter {
  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async => throw DioException.connectionError(requestOptions: options, reason: 'offline');

  @override
  void close({bool force = false}) {}
}

/// Counts the starts added to the auto check-in.
final class _StartLog extends BlocObserver {
  int starts = 0;

  @override
  void onEvent(Bloc<dynamic, dynamic> bloc, Object? event) {
    super.onEvent(bloc, event);
    if (event is AutoCheckinStartRequested) {
      starts++;
    }
  }
}

/// Storage whose read of the saved accounts fails [failures] times, as with the database busy past its timeout.
final class _FlakyStorage extends StorageProvider {
  _FlakyStorage(AppDatabase db) : super(db, {}, {});

  int failures = 1;

  @override
  Future<List<(UserLoginInfo, DateTime?)>> getAllUsersWithTime() async {
    if (failures > 0) {
      failures--;
      throw StateError('database is locked');
    }
    return super.getAllUsersWithTime();
  }
}

Future<AutoCheckinStateFinished> _finished(AutoCheckinBloc bloc) async =>
    await bloc.stream.firstWhere((s) => s is AutoCheckinStateFinished).timeout(const Duration(seconds: 20))
        as AutoCheckinStateFinished;

/// Waits for a run of [bloc] to ask the forum about an account: the current state if it does already.
Future<void> _asking(AutoCheckinBloc bloc) async {
  bool asking(AutoCheckinState s) => s is AutoCheckinStateLoading && s.info.running.isNotEmpty;
  if (!asking(bloc.state)) {
    await bloc.stream.firstWhere(asking).timeout(const Duration(seconds: 20));
  }
}

/// The instant at which the forum's clock (UTC+8, the day check-ins count in) reads [hour]:[minute]:[second] on the
/// forum's day of [day] (now when omitted), whatever the zone of the machine running the tests; in the local zone, as
/// the app's clock gives it (`HourTicker` counts the full hours in it).
DateTime _forumAt(int hour, [int minute = 0, int second = 0, DateTime? day]) {
  final forum = (day ?? DateTime.now()).toUtc().add(const Duration(hours: 8));
  return DateTime.utc(
    forum.year,
    forum.month,
    forum.day,
    hour,
    minute,
    second,
  ).subtract(const Duration(hours: 8)).toLocal();
}

/// The forum's today at noon: check-in is open, and the day is the one the test writes its check-in times on.
DateTime _noon() => _forumAt(12);

/// Shows a state the test emitted itself: the first pump delivers it to the page, the second draws the frame it asked
/// for (a pump with no frame scheduled only runs the pending microtasks).
Future<void> _show(WidgetTester tester) async {
  await tester.pump();
  await tester.pump();
}

void main() {
  // These tests script the web pages of a forum without the app API (tsdmapp plugin).
  setUp(TsdmAppApi.markUnavailable);

  late AppDatabase db;
  late StorageProvider storage;
  late SettingsRepository settings;

  setUpAll(() async {
    talker = TalkerFlutter.init(settings: TalkerSettings(enabled: false));
    await LocaleSettings.setLocale(AppLocale.en);
  });

  setUp(() async {
    db = AppDatabase(NativeDatabase.memory());
    storage = StorageProvider(db, {}, {});
    settings = SettingsRepository(storage);
    getIt
      ..registerSingleton<StorageProvider>(storage)
      ..registerSingleton<SettingsRepository>(settings)
      ..registerSingleton<NetErrorSaver>(NetErrorSaver())
      ..registerFactory<CookieProvider>(CookieProvider.buildEmpty, instanceName: ServiceKeys.empty);
    await settings.init();
    for (final u in [_alice, _bob]) {
      await storage.saveCookie(
        username: u.username!,
        uid: u.uid!,
        cookie: {'.domains': '{"${u.username}":1}', 'Ystv_2132_auth': u.username!.toLowerCase()},
      );
    }
  });

  tearDown(() async {
    await getIt.reset();
    await settings.dispose();
    await db.close();
  });

  /// [broken] tells the accounts no client can be made for, an error of the app.
  AutoCheckinRepository repo(
    _Forum forum, {
    Duration gap = Duration.zero,
    List<Duration> retryDelays = const [],
    bool Function(int uid)? broken,
  }) => AutoCheckinRepository(
    storageProvider: storage,
    clientFactory: (cookie) {
      final uid = cookie.userLoginInfo.uid!;
      if (broken?.call(uid) ?? false) {
        throw StateError('no client for uid $uid');
      }
      return NetClientProvider.buildNoCookie(
        dio: Dio(BaseOptions(baseUrl: baseUrl))..httpClientAdapter = _ForumAdapter(forum, uid),
        cookie: cookie,
      );
    },
    gap: gap,
    retryDelays: retryDelays,
  );

  AutoCheckinBloc blocWith(AutoCheckinRepository r) =>
      AutoCheckinBloc(autoCheckinRepository: r, settingsRepository: settings, storageProvider: storage);

  Future<void> markCheckedInToday(List<int> uids) async {
    for (final uid in uids) {
      await storage.updateLastCheckinTime(uid, DateTime.now()).run();
    }
  }

  group('the bloc', () {
    test('a start after a finished run checks in only the accounts left: the one that failed', () async {
      // Bob is rate-limited in the first run (no retry here) and gets through in the second.
      final forum = _Forum(rateLimited: {1001: 1});
      final bloc = blocWith(repo(forum));
      addTearDown(bloc.close);

      bloc.add(const AutoCheckinStartRequested());
      final first = await _finished(bloc);
      expect(first.succeeded.map((e) => e.$1.uid), [1000]);
      expect(first.failed.map((e) => (e.$1.uid, e.$2)), [(1001, const CheckinResultWebRequestFailed(429))]);

      bloc.add(const AutoCheckinStartRequested());
      final second = await _finished(bloc);
      expect(second.succeeded.map((e) => e.$1.uid), [1001]);
      expect(second.failed, isEmpty);
      expect(forum.checkedIn, [1000, 1001]);
      expect(forum.of(1000), hasLength(2), reason: 'Alice checked in today: the second run does not ask for her');
    });

    test('a start while a run is preparing is dropped: one batch, every account asked once', () async {
      final forum = _Forum();
      final bloc = blocWith(repo(forum));
      addTearDown(bloc.close);

      // The app start and the day watcher, or a tap on the action, asking at the same time.
      bloc
        ..add(const AutoCheckinStartRequested())
        ..add(const AutoCheckinStartRequested());
      final done = await _finished(bloc);
      // Leave a second batch, had one started, the time to reach the forum.
      await Future<void>.delayed(const Duration(milliseconds: 300));

      expect(forum.checkedIn, [1000, 1001]);
      expect(forum.requests, hasLength(4), reason: 'the page and the post of each account, once');
      expect(done.succeeded.map((e) => e.$1.uid), [1000, 1001]);
    });

    test('a start while a run is going is dropped: the progress shown is not reset, nobody is asked twice', () async {
      // Every answer takes a while: the run is still going when the second start comes.
      final forum = _Forum(delay: const Duration(milliseconds: 40));
      final bloc = blocWith(repo(forum));
      addTearDown(bloc.close);
      final done = <int>[];
      final sub = bloc.stream.listen((s) {
        if (s is AutoCheckinStateLoading) {
          done.add(s.info.succeeded.length + s.info.failed.length);
        }
      });
      addTearDown(sub.cancel);

      bloc.add(const AutoCheckinStartRequested());
      // Alice is done, Bob is still to come.
      await bloc.stream
          .firstWhere((s) => s is AutoCheckinStateLoading && s.info.succeeded.isNotEmpty)
          .timeout(const Duration(seconds: 20));
      bloc.add(const AutoCheckinStartRequested());
      final finished = await _finished(bloc);
      await Future<void>.delayed(const Duration(milliseconds: 300));

      expect(forum.checkedIn, [1000, 1001]);
      expect(finished.succeeded.map((e) => e.$1.uid), [1000, 1001], reason: 'the result keeps the whole run');
      expect(done, orderedEquals([...done]..sort()), reason: 'the count of accounts done never went back');
    });

    // A run that threw stayed "going" and the bloc dropped every later start until the app restarted: the runs of the
    // following days, the action of the manage accounts page, the end of the run on the details page.
    test('an error of the app for one account is its failure: the run ends, the next start runs', () async {
      final forum = _Forum();
      var broken = true;
      final bloc = blocWith(repo(forum, broken: (uid) => broken && uid == _alice.uid));
      addTearDown(bloc.close);

      bloc.add(const AutoCheckinStartRequested());
      final first = await _finished(bloc);
      expect(first.failed.map((e) => (e.$1.uid, e.$2)), [(1000, const CheckinResultAppError())]);
      expect(first.succeeded.map((e) => e.$1.uid), [1001], reason: 'the run went on to Bob');

      broken = false;
      bloc.add(const AutoCheckinStartRequested());
      final second = await _finished(bloc);
      expect(second.succeeded.map((e) => e.$1.uid), [1000], reason: 'the next start was taken');
      expect(forum.checkedIn, [1001, 1000]);
    });

    test('a start whose reads fail ends without a run, and the next start runs', () async {
      final forum = _Forum();
      final bloc = AutoCheckinBloc(
        autoCheckinRepository: repo(forum),
        settingsRepository: settings,
        storageProvider: _FlakyStorage(db),
      );
      addTearDown(bloc.close);
      final states = <AutoCheckinState>[];
      final sub = bloc.stream.listen(states.add);
      addTearDown(sub.cancel);

      bloc.add(const AutoCheckinStartRequested());
      await bloc.stream.firstWhere((s) => s is AutoCheckinStateInitial).timeout(const Duration(seconds: 20));
      expect(states, [const AutoCheckinStatePreparing(), const AutoCheckinStateInitial()]);
      expect(forum.requests, isEmpty);

      bloc.add(const AutoCheckinStartRequested());
      final done = await _finished(bloc);
      expect(done.succeeded.map((e) => e.$1.uid), [1000, 1001]);
    });
  });

  group('the accounts left to check in', () {
    // The forum's 2026-12-13 0:00 (UTC+8).
    final day = DateTime.utc(2026, 12, 12, 16);
    StoredAccount account(UserLoginInfo user, {DateTime? lastCheckin, DateTime? sessionExpiredAt}) =>
        (user: user, lastCheckin: lastCheckin, sessionExpiredAt: sessionExpiredAt);

    test('none before check-in opens at 1:00: the forum would answer every account "not open yet"', () {
      final yesterday = [account(_alice, lastCheckin: day.subtract(const Duration(hours: 3)))];
      expect(hasAccountLeftToCheckIn(yesterday, now: day.add(const Duration(minutes: 30))), isFalse);
      expect(hasAccountLeftToCheckIn(yesterday, now: day.add(const Duration(hours: 1))), isTrue);
    });

    test('not an account whose login expired: a press could only fail again', () {
      final noon = day.add(const Duration(hours: 12));
      final accounts = [
        account(_alice, lastCheckin: day.add(const Duration(hours: 9))),
        account(_bob, sessionExpiredAt: day.add(const Duration(hours: 8))),
      ];
      expect(hasAccountLeftToCheckIn(accounts, now: noon), isFalse);
      expect(hasAccountLeftToCheckIn([...accounts, account(_carol)], now: noon), isTrue);
    });
  });

  // The run of the day came due while a run was going (the app opened at 0:59:40, its run still going at the 1:00:30
  // check): the bloc dropped the start, the day counted as run all the same, and the accounts that run reached before
  // 1:00 only got "not open yet" that day.
  group('the day watcher', () {
    late DateTime now;
    late _StartLog log;
    late _Forum forum;

    /// The watcher of an app opened at 0:59:40 whose run of the app start is still going: [now] tells the time.
    Future<AutoCheckinBloc> pumpWatcher(WidgetTester tester) async {
      log = _StartLog();
      final previousObserver = Bloc.observer;
      Bloc.observer = log;
      addTearDown(() => Bloc.observer = previousObserver);
      now = _forumAt(0, 59, 40);
      forum = _Forum();
      final auth = AuthenticationRepository();
      addTearDown(auth.dispose);
      final (:bloc, :checkin) = (await tester.runAsync(() async {
        await settings.setValue<bool>(SettingsKeys.autoCheckin, true);
        return (
          bloc: blocWith(repo(forum)),
          checkin: CheckinBloc(
            checkinRepository: CheckinRepository(storageProvider: storage),
            authenticationRepository: auth,
            settingsRepository: settings,
          ),
        );
      }))!;
      addTearDown(bloc.close);
      addTearDown(checkin.close);
      bloc.emit(AutoCheckinStateLoading(AutoCheckinInfo.start(waiting: const [_bob], running: const [_alice])));
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pumpWidget(
        MultiBlocProvider(
          providers: [
            BlocProvider<AutoCheckinBloc>.value(value: bloc),
            BlocProvider<CheckinBloc>.value(value: checkin),
          ],
          child: CheckinDayWatcher(autoCheckinStarted: true, clock: () => now),
        ),
      );
      return bloc;
    }

    /// The app comes back to the front at [hour]:[minute]:[second] of the same day.
    Future<void> resumeAt(WidgetTester tester, int hour, int minute, int second) async {
      now = _forumAt(hour, minute, second, now);
      [AppLifecycleState.inactive, AppLifecycleState.resumed].forEach(tester.binding.handleAppLifecycleStateChanged);
      await tester.pump();
    }

    testWidgets(
      'a run going when the run of the day comes due: it starts once that run ended',
      (tester) async {
        final bloc = await pumpWatcher(tester);
        await resumeAt(tester, 1, 0, 30);
        expect(log.starts, 0, reason: 'the bloc would drop it, and the day would count as run');

        // That run ends: the forum had not opened yet for either account.
        bloc.emit(
          const AutoCheckinStateFinished(
            succeeded: [],
            failed: [(_alice, CheckinResultEarlyInTime()), (_bob, CheckinResultEarlyInTime())],
          ),
        );
        await tester.pump();
        expect(log.starts, 1);
        final done = (await tester.runAsync(() => _finished(bloc)))!;
        expect(done.succeeded.map((e) => e.$1.uid), [1000, 1001]);
        expect(forum.checkedIn, [1000, 1001]);

        await tester.pumpWidget(const SizedBox());
      },
      timeout: const Timeout(Duration(minutes: 2)),
    );

    testWidgets(
      'a run going that skipped an account checked in the day before: the run of the day checks it in',
      (tester) async {
        final bloc = await pumpWatcher(tester);
        // That run began at 0:59:40: it skipped Bob, checked in on the check-in day then, and runs for Alice.
        bloc.emit(
          AutoCheckinStateLoading(
            AutoCheckinInfo.start(waiting: const [], running: const [_alice]).copyWith(skipped: [_bob]),
          ),
        );
        await tester.pump();
        await resumeAt(tester, 1, 0, 30);
        expect(log.starts, 0);

        // The forum checked Alice in after 1:00; Bob is not checked in on this check-in day.
        await tester.runAsync(() => markCheckedInToday([1000]));
        bloc.emit(const AutoCheckinStateFinished(succeeded: [(_alice, CheckinResultSuccess('ok'))], failed: []));
        await tester.pump();
        expect(log.starts, 1);
        final done = (await tester.runAsync(() => _finished(bloc)))!;
        expect(done.succeeded.map((e) => e.$1.uid), [1001]);
        expect(forum.checkedIn, [1001]);

        await tester.pumpWidget(const SizedBox());
      },
      timeout: const Timeout(Duration(minutes: 2)),
    );

    testWidgets('a run going that checks in every account is the run of the day: none with nothing to do', (
      tester,
    ) async {
      final bloc = await pumpWatcher(tester);
      await resumeAt(tester, 1, 0, 30);
      // That run ends: it skipped no account, and the forum checked both in after 1:00. A start now would find nothing
      // to do and erase the result its details page shows.
      bloc.emit(
        const AutoCheckinStateFinished(
          succeeded: [(_alice, CheckinResultSuccess('ok')), (_bob, CheckinResultSuccess('ok'))],
          failed: [],
        ),
      );
      await tester.pump();
      expect(log.starts, 0);

      await resumeAt(tester, 14, 0, 0);
      expect(log.starts, 0, reason: 'the day had its run');
      expect(forum.requests, isEmpty);

      await tester.pumpWidget(const SizedBox());
    });
  });

  test('a rate-limited account is told to try again later, not at the next app start', () async {
    final en = await AppLocale.en.build();
    final zhCn = await AppLocale.zhCn.build();
    final zhTw = await AppLocale.zhTw.build();
    expect(en.profilePage.checkin.failedRateLimited, 'The forum rate-limited the request (429), try again later');
    expect(zhCn.profilePage.checkin.failedRateLimited, '论坛限制了请求频率（429），请稍后再试');
    expect(zhTw.profilePage.checkin.failedRateLimited, '論壇限制了請求頻率（429），請稍後再試');
  });

  // The manage accounts page offers it too, where nothing failed: it names the accounts it checks in.
  test('the action reads as checking in the accounts not checked in today', () async {
    final en = await AppLocale.en.build();
    final zhCn = await AppLocale.zhCn.build();
    final zhTw = await AppLocale.zhTw.build();
    expect(en.autoCheckinPage.checkinRemaining, 'Check in accounts not checked in today');
    expect(zhCn.autoCheckinPage.checkinRemaining, '为今日未签到的账户签到');
    expect(zhTw.autoCheckinPage.checkinRemaining, '為今日未簽到的帳號簽到');
  });

  // The bar is shown by a listener inside the App, too heavy to pump here: like test_1468, its wiring is pinned from
  // the source (spaces dropped for the action, a reflow does not matter).
  test('the bar at the end of a run offers no way to the details page while that page is on top', () {
    final app = File('lib/app.dart').readAsStringSync();
    final start = app.indexOf('BlocListener<AutoCheckinBloc, AutoCheckinState>(');
    expect(start, isNot(-1));
    final next = app.indexOf('BlocListener<', start + 1);
    final listener = app.substring(start, next == -1 ? app.length : next);
    expect(listener, contains('context.read<RootLocationCubit>().currentPath == ScreenPaths.autoCheckinDetail'));
    expect(listener.replaceAll(RegExp(r'\s'), ''), contains('action:onPage?null:SnackBarAction('));
    expect(listener, contains('tr.viewDetail'), reason: 'elsewhere the details stay one tap away');
  });

  group('the manage accounts page', () {
    late AuthenticationRepository auth;

    setUp(() async {
      getIt.registerSingleton<ImageCacheProvider>(
        ImageCacheProvider(NetClientProvider.buildNoCookie(dio: Dio()..httpClientAdapter = _OfflineAdapter())),
      );
      auth = AuthenticationRepository(user: _alice);
    });

    tearDown(() async {
      await auth.dispose();
      await getIt.get<ImageCacheProvider>().dispose();
    });

    Future<GoRouter> pumpPage(WidgetTester tester, AutoCheckinBloc bloc, {DateTime Function() clock = _noon}) async {
      final router = GoRouter(
        routes: [
          GoRoute(
            path: '/',
            builder: (_, _) => ManageAccountPage(clock: clock),
          ),
          GoRoute(
            path: ScreenPaths.autoCheckinDetail,
            name: ScreenPaths.autoCheckinDetail,
            builder: (_, _) => AutoCheckinPage(clock: clock),
          ),
        ],
      );
      addTearDown(router.dispose);
      await tester.runAsync(() async {
        await tester.pumpWidget(
          TranslationProvider(
            child: RepositoryProvider<AuthenticationRepository>.value(
              value: auth,
              child: MultiBlocProvider(
                providers: [
                  BlocProvider<AutoCheckinBloc>.value(value: bloc),
                  // The sync-all button in the app bar reads this cubit; a fresh, idle one is enough here.
                  BlocProvider<NotificationSyncAllCubit>(
                    create: (_) => NotificationSyncAllCubit(
                      repository: NotificationSyncAllRepository(
                        storageProvider: storage,
                        notificationRepository: NotificationRepository(),
                      ),
                      storageProvider: storage,
                      authenticationRepository: auth,
                      infoRepository: NotificationInfoRepository(),
                    ),
                  ),
                ],
                child: MaterialApp.router(scaffoldMessengerKey: snackbarKey, routerConfig: router),
              ),
            ),
          ),
        );
        // Let the storage stream deliver the accounts.
        for (var i = 0; i < 50 && find.text('Bob').evaluate().isEmpty; i++) {
          await Future<void>.delayed(const Duration(milliseconds: 20));
          await tester.pump(const Duration(milliseconds: 20));
        }
      });
      await tester.pump();
      expect(find.text('Bob'), findsOneWidget);
      return router;
    }

    IconButton action(WidgetTester tester) =>
        tester.widget(find.ancestor(of: find.byTooltip(_actionLabel), matching: find.byType(IconButton)));

    /// Waits for the storage stream to deliver a change made in the database, then rebuilds.
    Future<void> settle(WidgetTester tester) async {
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 100)));
      await _show(tester);
    }

    Future<void> disposeTree(WidgetTester tester) async {
      // Dispose the tree here and let the stream close timers fire before the framework checks for pending timers.
      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(seconds: 5));
    }

    testWidgets(
      'the action checks in the accounts left, with the automatic check-in off, at the pace of the run',
      (tester) async {
        final log = _StartLog();
        final previousObserver = Bloc.observer;
        Bloc.observer = log;
        addTearDown(() => Bloc.observer = previousObserver);
        // Alice is rate-limited once; Carol comes after her; Bob checked in today.
        final forum = _Forum(rateLimited: {1000: 1});
        final bloc = (await tester.runAsync(() async {
          await settings.setValue<bool>(SettingsKeys.autoCheckin, false);
          await storage.saveCookie(
            username: _carol.username!,
            uid: _carol.uid!,
            cookie: {'.domains': '{"Carol":1}', 'Ystv_2132_auth': 'carol'},
          );
          await markCheckedInToday([1001]);
          return blocWith(
            repo(
              forum,
              gap: const Duration(milliseconds: 200),
              retryDelays: const [Duration(milliseconds: 100)],
            ),
          );
        }))!;
        addTearDown(bloc.close);
        expect(settings.currentSettings.autoCheckin, isFalse);
        final router = await pumpPage(tester, bloc);

        expect(action(tester).onPressed, isNotNull, reason: 'Alice and Carol are not checked in today');
        await tester.tap(find.byTooltip(_actionLabel));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 500));
        expect(router.state.uri.path, ScreenPaths.autoCheckinDetail, reason: 'the run is followed on its details page');

        final done = (await tester.runAsync(() => _finished(bloc)))!;
        await tester.pump();
        expect(log.starts, 1);
        expect(done.succeeded.map((e) => e.$1.uid), [1000, 1002]);
        expect(done.failed, isEmpty);
        expect(find.text('Succeeded · 2'), findsOneWidget);
        expect(forum.of(1001), isEmpty, reason: 'Bob checked in today');
        final alice = forum.of(1000);
        final carol = forum.of(1002);
        expect(alice.map((r) => r.method), ['GET', 'GET', 'POST']);
        expect(
          alice[1].at.difference(alice[0].at),
          greaterThanOrEqualTo(const Duration(milliseconds: 90)),
          reason: 'the wait after a 429',
        );
        expect(
          carol.first.at.difference(alice.last.at),
          greaterThanOrEqualTo(const Duration(milliseconds: 190)),
          reason: 'the gap between two accounts',
        );
        expect(tester.takeException(), isNull);

        await disposeTree(tester);
      },
      timeout: const Timeout(Duration(minutes: 2)),
    );

    testWidgets('the action is off while a run is going and once every saved account is checked in today', (
      tester,
    ) async {
      final bloc = (await tester.runAsync(() async {
        await markCheckedInToday([1001]);
        return blocWith(repo(_Forum()));
      }))!;
      addTearDown(bloc.close);
      await pumpPage(tester, bloc);
      expect(action(tester).onPressed, isNotNull, reason: 'Alice is not checked in today');

      bloc.emit(const AutoCheckinStatePreparing());
      await _show(tester);
      expect(action(tester).onPressed, isNull, reason: 'preparing a run');

      bloc.emit(AutoCheckinStateLoading(AutoCheckinInfo.start(waiting: const [], running: const [_alice])));
      await _show(tester);
      expect(action(tester).onPressed, isNull, reason: 'a run is going');

      bloc.emit(const AutoCheckinStateFinished(succeeded: [], failed: [(_alice, CheckinResultWebRequestFailed(429))]));
      await _show(tester);
      expect(action(tester).onPressed, isNotNull, reason: 'the run is over and Alice is still left');

      await tester.runAsync(() => markCheckedInToday([1000]));
      await settle(tester);
      expect(action(tester).onPressed, isNull, reason: 'every saved account is checked in today');

      await disposeTree(tester);
    });

    testWidgets('the action is off when the only account left has an expired login', (tester) async {
      final bloc = (await tester.runAsync(() async {
        await markCheckedInToday([1000]);
        await storage.markSessionExpired(1001);
        return blocWith(repo(_Forum()));
      }))!;
      addTearDown(bloc.close);
      await pumpPage(tester, bloc);
      expect(action(tester).onPressed, isNull, reason: 'Bob is answered as a guest; his row offers to log in again');

      await disposeTree(tester);
    });

    testWidgets('the action is off before check-in opens at 1:00 and on from then, without leaving the page', (
      tester,
    ) async {
      var now = _forumAt(0, 59, 59);
      final bloc = (await tester.runAsync(() async => blocWith(repo(_Forum()))))!;
      addTearDown(bloc.close);
      await pumpPage(tester, bloc, clock: () => now);
      expect(action(tester).onPressed, isNull, reason: 'the forum would answer "not open yet"');

      // The page is built again at the full hour (its timer runs on the real clock here: the page was built there).
      now = _forumAt(1, 0, 1, now);
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 2500)));
      await _show(tester);
      expect(action(tester).onPressed, isNotNull);

      await disposeTree(tester);
    });
  });

  group('the details page', () {
    Widget page(AutoCheckinBloc bloc, {DateTime Function() clock = _noon}) => TranslationProvider(
      child: BlocProvider<AutoCheckinBloc>.value(
        value: bloc,
        child: MaterialApp(home: AutoCheckinPage(clock: clock)),
      ),
    );

    Future<void> pumpPage(WidgetTester tester, AutoCheckinBloc bloc, {DateTime Function() clock = _noon}) async {
      tester.view.physicalSize = const Size(800, 2000);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await tester.runAsync(() async {
        await tester.pumpWidget(page(bloc, clock: clock));
        // Let the storage stream deliver the accounts.
        await Future<void>.delayed(const Duration(milliseconds: 100));
        await tester.pump();
      });
      await tester.pump();
    }

    Finder button() => find.widgetWithText(FilledButton, _actionLabel);

    Future<void> disposeTree(WidgetTester tester) async {
      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(seconds: 5));
    }

    testWidgets(
      'after a run with a real failure it offers to check in the remaining accounts',
      (tester) async {
        // Bob is rate-limited in the run of the app start.
        final forum = _Forum(rateLimited: {1001: 1});
        final bloc = (await tester.runAsync(() async {
          final bloc = blocWith(repo(forum))..add(const AutoCheckinStartRequested());
          await _finished(bloc);
          return bloc;
        }))!;
        addTearDown(bloc.close);
        await pumpPage(tester, bloc);

        expect(find.text('Failed · 1'), findsOneWidget);
        expect(find.text('The forum rate-limited the request (429), try again later'), findsOneWidget);
        expect(button(), findsOneWidget);
        expect(tester.widget<FilledButton>(button()).onPressed, isNotNull);

        await tester.tap(button());
        await tester.pump();
        final done = (await tester.runAsync(() => _finished(bloc)))!;
        await tester.pump();
        expect(done.succeeded.map((e) => e.$1.uid), [1001]);
        expect(forum.checkedIn, [1000, 1001], reason: 'only Bob was asked again');
        expect(find.text('Succeeded · 1'), findsOneWidget);
        expect(button(), findsNothing, reason: 'nothing failed in this run');
        expect(tester.takeException(), isNull);

        await disposeTree(tester);
      },
      timeout: const Timeout(Duration(minutes: 2)),
    );

    testWidgets('an error of the app reads as a plain failure, not as the text of the error', (tester) async {
      final bloc = (await tester.runAsync(() async => blocWith(repo(_Forum()))))!;
      addTearDown(bloc.close);
      bloc.emit(const AutoCheckinStateFinished(succeeded: [], failed: [(_alice, CheckinResultAppError())]));
      await pumpPage(tester, bloc);
      expect(find.text('Failed · 1'), findsOneWidget);
      expect(find.text('Failed to check in'), findsOneWidget);

      await disposeTree(tester);
    });

    testWidgets('no action while a run is going, nor when the only "failure" is "already checked in"', (tester) async {
      final bloc = (await tester.runAsync(() async => blocWith(repo(_Forum()))))!;
      addTearDown(bloc.close);
      bloc.emit(AutoCheckinStateLoading(AutoCheckinInfo.start(waiting: const [_bob], running: const [_alice])));
      await pumpPage(tester, bloc);
      expect(find.text('Running · 1'), findsOneWidget);
      expect(button(), findsNothing, reason: 'a run is going');

      // Bob failed while Alice is still being checked in.
      bloc.emit(
        AutoCheckinStateLoading(
          AutoCheckinInfo.start(
            waiting: const [],
            running: const [_alice],
          ).copyWith(failed: [(_bob, const CheckinResultWebRequestFailed(429))]),
        ),
      );
      await _show(tester);
      expect(find.text('Failed · 1'), findsOneWidget);
      expect(button(), findsNothing, reason: 'the run with the failure is still going');

      // Bob checked in elsewhere today: no failure.
      bloc.emit(
        const AutoCheckinStateFinished(
          succeeded: [(_alice, CheckinResultSuccess('ok'))],
          failed: [(_bob, CheckinResultAlreadyChecked())],
        ),
      );
      await _show(tester);
      expect(find.text('Succeeded · 2'), findsOneWidget);
      expect(button(), findsNothing, reason: '"already checked in" is no failure');

      await disposeTree(tester);
    });

    testWidgets('no action once every saved account is checked in today', (tester) async {
      // Bob failed in the run, then checked in another way (his own check-in button) while the page stayed open.
      final bloc = (await tester.runAsync(() async {
        await markCheckedInToday([1000, 1001]);
        return blocWith(repo(_Forum()));
      }))!;
      addTearDown(bloc.close);
      bloc.emit(
        const AutoCheckinStateFinished(
          succeeded: [(_alice, CheckinResultSuccess('ok'))],
          failed: [(_bob, CheckinResultWebRequestFailed(429))],
        ),
      );
      await pumpPage(tester, bloc);
      expect(find.text('Failed · 1'), findsOneWidget);
      expect(button(), findsNothing, reason: 'a start would find nothing to do and the page would lose its result');

      // The next day Alice is due again.
      await tester.runAsync(
        () => storage.updateLastCheckinTime(1000, DateTime.now().subtract(const Duration(days: 1))).run(),
      );
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 100)));
      await _show(tester);
      expect(tester.widget<FilledButton>(button()).onPressed, isNotNull);

      await disposeTree(tester);
    });

    testWidgets('no action when the only account left has an expired login: a press could only fail again', (
      tester,
    ) async {
      final bloc = (await tester.runAsync(() async {
        await markCheckedInToday([1000]);
        await storage.markSessionExpired(1001);
        return blocWith(repo(_Forum()));
      }))!;
      addTearDown(bloc.close);
      bloc.emit(
        const AutoCheckinStateFinished(
          succeeded: [(_alice, CheckinResultSuccess('ok'))],
          failed: [(_bob, CheckinResultNotAuthorized())],
        ),
      );
      await pumpPage(tester, bloc);
      expect(find.text('Failed · 1'), findsOneWidget);
      expect(button(), findsNothing);

      await disposeTree(tester);
    });

    testWidgets('no action under "not open yet" before check-in opens at 1:00', (tester) async {
      final bloc = (await tester.runAsync(() async => blocWith(repo(_Forum()))))!;
      addTearDown(bloc.close);
      bloc.emit(
        const AutoCheckinStateFinished(
          succeeded: [],
          failed: [(_alice, CheckinResultEarlyInTime()), (_bob, CheckinResultEarlyInTime())],
        ),
      );
      await pumpPage(tester, bloc, clock: () => _forumAt(0, 30));
      expect(find.text('Failed · 2'), findsOneWidget);
      expect(button(), findsNothing, reason: 'every press would get "not open yet" again');

      await disposeTree(tester);
    });

    // A focused button that goes hands the focus back to the control focused before it: Back, whose next Enter left the
    // page while the run went on.
    testWidgets(
      'with the keyboard, Enter on the action keeps the focus off Back while the run goes, then on the action',
      (tester) async {
        FocusManager.instance.highlightStrategy = FocusHighlightStrategy.alwaysTraditional;
        addTearDown(() => FocusManager.instance.highlightStrategy = FocusHighlightStrategy.automatic);
        tester.view.physicalSize = const Size(800, 2000);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.reset);
        // Bob is rate-limited in the run of the app start and again in the run started here.
        final forum = _Forum(rateLimited: {1001: 2});
        final bloc = (await tester.runAsync(() async {
          final bloc = blocWith(repo(forum))..add(const AutoCheckinStartRequested());
          await _finished(bloc);
          return bloc;
        }))!;
        addTearDown(bloc.close);
        await tester.runAsync(() async {
          await tester.pumpWidget(
            TranslationProvider(
              child: BlocProvider<AutoCheckinBloc>.value(
                value: bloc,
                child: MaterialApp(
                  // Above the homepage: the app bar has Back.
                  initialRoute: ScreenPaths.autoCheckinDetail,
                  routes: {
                    '/': (_) => const Text('home'),
                    ScreenPaths.autoCheckinDetail: (_) => const AutoCheckinPage(clock: _noon),
                  },
                ),
              ),
            ),
          );
          await Future<void>.delayed(const Duration(milliseconds: 100));
        });
        await _show(tester);
        final back = Focus.of(tester.element(find.byType(BackButtonIcon)));
        final action = Focus.of(tester.element(find.text(_actionLabel)));
        // Tab went from Back to the action.
        back.requestFocus();
        await tester.pump();
        action.requestFocus();
        await tester.pump();
        expect(action.hasPrimaryFocus, isTrue);

        // The forum holds its answer for Bob until the test lets it go. The hold is made in the zone the run goes in: one
        // made in the fake zone of the test would deliver its completion there, where nothing runs it.
        final answer = (await tester.runAsync(() async => Completer<void>()))!;
        forum.hold = answer;
        await tester.sendKeyEvent(LogicalKeyboardKey.enter);
        await tester.runAsync(() => _asking(bloc));
        await _show(tester);
        expect(find.text('Running · 1'), findsOneWidget);
        expect(find.text(_actionLabel), findsNothing);
        expect(back.hasPrimaryFocus, isFalse);
        expect(
          Focus.of(tester.element(find.text('Check in automatically for all saved accounts'))).hasPrimaryFocus,
          isTrue,
        );

        // An impatient second Enter.
        await tester.sendKeyEvent(LogicalKeyboardKey.enter);
        await tester.pump(const Duration(milliseconds: 500));
        expect(find.byType(AutoCheckinPage), findsOneWidget, reason: 'the page stays open');

        // Bob failed again: the action is back, and the focus with it.
        final done = (await tester.runAsync(() {
          final done = _finished(bloc);
          answer.complete();
          return done;
        }))!;
        expect(done.failed.map((e) => e.$1.uid), [1001]);
        await _show(tester);
        expect(find.text(_actionLabel), findsOneWidget);
        expect(action.hasPrimaryFocus, isTrue);

        await disposeTree(tester);
      },
      timeout: const Timeout(Duration(minutes: 2)),
    );

    testWidgets('the action is there and on from its first frame, before the saved accounts are read', (tester) async {
      tester.view.physicalSize = const Size(800, 2000);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final bloc = (await tester.runAsync(() async => blocWith(repo(_Forum()))))!;
      addTearDown(bloc.close);
      bloc.emit(
        const AutoCheckinStateFinished(
          succeeded: [(_alice, CheckinResultSuccess('ok'))],
          failed: [(_bob, CheckinResultWebRequestFailed(429))],
        ),
      );
      await tester.runAsync(() async {
        await tester.pumpWidget(page(bloc));
        // The first frame: the storage has not answered yet.
        expect(tester.widget<FilledButton>(button()).onPressed, isNotNull);
        await Future<void>.delayed(const Duration(milliseconds: 100));
      });
      await _show(tester);
      expect(tester.widget<FilledButton>(button()).onPressed, isNotNull, reason: 'Bob is left');

      await disposeTree(tester);
    });
  });
}
