/// The notice page opens on the tab a tap is about (usability audit, notify-4): the notification of several new private
/// messages, or of a broadcast message, opens it on 私人消息 or 公共消息; the bell, the shortcut and the home screen
/// widget (which opens the shortcut) on the tab of the only kind with unread items. It opened on 提醒, or where the
/// notifications tab of the home shell was left, and the member had to look for the right one.
///
/// * The payload names the tab only when it names no single item to open, as one more query key an older version
///   ignores; a payload naming only a tab is no target. A payload without it (an older version's) opens the page as
///   before.
/// * A page pushed for the tap is told its tab by its route; a notice page built already (the one on top, the one
///   returned to, the tab of the home shell) takes the tab only while it is the page in front. The tab of the home
///   shell stays built under the pages above it: it must not take the tab meant for the page pushed above it, so every
///   case here runs with it built. A dialog over the page in front keeps the tab asked for until it is closed; a tap
///   that asks for a login asks for no tab.
/// * The shortcut and the widget can open the page before the app counted anything (a cold start): the unread items
///   stored for the account in use tell the tab then, the counters once counts were published.
/// * The app's own route of the page opened above other pages reads the tab from the query.
///
/// Synthetic accounts and texts only: nothing reaches a forum.
library;

import 'dart:async';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:responsive_framework/responsive_framework.dart';
import 'package:talker_flutter/talker_flutter.dart';
import 'package:tsdm_client/constants/layout.dart';
import 'package:tsdm_client/features/authentication/repository/authentication_repository.dart';
import 'package:tsdm_client/features/authentication/repository/models/models.dart';
import 'package:tsdm_client/features/blocking/cubit/user_block_cubit.dart';
import 'package:tsdm_client/features/blocking/repository/user_block_repository.dart';
import 'package:tsdm_client/features/home/cubit/home_cubit.dart';
import 'package:tsdm_client/features/home/cubit/init_cubit.dart';
import 'package:tsdm_client/features/home/view/home_page.dart';
import 'package:tsdm_client/features/home/widgets/widgets.dart';
import 'package:tsdm_client/features/local_notice/keys.dart';
import 'package:tsdm_client/features/local_notice/show.dart';
import 'package:tsdm_client/features/local_notice/stream.dart';
import 'package:tsdm_client/features/local_notice/tap.dart';
import 'package:tsdm_client/features/multi_user/cubit/current_account_cubit.dart';
import 'package:tsdm_client/features/notification/bloc/auto_notification_cubit.dart';
import 'package:tsdm_client/features/notification/bloc/notification_bloc.dart';
import 'package:tsdm_client/features/notification/bloc/notification_state_cubit.dart';
import 'package:tsdm_client/features/notification/models/models.dart';
import 'package:tsdm_client/features/notification/repository/notification_info_repository.dart';
import 'package:tsdm_client/features/notification/repository/notification_repository.dart';
import 'package:tsdm_client/features/notification/utils/notice_page_tab.dart';
import 'package:tsdm_client/features/notification/view/notification_page.dart';
import 'package:tsdm_client/features/root/bloc/root_location_cubit.dart';
import 'package:tsdm_client/features/root/view/root_page.dart';
import 'package:tsdm_client/features/settings/bloc/settings_bloc.dart';
import 'package:tsdm_client/features/settings/repositories/settings_repository.dart';
import 'package:tsdm_client/features/shortcuts/models/app_shortcut.dart';
import 'package:tsdm_client/features/shortcuts/utils/app_shortcut_action.dart';
import 'package:tsdm_client/features/shortcuts/widgets/app_shortcuts_watcher.dart';
import 'package:tsdm_client/i18n/strings.g.dart';
import 'package:tsdm_client/instance.dart';
import 'package:tsdm_client/routes/app_routes.dart' as app_routes;
import 'package:tsdm_client/routes/page_stack.dart';
import 'package:tsdm_client/routes/screen_paths.dart';
import 'package:tsdm_client/shared/models/models.dart';
import 'package:tsdm_client/shared/providers/cookie_provider/cookie_provider.dart';
import 'package:tsdm_client/shared/providers/image_cache_provider/image_cache_provider.dart';
import 'package:tsdm_client/shared/providers/net_client_provider/net_client_provider.dart';
import 'package:tsdm_client/shared/providers/net_client_provider/net_error_saver.dart';
import 'package:tsdm_client/shared/providers/providers.dart';
import 'package:tsdm_client/shared/providers/storage_provider/models/database/database.dart';
import 'package:tsdm_client/shared/providers/storage_provider/storage_provider.dart';
import 'package:tsdm_client/shared/repositories/fragments_repository/fragments_repository.dart';
import 'package:tsdm_client/widgets/notice_button.dart';

const _alice = UserLoginInfo(username: 'Alice', uid: 1000);

Translations get _tr => LocaleSettings.instance.currentTranslations;

/// Two new private messages from Bob: no single one to open.
const _twoPms = NotificationAutoSyncInfoPm(
  user: 'Bob',
  msg: '在吗',
  peerUid: 1001,
  notice: 0,
  personalMessage: 2,
  broadcastMessage: 0,
  timestamp: 1700000000,
);

/// A new broadcast message: never one to open.
const _broadcast = NotificationAutoSyncInfoBm(
  msg: '站务公告',
  notice: 0,
  personalMessage: 0,
  broadcastMessage: 1,
  timestamp: 1700000000,
);

/// The payload a tap on the notification of [info] about Alice hands over, as the app and the background message
/// service post it.
String _payloadOf(NotificationAutoSyncInfo info, {bool named = false}) => localNotificationContentOf(
  _tr,
  info,
  account: LocalNoticeAccount(uid: _alice.uid!, username: _alice.username, named: named),
).payload;

final class _OfflineAdapter implements HttpClientAdapter {
  @override
  Future<ResponseBody> fetch(RequestOptions options, Stream<Uint8List>? requestStream, Future<void>? cancelFuture) =>
      throw DioException.connectionError(requestOptions: options, reason: 'offline');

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

  Future<void> close() => _controller.close();
}

/// The notification bloc of the pages: the lists of Alice, the events dropped.
final class _Notifications extends Fake implements NotificationBloc {
  final _controller = StreamController<NotificationState>.broadcast(sync: true);

  @override
  final NotificationState state = NotificationState(
    status: NotificationStatus.success,
    ownerUid: _alice.uid,
    noticeList: const [NoticeV2(id: 1, timestamp: 1700000000, data: 'notice of Alice')],
  );

  @override
  Stream<NotificationState> get stream => _controller.stream;

  @override
  bool get isClosed => false;

  @override
  void add(NotificationEvent event) {}

  @override
  Future<void> close() => _controller.close();
}

Future<void> _settle(WidgetTester tester, {int rounds = 8}) async {
  for (var i = 0; i < rounds; i++) {
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
    await tester.pump(const Duration(milliseconds: 100));
  }
}

/// A page to read above the notice pages, with the bell of its app bar.
final class _ThreadPage extends StatelessWidget {
  const _ThreadPage();

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('thread'), actions: const [NoticeButton()]),
    body: const Text('thread'),
  );
}

/// The route at [path] among [routes] and the routes nested in them.
GoRoute? _find(List<RouteBase> routes, String path) {
  for (final route in routes) {
    if (route is GoRoute && route.path == path) {
      return route;
    }
    final nested = _find(route.routes, path);
    if (nested != null) {
      return nested;
    }
  }
  return null;
}

/// An unread private message from Bob, as stored for Alice.
const _storedPm = PersonalMessageEntity(
  uid: 1000,
  timestamp: 1700000000,
  data: '在吗',
  peerUid: 1001,
  peerUsername: 'Bob',
  sender: false,
  alreadyRead: false,
);

/// An unread broadcast message, as stored for Alice.
const _storedBm = BroadcastMessageEntity(uid: 1000, timestamp: 1700000000, data: '站务公告', pmid: 5, alreadyRead: false);

void main() {
  setUpAll(() async {
    talker = TalkerFlutter.init(settings: TalkerSettings(enabled: false));
    await LocaleSettings.setLocale(AppLocale.zhCn);
  });

  group('the payload', () {
    test(
      'several new private messages, a broadcast message: it names the tab, an older version reads it as before',
      () {
        for (final (info, tab) in [
          (_twoPms, NoticePageTab.personalMessage),
          (_broadcast, NoticePageTab.broadcastMessage),
        ]) {
          final payload = _payloadOf(info);
          expect(payload, LocalNoticeKeys.withTab(LocalNoticeKeys.openNotification, tab));
          expect(LocalNoticeKeys.parseTab(payload), tab);
          expect(LocalNoticeKeys.parseOpenNotification(payload), (uid: null), reason: 'the account part as before');
          expect(LocalNoticeKeys.parseTarget(payload), isNull, reason: 'a tab is no item to open');

          // Every account announced: the account is named as before.
          final named = _payloadOf(info, named: true);
          expect(named, 'openNotification:1000#tab=${tab.name}');
          expect(LocalNoticeKeys.parseOpenNotification(named), (uid: 1000));
          expect(LocalNoticeKeys.parseTab(named), tab);
          expect(LocalNoticeKeys.parseTarget(named), isNull);
        }
      },
    );

    test('a single item names its target and no tab; several kinds, or notices only, name none', () {
      const one = NotificationAutoSyncInfoPm(
        user: 'Bob',
        msg: '在吗',
        peerUid: 1001,
        notice: 0,
        personalMessage: 1,
        broadcastMessage: 0,
        timestamp: 1700000000,
      );
      final single = _payloadOf(one);
      expect(LocalNoticeKeys.parseTarget(single)?.peerUid, 1001);
      expect(LocalNoticeKeys.parseTab(single), isNull);

      const mixed = NotificationAutoSyncInfoPm(
        user: 'Bob',
        msg: '在吗',
        peerUid: 1001,
        notice: 1,
        personalMessage: 1,
        broadcastMessage: 0,
        timestamp: 1700000000,
      );
      expect(_payloadOf(mixed), LocalNoticeKeys.openNotification);
      const notices = NotificationAutoSyncInfoNotice(
        msg: 'm',
        notice: 2,
        personalMessage: 0,
        broadcastMessage: 0,
        timestamp: 1700000000,
      );
      expect(_payloadOf(notices), LocalNoticeKeys.openNotification);
    });

    test('an older payload, another app, garbage, a tab this version does not know: no tab', () {
      for (final payload in [
        null,
        LocalNoticeKeys.openNotification,
        LocalNoticeKeys.openNotificationOf(1000),
        LocalNoticeKeys.withTarget(LocalNoticeKeys.openNotificationOf(1000), const LocalNoticeTarget(peerUid: 1001)),
        'somethingElse#tab=personalMessage',
        'openNotification#tab=inbox',
        'openNotification#tab=%zz',
      ]) {
        expect(LocalNoticeKeys.parseTab(payload), isNull, reason: payload);
      }
    });

    test('the counts: the tab of the only kind counted, none for none or several', () {
      expect(noticePageTabOfCounts(notice: 3, personalMessage: 0, broadcastMessage: 0), NoticePageTab.notice);
      expect(noticePageTabOfCounts(notice: 0, personalMessage: 2, broadcastMessage: 0), NoticePageTab.personalMessage);
      expect(noticePageTabOfCounts(notice: 0, personalMessage: 0, broadcastMessage: 1), NoticePageTab.broadcastMessage);
      expect(noticePageTabOfCounts(notice: 0, personalMessage: 0, broadcastMessage: 0), isNull);
      expect(noticePageTabOfCounts(notice: 1, personalMessage: 2, broadcastMessage: 0), isNull);
    });
  });

  testWidgets("the app's route of the notice page opened above other pages: the tab its query names, else none", (
    tester,
  ) async {
    late BuildContext context;
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (c) {
            context = c;
            return const SizedBox();
          },
        ),
      ),
    );
    final route = _find(app_routes.router.configuration.routes, ScreenPaths.rootNotice);
    expect(route, isNotNull, reason: 'the route exists');

    /// The tab of the notice page the app's router builds for [location].
    NoticePageTab? tabAt(String location) {
      final uri = Uri.parse(location);
      final state = GoRouterState(
        app_routes.router.configuration,
        uri: uri,
        matchedLocation: uri.path,
        fullPath: ScreenPaths.rootNotice,
        pathParameters: const {},
        pageKey: const ValueKey(ScreenPaths.rootNotice),
      );
      final page = route!.pageBuilder!(context, state) as MaterialPage<void>;
      return ((page.child as RootPage).child as NotificationPage).tab;
    }

    expect(tabAt('/rootNotice?tab=personalMessage'), NoticePageTab.personalMessage);
    expect(tabAt('/rootNotice'), isNull);
    expect(tabAt('/rootNotice?tab=bogus'), isNull, reason: 'a tab this version does not know');
  });

  group('with the tab of the home shell built', () {
    late AppDatabase db;
    late StorageProvider storage;
    late SettingsRepository settings;
    late SettingsBloc settingsBloc;
    late UserBlockRepository blocks;
    late _Auth auth;
    late NotificationInfoRepository info;
    late NotificationStateCubit counts;
    late GoRouter router;

    setUp(() async {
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
      noticePageTabRequest.value = null;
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

    /// The app's navigation around the real notice pages: the home shell (its notifications tab built by starting on
    /// it), the notice page opened above other pages built from its route as the app builds it, and a page to read.
    Future<void> pump(WidgetTester tester) async {
      tester.view
        ..physicalSize = const Size(390, 844)
        ..devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final notifications = _Notifications();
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
      final init = InitCubit();
      final locations = RootLocationCubit();
      router = GoRouter(
        initialLocation: ScreenPaths.notice,
        routes: [
          StatefulShellRoute(
            builder: (_, _, navigator) => HomePage(showNavigationBar: false, child: navigator),
            navigatorContainerBuilder: (_, shell, children) =>
                AnimatedBranchPageView(navigationShell: shell, children: children),
            branches: [
              for (final tab in HomeTab.values)
                StatefulShellBranch(
                  routes: [
                    app_routes.AppRoute(
                      path: homeTabPath(tab),
                      builder: (_) => tab == HomeTab.notice
                          ? const NotificationPage(asTab: true)
                          : Scaffold(body: Text('tab ${tab.name}')),
                    ),
                  ],
                ),
            ],
          ),
          app_routes.AppRoute(
            path: ScreenPaths.rootNotice,
            builder: (s) => NotificationPage.fromQuery(s.uri.queryParameters),
          ),
          app_routes.AppRoute(path: ScreenPaths.threadV1, builder: (_) => const _ThreadPage()),
        ],
      );
      addTearDown(() async {
        router.dispose();
        await blockCubit.close();
        await auto.close();
        await accounts.close();
        await notifications.close();
        await init.close();
        await locations.close();
      });
      await tester.pumpWidget(
        TranslationProvider(
          child: MultiRepositoryProvider(
            providers: [
              RepositoryProvider<AuthenticationRepository>.value(value: auth),
              RepositoryProvider<NotificationInfoRepository>.value(value: info),
            ],
            child: MultiBlocProvider(
              providers: [
                BlocProvider<InitCubit>.value(value: init),
                BlocProvider<RootLocationCubit>.value(value: locations),
                BlocProvider<SettingsBloc>.value(value: settingsBloc),
                BlocProvider<UserBlockCubit>.value(value: blockCubit),
                BlocProvider<NotificationBloc>.value(value: notifications),
                BlocProvider<NotificationStateCubit>.value(value: counts),
                BlocProvider<AutoNotificationCubit>.value(value: auto),
                BlocProvider<CurrentAccountCubit>.value(value: accounts),
              ],
              child: MaterialApp.router(
                routerConfig: router,
                scaffoldMessengerKey: snackbarKey,
                builder: (_, child) => ResponsiveBreakpoints.builder(
                  breakpoints: WindowSize.values
                      .map((e) => Breakpoint(start: e.start, end: e.end, name: e.name))
                      .toList(),
                  child: child!,
                ),
              ),
            ),
          ),
        ),
      );
      await _settle(tester);
    }

    String? top() => routerTopLocation(router);

    List<String?> stack() => router.routerDelegate.navigatorKey.currentState!.widget.pages.map((p) => p.name).toList();

    /// The tab shown by the tab of the home shell ([shell]) or by the notice page opened above other pages on top of
    /// the others: hidden pages count.
    int tabOf(WidgetTester tester, {required bool shell}) => tester
        .widgetList<TabBar>(
          find.descendant(
            of: find.byWidgetPredicate((w) => w is NotificationPage && w.asTab == shell, skipOffstage: false),
            matching: find.byType(TabBar, skipOffstage: false),
            skipOffstage: false,
          ),
        )
        .last
        .controller!
        .index;

    /// A tap on a notification handing [payload] over, as the plugin does while the app runs.
    Future<void> tap(WidgetTester tester, String payload) async {
      localNoticeStream.add(payload);
      await _settle(tester);
    }

    Future<void> read(WidgetTester tester) async {
      unawaited(router.pushNamed(ScreenPaths.threadV1));
      await _settle(tester);
      expect(top(), ScreenPaths.threadV1);
    }

    /// Store [pms] and [bms] for Alice.
    Future<void> store(
      WidgetTester tester, {
      List<PersonalMessageEntity> pms = const [],
      List<BroadcastMessageEntity> bms = const [],
    }) => tester.runAsync(
      () => storage
          .saveNotification(
            uid: _alice.uid!,
            notificationGroup: NotificationGroup(
              noticeList: const [],
              personalMessageList: pms,
              broadcastMessageList: bms,
            ),
          )
          .run(),
    );

    /// The shortcut of the notices carried out on the homepage tab, as the watcher of the shortcuts carries it out
    /// ([runAppShortcut]); the home screen widget opens it as well.
    Future<void> noticeShortcut(WidgetTester tester) async {
      final context = tester.element(find.text('tab home'));
      await tester.runAsync(
        () => runAppShortcut(
          context,
          router,
          (shortcut: AppShortcut.notice, external: false),
          hasPopup: () => false,
          checkin: () {},
        ),
      );
      await _settle(tester);
    }

    testWidgets('above a thread: the page pushed for the tap opens on its tab, the tab of the home shell stays', (
      tester,
    ) async {
      await pump(tester);
      expect(tabOf(tester, shell: true), NoticePageTab.notice.index);
      await read(tester);

      await tap(tester, _payloadOf(_twoPms));
      expect(top(), ScreenPaths.rootNotice);
      expect(stack().skip(1), [ScreenPaths.threadV1, ScreenPaths.rootNotice]);
      expect(tabOf(tester, shell: false), NoticePageTab.personalMessage.index);
      expect(tabOf(tester, shell: true), NoticePageTab.notice.index, reason: 'the hidden tab is not the one opened');
      expect(noticePageTabRequest.value, isNull);
    });

    testWidgets('a notice page returned to, or on top: it shows the tab; the tab of the home shell under it does not', (
      tester,
    ) async {
      await pump(tester);
      await read(tester);
      // An older version's payload: the page opens as before.
      await tap(tester, LocalNoticeKeys.openNotificationOf(1000));
      expect(top(), ScreenPaths.rootNotice);
      expect(tabOf(tester, shell: false), NoticePageTab.notice.index);

      // Read on above it, then a broadcast message: the pages above it close and it shows the broadcast messages.
      await read(tester);
      await tap(tester, _payloadOf(_broadcast, named: true));
      expect(top(), ScreenPaths.rootNotice);
      expect(stack().skip(1), [ScreenPaths.threadV1, ScreenPaths.rootNotice]);
      expect(tabOf(tester, shell: false), NoticePageTab.broadcastMessage.index);
      expect(tabOf(tester, shell: true), NoticePageTab.notice.index);

      // On top already: it switches again.
      await tap(tester, _payloadOf(_twoPms));
      expect(stack().skip(1), [ScreenPaths.threadV1, ScreenPaths.rootNotice]);
      expect(tabOf(tester, shell: false), NoticePageTab.personalMessage.index);
      expect(tabOf(tester, shell: true), NoticePageTab.notice.index);
      expect(noticePageTabRequest.value, isNull);
    });

    testWidgets(
      'the home shell alone on another tab: its notifications tab shows the tab; an older payload leaves it',
      (
        tester,
      ) async {
        await pump(tester);
        router.go(ScreenPaths.homepage);
        await _settle(tester);
        expect(top(), ScreenPaths.homepage);

        await tap(tester, _payloadOf(_twoPms));
        expect(top(), ScreenPaths.notice);
        expect(stack(), hasLength(1), reason: 'nothing pushed');
        expect(tabOf(tester, shell: true), NoticePageTab.personalMessage.index);

        router.go(ScreenPaths.homepage);
        await _settle(tester);
        await tap(tester, LocalNoticeKeys.openNotification);
        expect(top(), ScreenPaths.notice);
        expect(tabOf(tester, shell: true), NoticePageTab.personalMessage.index, reason: 'left on the tab it showed');

        // On it already: it switches.
        await tap(tester, _payloadOf(_broadcast));
        expect(tabOf(tester, shell: true), NoticePageTab.broadcastMessage.index);
      },
    );

    testWidgets('the bell: the tab of the only kind with unread items; several kinds leave the tab as it is', (
      tester,
    ) async {
      await pump(tester);
      await read(tester);
      counts.setAll(noticeCount: 0, personalMessageCount: 2, broadcastMessageCount: 0);
      await _settle(tester, rounds: 2);
      await tester.tap(find.byType(NoticeButton));
      await _settle(tester);
      expect(top(), ScreenPaths.rootNotice);
      expect(tabOf(tester, shell: false), NoticePageTab.personalMessage.index);
      expect(tabOf(tester, shell: true), NoticePageTab.notice.index);

      // The page shows the private messages; notices come in too, and the bell of a thread read above it returns to it
      // as it is.
      await read(tester);
      counts.setAll(noticeCount: 1, personalMessageCount: 2, broadcastMessageCount: 0);
      await _settle(tester, rounds: 2);
      await tester.tap(find.byType(NoticeButton).last);
      await _settle(tester);
      expect(stack().skip(1), [ScreenPaths.threadV1, ScreenPaths.rootNotice]);
      expect(tabOf(tester, shell: false), NoticePageTab.personalMessage.index);

      // Only broadcast messages unread: the bell of the next thread opens the page there.
      await read(tester);
      counts.setAll(noticeCount: 0, personalMessageCount: 0, broadcastMessageCount: 1);
      await _settle(tester, rounds: 2);
      await tester.tap(find.byType(NoticeButton).last);
      await _settle(tester);
      expect(tabOf(tester, shell: false), NoticePageTab.broadcastMessage.index);
      expect(tabOf(tester, shell: true), NoticePageTab.notice.index);
    });

    testWidgets('the shortcut and the home screen widget: the tab of the only kind with unread items', (tester) async {
      await pump(tester);
      router.go(ScreenPaths.homepage);
      await _settle(tester);
      counts.setAll(noticeCount: 0, personalMessageCount: 0, broadcastMessageCount: 3);
      await _settle(tester, rounds: 2);
      // As the watcher of the shortcuts carries out the one of the notices (the widget opens it as well).
      final context = tester.element(find.text('tab home'));
      performAppShortcut(
        router,
        const AppShortcutNotice(),
        hasPopup: false,
        checkin: () {},
        noticeTab: noticePageTabOfUnread(context),
      );
      await _settle(tester);
      expect(top(), ScreenPaths.notice);
      expect(tabOf(tester, shell: true), NoticePageTab.broadcastMessage.index);

      // Above a thread, nothing unread: the page pushed opens on its first tab, the hidden tab stays.
      await read(tester);
      counts.setAll(noticeCount: 0, personalMessageCount: 0, broadcastMessageCount: 0);
      await _settle(tester, rounds: 2);
      expect(noticePageTabOfUnread(tester.element(find.text('thread').last)), isNull);
      performAppShortcut(router, const AppShortcutNotice(), hasPopup: false, checkin: () {});
      await _settle(tester);
      expect(top(), ScreenPaths.rootNotice);
      expect(tabOf(tester, shell: false), NoticePageTab.notice.index);
      expect(tabOf(tester, shell: true), NoticePageTab.broadcastMessage.index);
    });

    testWidgets(
      'a cold start from the shortcut or the widget, nothing counted yet: the unread items stored for the account tell '
      'the tab',
      (tester) async {
        await store(tester, pms: const [_storedPm]);
        await pump(tester);
        router.go(ScreenPaths.homepage);
        await _settle(tester);
        expect(info.countsPublished, isFalse, reason: 'no sync and no recount yet');
        expect(noticePageTabOfUnread(tester.element(find.text('tab home'))), isNull, reason: 'the counters hold none');

        await noticeShortcut(tester);
        expect(top(), ScreenPaths.notice);
        expect(tabOf(tester, shell: true), NoticePageTab.personalMessage.index);
        expect(noticePageTabRequest.value, isNull);
      },
    );

    testWidgets('counts published in this run: the counters tell the tab, whatever is stored', (tester) async {
      // Stored: only private messages unread.
      await store(tester, pms: const [_storedPm]);
      await pump(tester);
      // The page was left on the broadcast messages.
      noticePageTabRequest.value = NoticePageTab.broadcastMessage;
      await _settle(tester, rounds: 2);
      expect(tabOf(tester, shell: true), NoticePageTab.broadcastMessage.index);
      router.go(ScreenPaths.homepage);
      await _settle(tester);

      // Notices and private messages unread: the page stays on the tab it shows.
      info.updateInfo(unreadNoticeCount: 1, unreadPersonalMessageCount: 2, unreadBroadcastMessageCount: 0);
      await _settle(tester, rounds: 2);
      await noticeShortcut(tester);
      expect(top(), ScreenPaths.notice);
      expect(tabOf(tester, shell: true), NoticePageTab.broadcastMessage.index);

      // Only private messages unread, while a broadcast message is stored unread as well: the private messages.
      await store(tester, bms: const [_storedBm]);
      router.go(ScreenPaths.homepage);
      await _settle(tester);
      info.updateInfo(unreadNoticeCount: 0, unreadPersonalMessageCount: 2, unreadBroadcastMessageCount: 0);
      await _settle(tester, rounds: 2);
      await noticeShortcut(tester);
      expect(top(), ScreenPaths.notice);
      expect(tabOf(tester, shell: true), NoticePageTab.personalMessage.index);
      expect(noticePageTabRequest.value, isNull);
    });

    testWidgets('no account in use: the tap asks for a login and asks for no tab', (tester) async {
      await pump(tester);
      router.go(ScreenPaths.homepage);
      await _settle(tester);

      final result = openNoticePageForTap(
        router,
        loggedIn: false,
        hasPopup: false,
        tab: NoticePageTab.personalMessage,
      );
      expect(result.action, LocalNoticeTapAction.needLogin);
      expect(noticePageTabRequest.value, isNull, reason: 'a notice page shown after the login is not told this tab');
      await _settle(tester);
      expect(top(), ScreenPaths.homepage);
    });

    testWidgets('a dialog over the notice page in front: the tab asked for waits until the dialog is closed', (
      tester,
    ) async {
      await pump(tester);
      await read(tester);
      await tap(tester, _payloadOf(_twoPms));
      expect(top(), ScreenPaths.rootNotice);
      expect(tabOf(tester, shell: false), NoticePageTab.personalMessage.index);

      final page = tester.element(find.byWidgetPredicate((w) => w is NotificationPage && !w.asTab));
      unawaited(
        showDialog<void>(
          context: page,
          builder: (_) => const AlertDialog(content: Text('dialog')),
        ),
      );
      await _settle(tester);
      expect(find.text('dialog'), findsOneWidget);

      noticePageTabRequest.value = NoticePageTab.broadcastMessage;
      await _settle(tester);
      expect(tabOf(tester, shell: false), NoticePageTab.personalMessage.index, reason: 'the dialog is in front');
      expect(noticePageTabRequest.value, NoticePageTab.broadcastMessage);

      Navigator.of(tester.element(find.text('dialog'))).pop();
      await _settle(tester);
      expect(find.text('dialog'), findsNothing);
      expect(tabOf(tester, shell: false), NoticePageTab.broadcastMessage.index);
      expect(tabOf(tester, shell: true), NoticePageTab.notice.index);
      expect(noticePageTabRequest.value, isNull);
    });
  });
}
