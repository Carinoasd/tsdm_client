/// The notification center keeps its lists on screen while a sync runs and after one failed (usability audit,
/// notify-1).
///
/// Every sync put a spinner in place of the three tabs: the automatic one (every ten minutes by default), a pull to
/// refresh, the refresh after a private message was sent, a kind marked read. The lists, where they were scrolled
/// to, the tab counters and the app bar buttons went away until it ended, and a failed sync put the retry view over
/// the lists still held. Now:
///
/// * the lists of the account in use stay, scrolled where they were, counted on the tabs, with their buttons;
/// * a failed refresh the member asked for says so, with a retry; a failed automatic sync says nothing;
/// * the pull to refresh header ends when the sync asked for does (the bloc runs it after one already running), and
///   after a while when the bloc skipped the request;
/// * the first load, its failure and the lists of another account keep their spinner and retry view.
library;

import 'dart:async';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:talker_flutter/talker_flutter.dart';
import 'package:tsdm_client/exceptions/exceptions.dart';
import 'package:tsdm_client/features/authentication/repository/authentication_repository.dart';
import 'package:tsdm_client/features/authentication/repository/models/models.dart';
import 'package:tsdm_client/features/blocking/cubit/user_block_cubit.dart';
import 'package:tsdm_client/features/blocking/repository/user_block_repository.dart';
import 'package:tsdm_client/features/home/cubit/home_cubit.dart';
import 'package:tsdm_client/features/multi_user/cubit/current_account_cubit.dart';
import 'package:tsdm_client/features/notification/bloc/auto_notification_cubit.dart';
import 'package:tsdm_client/features/notification/bloc/notification_bloc.dart';
import 'package:tsdm_client/features/notification/bloc/notification_state_cubit.dart';
import 'package:tsdm_client/features/notification/models/models.dart';
import 'package:tsdm_client/features/notification/repository/notification_info_repository.dart';
import 'package:tsdm_client/features/notification/repository/notification_repository.dart';
import 'package:tsdm_client/features/notification/view/notification_page.dart';
import 'package:tsdm_client/features/root/stream/scroll_to_top_stream.dart';
import 'package:tsdm_client/features/settings/bloc/settings_bloc.dart';
import 'package:tsdm_client/features/settings/repositories/settings_repository.dart';
import 'package:tsdm_client/i18n/strings.g.dart';
import 'package:tsdm_client/instance.dart';
import 'package:tsdm_client/shared/models/models.dart';
import 'package:tsdm_client/shared/providers/cookie_provider/cookie_provider.dart';
import 'package:tsdm_client/shared/providers/image_cache_provider/image_cache_provider.dart';
import 'package:tsdm_client/shared/providers/net_client_provider/net_client_provider.dart';
import 'package:tsdm_client/shared/providers/net_client_provider/net_error_saver.dart';
import 'package:tsdm_client/shared/providers/providers.dart';
import 'package:tsdm_client/shared/providers/storage_provider/models/database/database.dart';
import 'package:tsdm_client/shared/providers/storage_provider/storage_provider.dart';
import 'package:tsdm_client/shared/repositories/fragments_repository/fragments_repository.dart';
import 'package:tsdm_client/widgets/card/notice_card_v2.dart';
import 'package:tsdm_client/widgets/failure_view.dart';
import 'package:tsdm_client/widgets/indicator.dart';

const _alice = UserLoginInfo(username: 'Alice', uid: 1000);
const _bob = UserLoginInfo(username: 'Bob', uid: 1001);

/// The device's clock of every relative time here.
final _deviceNow = DateTime.utc(2026, 10, 23, 7);

Translations get tr => LocaleSettings.instance.currentTranslations;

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

  /// [state] with another status, the lists kept: what the bloc emits through a sync.
  void pushStatus(NotificationStatus status) => push(_state.copyWith(status: status));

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

/// Thirty unread notices of Alice, one a minute, newest first: more than a screen.
final _synced = NotificationState(
  status: NotificationStatus.success,
  ownerUid: _alice.uid,
  noticeList: [
    for (var id = 1; id <= 30; id++)
      NoticeV2(
        id: id,
        timestamp: _deviceNow.subtract(Duration(minutes: id)).millisecondsSinceEpoch ~/ 1000,
        data: 'synced notice $id',
      ),
  ],
);

Finder _card(int id) => find.byKey(ValueKey('notice-card-$id'));

/// The number of unread notices on the tab.
Finder _counter(int n) => find.descendant(of: find.byType(TabBar), matching: find.text('$n'));

/// The pull to refresh header while its refresh runs.
Finder _refreshing() => find.byType(RefreshProgressIndicator);

/// Rounds of [_settle] for the header to spring to its trigger offset and refresh, or to fold away once it ended.
const _headerRounds = 20;

final Finder _list = find.descendant(of: find.byType(ListView), matching: find.byType(Scrollable)).first;

double _offset(WidgetTester tester) => tester.state<ScrollableState>(_list).position.pixels;

/// The app bar buttons that act on the lists.
const _listButtons = ['notice-search', 'notice-unread-filter', 'notice-mark-all-read'];

void main() {
  late AppDatabase db;
  late StorageProvider storage;
  late SettingsRepository settings;
  late SettingsBloc settingsBloc;
  late UserBlockRepository blocks;
  late _Auth auth;
  late NotificationInfoRepository info;
  late NotificationStateCubit counts;

  setUpAll(() async {
    talker = TalkerFlutter.init(settings: TalkerSettings(enabled: false));
    await LocaleSettings.setLocale(AppLocale.en);
  });

  setUp(() async {
    notificationCardClock = () => _deviceNow;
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
    notificationCardClock = DateTime.now;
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

  /// The notice page with Alice in use, first loading, then showing [state] when given.
  Future<_Notifications> open(WidgetTester tester, {NotificationState? state, bool asTab = false}) async {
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
    final router = GoRouter(
      routes: [
        GoRoute(
          path: '/',
          builder: (_, _) => NotificationPage(asTab: asTab),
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
            child: MaterialApp.router(routerConfig: router),
          ),
        ),
      ),
    );
    await _settle(tester);
    if (state != null) {
      notifications.push(state);
      await _settle(tester);
    }
    return notifications;
  }

  /// Pull the list in view down past the header's trigger and let it go: the header springs back to its trigger
  /// offset, then refreshes.
  Future<void> pull(WidgetTester tester) async {
    final gesture = await tester.startGesture(tester.getCenter(_card(1)));
    for (var i = 0; i < 20; i++) {
      await gesture.moveBy(const Offset(0, 20));
      await tester.pump(const Duration(milliseconds: 16));
    }
    await gesture.up();
    await _settle(tester, rounds: _headerRounds);
  }

  testWidgets('a sync keeps the lists where they were scrolled, the tab counter and the app bar buttons', (
    tester,
  ) async {
    final notifications = await open(tester, state: _synced);
    tester.state<ScrollableState>(_list).position.jumpTo(600);
    await _settle(tester);
    final offset = _offset(tester);
    expect(offset, 600, reason: 'scrolled down the list');
    expect(_counter(30), findsOneWidget);

    // The automatic sync (or the refresh after a private message was sent, or a kind marked read): loading, then
    // the lists of the sync; another one that fails.
    for (final status in [
      NotificationStatus.loading,
      NotificationStatus.success,
      NotificationStatus.loading,
      NotificationStatus.failure,
    ]) {
      notifications.pushStatus(status);
      await _settle(tester);
      expect(find.byType(CenteredCircularIndicator), findsNothing, reason: '$status: no spinner over the lists');
      expect(find.byType(FailureView), findsNothing, reason: '$status: the lists held stay readable');
      expect(find.byType(NoticeCardV2), findsWidgets, reason: '$status');
      expect(_offset(tester), offset, reason: '$status: still where it was scrolled to');
      expect(_counter(30), findsOneWidget, reason: '$status: the tab counter stays');
      for (final key in _listButtons) {
        expect(find.byKey(ValueKey(key)), findsOneWidget, reason: '$status: $key stays');
      }
    }
    expect(find.byType(SnackBar), findsNothing, reason: 'a failed automatic sync says nothing');
    expect(notifications.events.whereType<NotificationUpdateAllRequested>(), isEmpty);
  });

  testWidgets('a pull to refresh ends with the sync; a failure says so with a retry, the lists kept', (tester) async {
    final notifications = await open(tester, state: _synced);
    final requests = notifications.events.whereType<NotificationUpdateAllRequested>();

    await pull(tester);
    expect(requests.map((e) => e.bypassGate), [true], reason: 'a refresh the member asked for');
    expect(_refreshing(), findsOneWidget);
    notifications.pushStatus(NotificationStatus.loading);
    await _settle(tester);
    expect(_refreshing(), findsOneWidget, reason: 'the sync still runs');
    expect(_card(1), findsOneWidget);

    // The request of the sync failed: the last one that failed tells why.
    getIt.get<NetErrorSaver>().save('HTTP 503', failure: HttpRequestFailedException(503));
    notifications.pushStatus(NotificationStatus.failure);
    await _settle(tester, rounds: _headerRounds);
    expect(_refreshing(), findsNothing, reason: 'the header ended with the sync');
    expect(_card(1), findsOneWidget, reason: 'the lists held stay');
    expect(find.byType(FailureView), findsNothing);
    expect(
      find.text(tr.loadState.refreshFailed(reason: tr.loadState.failure.server.title)),
      findsOneWidget,
      reason: 'the failure is told, with its reason',
    );

    await tester.tap(find.widgetWithText(SnackBarAction, tr.general.retry));
    await _settle(tester);
    expect(requests.map((e) => e.bypassGate), [true, true], reason: 'the retry asks again');
    notifications.pushStatus(NotificationStatus.loading);
    await _settle(tester);
    notifications.pushStatus(NotificationStatus.success);
    await _settle(tester, rounds: _headerRounds);
    expect(find.byType(SnackBar), findsNothing, reason: 'the retry succeeded');

    // A pull that succeeds: the header ends, nothing is said.
    await pull(tester);
    expect(requests, hasLength(3));
    expect(_refreshing(), findsOneWidget);
    notifications.pushStatus(NotificationStatus.loading);
    await _settle(tester);
    notifications.pushStatus(NotificationStatus.success);
    await _settle(tester, rounds: _headerRounds);
    expect(_refreshing(), findsNothing, reason: 'the header ended with the sync');
    expect(find.byType(SnackBar), findsNothing);

    // The automatic sync failing afterwards says nothing.
    notifications.pushStatus(NotificationStatus.loading);
    await _settle(tester);
    notifications.pushStatus(NotificationStatus.failure);
    await _settle(tester);
    expect(find.byType(SnackBar), findsNothing);
    expect(_card(1), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('a pull to refresh the bloc says nothing about still ends', (tester) async {
    final notifications = await open(tester, state: _synced);
    final requests = notifications.events.whereType<NotificationUpdateAllRequested>();

    // Skipped without a state (no account in use yet for the bloc): nothing ends the header but its time limit.
    await pull(tester);
    expect(requests, hasLength(1));
    await tester.pump(const Duration(seconds: 5));
    expect(_refreshing(), findsOneWidget);
    await tester.pump(const Duration(seconds: 30));
    await _settle(tester, rounds: _headerRounds);
    expect(_refreshing(), findsNothing, reason: 'the header ended after its time limit');
    // Nothing is pending any more: an automatic sync failing later says nothing.
    notifications.pushStatus(NotificationStatus.loading);
    await _settle(tester);
    notifications.pushStatus(NotificationStatus.failure);
    await _settle(tester);
    expect(find.byType(SnackBar), findsNothing);

    // Pulled while the automatic sync runs: the bloc waits for it, longer than the header does. The header ends, and
    // the end of the sync still tells the member who asked.
    notifications.pushStatus(NotificationStatus.loading);
    await _settle(tester);
    await pull(tester);
    expect(requests, hasLength(2));
    await tester.pump(const Duration(seconds: 35));
    await _settle(tester, rounds: _headerRounds);
    expect(_refreshing(), findsNothing, reason: 'the header ended after its time limit');
    notifications.pushStatus(NotificationStatus.failure);
    await _settle(tester);
    expect(find.widgetWithText(SnackBarAction, tr.general.retry), findsOneWidget);
    expect(_card(1), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('pulled while another sync runs: the header and what is told follow the sync asked for', (tester) async {
    final notifications = await open(tester, state: _synced);
    final requests = notifications.events.whereType<NotificationUpdateAllRequested>();

    // The automatic sync runs: the bloc runs the refresh asked for once it ended (it waits for it).
    notifications.pushStatus(NotificationStatus.loading);
    await _settle(tester);
    await pull(tester);
    expect(requests.map((e) => e.bypassGate), [true]);
    notifications.pushStatus(NotificationStatus.failure);
    await _settle(tester);
    expect(find.byType(SnackBar), findsNothing, reason: 'the automatic sync failed, not the refresh asked for');
    expect(_refreshing(), findsOneWidget, reason: 'the refresh asked for has not run yet');

    // The refresh asked for runs, and fails: told, the header ends.
    notifications.pushStatus(NotificationStatus.loading);
    await _settle(tester);
    expect(_refreshing(), findsOneWidget);
    notifications.pushStatus(NotificationStatus.failure);
    await _settle(tester, rounds: _headerRounds);
    expect(_refreshing(), findsNothing, reason: 'the header ended with the sync asked for');
    expect(find.widgetWithText(SnackBarAction, tr.general.retry), findsOneWidget);
    expect(_card(1), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('a double tap on the tab refreshes the list at top, not while a sync runs', (tester) async {
    final notifications = await open(tester, state: _synced, asTab: true);
    final requests = notifications.events.whereType<NotificationUpdateAllRequested>();

    notifications.pushStatus(NotificationStatus.loading);
    await _settle(tester);
    scrollToTopStream.add(ScrollToTopEvent(HomeTab.notice.index));
    await _settle(tester, rounds: _headerRounds);
    expect(requests, isEmpty, reason: 'a sync is running');

    notifications.pushStatus(NotificationStatus.failure);
    await _settle(tester);
    scrollToTopStream.add(ScrollToTopEvent(HomeTab.notice.index));
    await _settle(tester, rounds: _headerRounds);
    expect(requests, hasLength(1), reason: 'the lists that failed to sync are refreshed');
    expect(_refreshing(), findsOneWidget);
    notifications.pushStatus(NotificationStatus.loading);
    await _settle(tester);
    notifications.pushStatus(NotificationStatus.success);
    await _settle(tester, rounds: _headerRounds);
    expect(_refreshing(), findsNothing);
    expect(find.byType(SnackBar), findsNothing);
  });

  testWidgets('the first load, its failure and the lists of another account keep their views', (tester) async {
    final notifications = await open(tester);
    expect(find.byType(CenteredCircularIndicator), findsOneWidget, reason: 'the first load');
    expect(find.byType(NoticeCardV2), findsNothing);
    for (final key in _listButtons) {
      expect(find.byKey(ValueKey(key)), findsNothing, reason: 'the first load: $key');
    }

    notifications.pushStatus(NotificationStatus.failure);
    await _settle(tester);
    expect(find.byKey(failureRetryKey), findsOneWidget, reason: 'nothing held to show: the retry view');
    expect(find.byType(SnackBar), findsNothing);

    // The lists of Bob while Alice is in use (switched, her lists not in yet): never shown, nor counted.
    for (final status in [NotificationStatus.success, NotificationStatus.loading, NotificationStatus.failure]) {
      notifications.push(_synced.copyWith(ownerUid: _bob.uid, status: status));
      await _settle(tester);
      expect(find.byType(CenteredCircularIndicator), findsOneWidget, reason: '$status: another account');
      expect(find.byType(NoticeCardV2), findsNothing, reason: '$status');
      expect(find.byType(FailureView), findsNothing, reason: '$status');
      expect(_counter(30), findsNothing, reason: "$status: Bob's notices are not counted on Alice's tabs");
      for (final key in _listButtons) {
        expect(find.byKey(ValueKey(key)), findsNothing, reason: '$status: $key');
      }
    }

    // Her lists come.
    notifications.push(_synced);
    await _settle(tester);
    expect(_card(1), findsOneWidget);
    expect(_counter(30), findsOneWidget);
  });
}
