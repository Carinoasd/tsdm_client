/// The member's homepage starts with the row of the forums the account pinned and visited lately (the same row as
/// on the forums tab): the app opens on the homepage, and a member's homepage has no forum entries.
///
/// - A member with such forums: the row above the homepage's cards, a tap opens the forum.
/// - A member without any: nothing, no room taken.
/// - A member while the homepage loads or failed to load: the row stays, it does not flash in and out.
/// - A guest: no row (the guest homepage lists the forums), even with forums visited as a guest.
/// - An account whose stored session expired, served the guest homepage: no row either, the page lists the forums.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:dio/dio.dart';
import 'package:drift/native.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:talker_flutter/talker_flutter.dart';
import 'package:tsdm_client/constants/url.dart';
import 'package:tsdm_client/exceptions/exceptions.dart';
import 'package:tsdm_client/features/authentication/repository/authentication_repository.dart';
import 'package:tsdm_client/features/authentication/repository/models/models.dart';
import 'package:tsdm_client/features/blocking/cubit/user_block_cubit.dart';
import 'package:tsdm_client/features/blocking/repository/user_block_repository.dart';
import 'package:tsdm_client/features/checkin/bloc/checkin_bloc.dart';
import 'package:tsdm_client/features/checkin/repository/checkin_repository.dart';
import 'package:tsdm_client/features/forum/utils/frequent_forums.dart';
import 'package:tsdm_client/features/forum/widgets/frequent_forums_bar.dart';
import 'package:tsdm_client/features/home/cubit/home_cubit.dart';
import 'package:tsdm_client/features/homepage/bloc/homepage_bloc.dart';
import 'package:tsdm_client/features/homepage/repository/guide_feed.dart';
import 'package:tsdm_client/features/homepage/view/homepage_page.dart';
import 'package:tsdm_client/features/homepage/widgets/home_dashboard.dart';
import 'package:tsdm_client/features/notification/bloc/notification_bloc.dart';
import 'package:tsdm_client/features/notification/bloc/notification_state_cubit.dart';
import 'package:tsdm_client/features/notification/repository/notification_info_repository.dart';
import 'package:tsdm_client/features/profile/repository/profile_repository.dart';
import 'package:tsdm_client/features/settings/bloc/settings_bloc.dart';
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
import 'package:tsdm_client/shared/providers/storage_provider/saved_answer_store.dart';
import 'package:tsdm_client/shared/providers/storage_provider/storage_provider.dart';
import 'package:tsdm_client/shared/repositories/forum_home_repository/forum_home_repository.dart';
import 'package:tsdm_client/shared/repositories/fragments_repository/fragments_repository.dart';

const _dir = 'test/data/tsdmapp';

/// A fixture answer, its member renamed ([_neutral]).
Map<String, dynamic> _json(String name) =>
    _neutral(jsonDecode(File('$_dir/$name').readAsStringSync()))! as Map<String, dynamic>;

/// speak of a neutral account.
final _fixtureMember =
    (jsonDecode(File('$_dir/index_v5_member.json').readAsStringSync()) as Map<String, dynamic>)['user']
        as Map<String, dynamic>;
final _fixtureUid = _fixtureMember['uid'] as int;
final _fixtureName = _fixtureMember['username'] as String;

/// [value] with the member of the fixtures replaced by Alice (uid 4242).
Object? _neutral(Object? value) => switch (value) {
  final Map<String, dynamic> m => {
    for (final MapEntry(:key, value: v) in m.entries)
      key: (key == 'uid' || key == 'authorid') && '$v' == '$_fixtureUid' ? (v is String ? '4242' : 4242) : _neutral(v),
  },
  final List<dynamic> l => [for (final e in l) _neutral(e)],
  final String s => s.replaceAll(_fixtureName, 'alice').replaceAll(RegExp('uid=$_fixtureUid\\b'), 'uid=4242'),
  _ => value,
};

/// The homepage answer of the member (Alice, uid 4242), lean, with [changes] on top.
Map<String, dynamic> _index([Map<String, Object?> changes = const {}]) => {
  ...(_json('index_v5_member.json')..remove('document')),
  ...changes,
};

const _alice = UserLoginInfo(uid: 4242, username: 'alice');

/// The forum: the homepage ([index], held while [hold] is pending, failing while [offline]), the guide, the profile
/// of the member.
final class _Forum implements HttpClientAdapter {
  Map<String, dynamic> Function() index = _index;
  Completer<void>? hold;
  bool offline = false;
  final requests = <Uri>[];

  Iterable<Uri> get homepage =>
      requests.where((e) => e.pathSegments.lastOrNull == 'forum.php' && e.queryParameters['mod'] == null);

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    final uri = options.uri;
    requests.add(uri);
    final q = uri.queryParameters;
    final isHome = uri.pathSegments.lastOrNull == 'forum.php' && q['mod'] == null;
    if (isHome && hold != null) {
      await hold!.future;
    }
    if (offline) {
      throw DioException.connectionError(requestOptions: options, reason: 'offline');
    }
    final body = switch (uri.pathSegments.lastOrNull) {
      'forum.php' when q['mod'] == 'guide' => _json('guide_v7_index.json'),
      'forum.php' when q['mod'] == null => index(),
      'home.php' when q['mod'] == 'space' => _json('profile_v4_self.json'),
      _ => '',
    };
    return ResponseBody.fromString(
      body is String ? body : jsonEncode(body),
      200,
      headers: {
        Headers.contentTypeHeader: [if (body is String) 'text/html; charset=utf-8' else 'application/json'],
      },
    );
  }

  @override
  void close({bool force = false}) {}
}

/// Authentication with the current account the test sets: a page served to an account verifies it.
final class _Auth extends Fake implements AuthenticationRepository {
  _Auth(this.currentUser);

  @override
  UserLoginInfo? currentUser;

  @override
  int identityEpoch = 0;

  final _controller = StreamController<AuthStatus>.broadcast(sync: true);

  @override
  Stream<AuthStatus> get status => _controller.stream;

  @override
  AuthStatus? get latestStatus => null;

  /// The account named by the cookie and the settings while [currentUser] is not verified (an expired session).
  int? storedUid;

  @override
  int? get effectiveCurrentUid => currentUser?.uid ?? storedUid;

  @override
  UserLoginInfo? get effectiveCurrentUser => currentUser;

  @override
  AsyncVoidEither loginWithServedUser(UserLoginInfo? user, {required bool guest, int? fetchedAs, int? epoch}) =>
      AsyncVoidEither(() async {
        currentUser = guest ? null : user;
        return rightVoid();
      });

  Future<void> close() => _controller.close();
}

/// Notification bloc that only records the events (the homepage asks for an update once the fresh page shows).
final class _Notifications extends Fake implements NotificationBloc {
  final events = <NotificationEvent>[];
  final _controller = StreamController<NotificationState>.broadcast(sync: true);

  @override
  NotificationState get state => const NotificationState(status: NotificationStatus.success);

  @override
  Stream<NotificationState> get stream => _controller.stream;

  @override
  void add(NotificationEvent event) => events.add(event);

  @override
  bool get isClosed => false;

  @override
  Future<void> close() => _controller.close();
}

/// Images are not part of these tests.
final class _NoImages implements HttpClientAdapter {
  @override
  Future<ResponseBody> fetch(RequestOptions options, Stream<Uint8List>? requestStream, Future<void>? cancelFuture) =>
      throw DioException.connectionError(requestOptions: options, reason: 'offline');

  @override
  void close({bool force = false}) {}
}

void main() {
  setUpAll(() async {
    talker = TalkerFlutter.init(settings: TalkerSettings(enabled: false));
    await LocaleSettings.setLocale(AppLocale.en);
  });

  late Directory tmp;
  late SavedAnswerStore store;
  late AppDatabase db;
  late StorageProvider storage;
  late SettingsRepository settings;
  late SettingsBloc settingsBloc;
  late CookieProvider cookie;
  late _Forum forum;
  late _Auth auth;
  late ForumHomeRepository forumHome;
  late GuideFeed guide;
  late UserBlockRepository blocks;
  late NotificationInfoRepository info;
  late NotificationStateCubit counts;
  var open = true;
  late List<String> opened;

  setUp(() async {
    TsdmAppApi.reset();
    tmp = Directory.systemTemp.createTempSync('tsdm_home_layout_');
    open = true;
    opened = [];
    store = SavedAnswerStore(directory: () async => open ? tmp : throw StateError('over'), now: DateTime.now);
    db = AppDatabase(NativeDatabase.memory());
    storage = StorageProvider(db, {}, {});
    settings = SettingsRepository(storage);
    cookie = CookieProvider(_alice, {});
    forum = _Forum()..index = () => _index({'slides': <Object?>[]});
    getIt
      ..registerSingleton<StorageProvider>(storage)
      ..registerSingleton<SettingsRepository>(settings)
      ..registerSingleton<NetErrorSaver>(NetErrorSaver())
      ..registerSingleton<CookieProvider>(cookie)
      ..registerFactory<CookieProvider>(CookieProvider.buildEmpty, instanceName: ServiceKeys.empty)
      ..registerFactory<NetClientProvider>(
        () => NetClientProvider.build(dio: Dio(BaseOptions(baseUrl: baseUrl))..httpClientAdapter = forum),
      )
      ..registerSingleton<ImageCacheProvider>(
        ImageCacheProvider(NetClientProvider.buildNoCookie(dio: Dio()..httpClientAdapter = _NoImages())),
      );
    await settings.init();
    await settings.setValue(SettingsKeys.loginUsername, _alice.username!);
    await settings.setValue(SettingsKeys.loginUid, _alice.uid!);
    auth = _Auth(null);
    forumHome = ForumHomeRepository(savedAnswers: store);
    guide = GuideFeed(savedAnswers: store);
    blocks = UserBlockRepository(storage);
    info = NotificationInfoRepository();
    counts = NotificationStateCubit(info);
    settingsBloc = SettingsBloc(settingsRepository: settings, fragmentsRepository: FragmentsRepository());
  });
  tearDown(() async {
    open = false;
    // Bounded: a test that failed leaves what it waits for pending.
    await Future.wait([forumHome.dailyRewardsDone, store.pendingWrites]).timeout(
      const Duration(seconds: 5),
      onTimeout: () => const [],
    );
    await settingsBloc.close();
    await counts.close();
    await info.dispose();
    await blocks.dispose();
    await forumHome.dispose();
    await auth.close();
    await getIt.get<ImageCacheProvider>().dispose();
    await getIt.reset();
    await settings.dispose();
    await db.close();
    tmp.deleteSync(recursive: true);
  });

  /// The homepage's state, null before the page is built.
  HomepageStatus? status(WidgetTester tester) {
    final page = find.byType(Scaffold);
    return page.evaluate().isEmpty ? null : tester.element(page.first).read<HomepageBloc>().state.status;
  }

  /// Frames of the fake clock with turns of real time between them (the saved answers and the database work on real
  /// time) until [done], however long a slow machine takes; the bound only ends a test where it never comes.
  Future<void> settleUntil(WidgetTester tester, bool Function() done) async {
    for (var turn = 0; turn < 300 && !done(); turn++) {
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
      await tester.pump(const Duration(milliseconds: 50));
    }
    expect(done(), isTrue, reason: 'the page did not get there');
    // The frames that show what was reached.
    await tester.pump(const Duration(milliseconds: 50));
    await tester.pump(const Duration(milliseconds: 50));
  }

  /// The homepage, once it asked the forum and its state is [until] (a state it may pass through before it asked,
  /// as a guest's `needLogin`, does not count).
  Future<void> openHomepage(WidgetTester tester, {required HomepageStatus until, double width = 384}) async {
    tester.view
      ..physicalSize = Size(width, 2400)
      ..devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final home = HomeCubit();
    final checkin = CheckinBloc(
      checkinRepository: CheckinRepository(storageProvider: storage),
      authenticationRepository: auth,
      settingsRepository: settings,
    );
    final blockCubit = UserBlockCubit(
      repository: blocks,
      currentUid: () => auth.currentUser?.uid,
      authStatus: auth.status,
      retryDelays: const [],
    );
    final notifications = _Notifications();
    addTearDown(() async {
      await notifications.close();
      await blockCubit.close();
      await home.close();
      await checkin.close();
    });
    final router = GoRouter(
      routes: [
        GoRoute(path: '/', builder: (_, _) => const HomepagePage()),
        GoRoute(
          path: ScreenPaths.forum,
          name: ScreenPaths.forum,
          builder: (_, state) {
            opened.add(state.pathParameters['fid']!);
            return const Scaffold(body: Text('forum page'));
          },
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
            RepositoryProvider<ForumHomeRepository>.value(value: forumHome),
            RepositoryProvider<GuideFeed>.value(value: guide),
            RepositoryProvider<ProfileRepository>(create: (_) => ProfileRepository()),
          ],
          child: MultiBlocProvider(
            providers: [
              BlocProvider<SettingsBloc>.value(value: settingsBloc),
              BlocProvider<UserBlockCubit>.value(value: blockCubit),
              BlocProvider<NotificationBloc>.value(value: notifications),
              BlocProvider<NotificationStateCubit>.value(value: counts),
              BlocProvider<HomeCubit>.value(value: home),
              BlocProvider<CheckinBloc>.value(value: checkin),
            ],
            child: MaterialApp.router(routerConfig: router),
          ),
        ),
      ),
    );
    await settleUntil(tester, () => forum.homepage.isNotEmpty && status(tester) == until);
  }

  Future<void> drain(WidgetTester tester) async {
    var drained = false;
    unawaited(Future.wait([forumHome.dailyRewardsDone, store.pendingWrites]).then((_) => drained = true));
    for (var i = 0; i < 250 && !drained; i++) {
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
      await tester.pump();
    }
  }

  const forumA = FrequentForum(fid: 6, name: 'Forum A');
  const forumB = FrequentForum(fid: 7, name: 'Forum B');
  final bar = find.byType(FrequentForumsBar);

  testWidgets('a member with pinned and visited forums: the row tops the homepage', (tester) async {
    await tester.runAsync(() async {
      await frequentForumsStore().togglePin(_alice.uid, forumA);
      await frequentForumsStore().visit(_alice.uid, forumB);
    });
    await openHomepage(tester, until: HomepageStatus.success);
    expect(find.byType(HomeGreetingCard), findsOneWidget);
    expect(bar, findsOneWidget);
    expect(find.widgetWithText(ActionChip, 'Forum A'), findsOneWidget);
    expect(find.widgetWithText(ActionChip, 'Forum B'), findsOneWidget);
    // Above the cards of the homepage, right under the app bar.
    expect(tester.getRect(bar).bottom, lessThanOrEqualTo(tester.getTopLeft(find.byType(HomeGreetingCard)).dy));
    expect(tester.getTopLeft(bar).dy, tester.getBottomLeft(find.byType(AppBar)).dy);
    expect(tester.takeException(), isNull);
    await drain(tester);
  });

  testWidgets('a tap on a forum of the row opens it', (tester) async {
    await tester.runAsync(() => frequentForumsStore().visit(_alice.uid, forumB));
    await openHomepage(tester, until: HomepageStatus.success);
    await tester.tap(find.widgetWithText(ActionChip, 'Forum B'));
    await settleUntil(tester, () => opened.isNotEmpty);
    expect(opened, ['7']);
    await drain(tester);
  });

  testWidgets('a member without any: nothing, no room taken', (tester) async {
    await openHomepage(tester, until: HomepageStatus.success);
    expect(find.byType(HomeGreetingCard), findsOneWidget);
    expect(find.descendant(of: find.byType(FrequentForumsBar), matching: find.byType(ActionChip)), findsNothing);
    if (bar.evaluate().isNotEmpty) {
      expect(tester.getSize(bar).height, 0);
    }
    await drain(tester);
  });

  testWidgets('a member while the homepage loads, and once it failed: the row stays', (tester) async {
    await tester.runAsync(() => frequentForumsStore().togglePin(_alice.uid, forumA));
    auth.currentUser = _alice;
    forum
      ..hold = Completer<void>()
      ..offline = true;
    await openHomepage(tester, until: HomepageStatus.loading);
    expect(status(tester), HomepageStatus.loading);
    expect(find.widgetWithText(ActionChip, 'Forum A'), findsOneWidget);
    forum.hold!.complete();
    await settleUntil(tester, () => status(tester) == HomepageStatus.failure);
    expect(status(tester), HomepageStatus.failure);
    expect(find.widgetWithText(ActionChip, 'Forum A'), findsOneWidget);
    await drain(tester);
  });

  testWidgets('an expired session served the guest homepage: no row, the page lists the forums', (tester) async {
    await tester.runAsync(() => frequentForumsStore().togglePin(_alice.uid, forumA));
    auth.storedUid = _alice.uid;
    forum.index = () => _json('index_v5_guest.json');
    await openHomepage(tester, until: HomepageStatus.needLogin);
    expect(auth.effectiveCurrentUid, _alice.uid);
    expect(status(tester), HomepageStatus.needLogin);
    expect(bar, findsNothing);
    expect(find.widgetWithText(ActionChip, 'Forum A'), findsNothing);
    await drain(tester);
  });

  testWidgets('a guest: no row, even with forums visited as a guest', (tester) async {
    await tester.runAsync(() async {
      await settings.setValue(SettingsKeys.loginUsername, '');
      await settings.setValue(SettingsKeys.loginUid, 0);
      await frequentForumsStore().visit(null, forumA);
    });
    forum.index = () => _json('index_v5_guest.json');
    await openHomepage(tester, until: HomepageStatus.needLogin);
    expect(status(tester), HomepageStatus.needLogin);
    expect(bar, findsNothing);
    expect(find.widgetWithText(ActionChip, 'Forum A'), findsNothing);
    await drain(tester);
  });
}
