/// The forum page shows its entry to the poster wall of the Bangumi index plugin where it is seen, under one name:
///
/// - For an indexed forum the thread filter row starts with a chip opening the wall (before the row's lead icon and
///   the filters), also when the plugin's answer comes after the page settled; a forum whose index is not enabled has
///   no chip.
/// - The chip and the menu item carry the thread type the forum page is filtered by (`typeid`), as the plugin's own
///   button on the web page does; unfiltered, none.
/// - The chip, the menu item and the wall's page title share one name.
///
/// The forum itself is a fake repository; the network client answers the plugin's probe only.
library;

import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fpdart/fpdart.dart' show right;
import 'package:go_router/go_router.dart';
import 'package:talker_flutter/talker_flutter.dart';
import 'package:tsdm_client/exceptions/exceptions.dart';
import 'package:tsdm_client/features/authentication/repository/authentication_repository.dart';
import 'package:tsdm_client/features/authentication/repository/models/models.dart';
import 'package:tsdm_client/features/bgmindex/repository/bgmindex_repository.dart';
import 'package:tsdm_client/features/blocking/cubit/user_block_cubit.dart';
import 'package:tsdm_client/features/blocking/repository/user_block_repository.dart';
import 'package:tsdm_client/features/forum/models/models.dart';
import 'package:tsdm_client/features/forum/repository/forum_repository.dart';
import 'package:tsdm_client/features/forum/utils/forum_page_api.dart';
import 'package:tsdm_client/features/forum/utils/forum_page_parser.dart';
import 'package:tsdm_client/features/forum/view/forum_page.dart';
import 'package:tsdm_client/features/moderate/repository/moderate_repository.dart';
import 'package:tsdm_client/features/notification/bloc/notification_bloc.dart';
import 'package:tsdm_client/features/notification/bloc/notification_state_cubit.dart';
import 'package:tsdm_client/features/notification/repository/notification_info_repository.dart';
import 'package:tsdm_client/features/notification/repository/notification_repository.dart';
import 'package:tsdm_client/features/settings/bloc/settings_bloc.dart';
import 'package:tsdm_client/features/settings/repositories/settings_repository.dart';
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
import 'package:tsdm_client/shared/repositories/fragments_repository/fragments_repository.dart';
import 'package:tsdm_client/widgets/list_app_bar/menu_item_id.dart';

const _fid = 11;

String get _menu => LocaleSettings.instance.currentTranslations.bgmIndex.menu;

/// The wall's item in the open menu of the page (the filter row's chip has the same text).
Finder get _menuItem => find.descendant(of: find.byType(PopupMenuItem<MenuItemId>), matching: find.text(_menu));

/// Answers the index plugin with [probe] (status, body), once [gate] (when set) completes; anything else fails as
/// offline. Records the plugin's urls.
final class _PluginAdapter implements HttpClientAdapter {
  _PluginAdapter(this.probe);

  final (int, String) Function() probe;

  /// Holds the plugin's answer until completed.
  Completer<void>? gate;

  final asked = <String>[];

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    final url = options.uri.toString();
    if (!url.contains('id=bgmindex')) {
      throw DioException.connectionError(requestOptions: options, reason: 'offline');
    }
    asked.add(url);
    await gate?.future;
    final (status, body) = probe();
    return ResponseBody.fromString(
      body,
      status,
      headers: {
        Headers.contentTypeHeader: ['application/json; charset=utf-8'],
      },
    );
  }

  @override
  void close({bool force = false}) {}
}

/// A guest: no moderator check.
final class _Auth extends AuthenticationRepository {
  final _statuses = StreamController<AuthStatus>.broadcast();

  @override
  int? get effectiveCurrentUid => null;

  @override
  Stream<AuthStatus> get status => _statuses.stream;

  @override
  Future<void> dispose() async {
    await _statuses.close();
  }
}

/// The forum: one page, one thread.
final class _Forum implements ForumRepository {
  @override
  AsyncEither<ForumPageData> fetchForum({required String fid, required FilterState filterState, int pageNumber = 1}) =>
      AsyncEither(
        () async => right<AppException, ForumPageData>(
          forumPageFromApi({
            'ok': 1,
            'api': 1,
            'uid': 0,
            'type': 'forum',
            'schema': 2,
            'page': 1,
            'pages': 1,
            'forum': {'fid': _fid, 'name': 'Forum'},
            'threads': [
              {
                'tid': 100,
                'fid': _fid,
                'subject': 'Thread 100',
                'author': 'Alice',
                'authorid': 1000,
                'dateline': 1700000000,
                'lastpost': 1700000000,
                'lastposter': 'Bob',
                'lastposterid': 1001,
                'replies': 1,
                'views': 10,
                'displayorder': 0,
              },
            ],
            'subforums': <Object>[],
          }, fid),
        ),
      );

  @override
  AsyncEither<ForumGroup?> fetchForumGroup(String gid) => throw UnimplementedError();
}

void main() {
  setUpAll(() async {
    talker = TalkerFlutter.init(settings: TalkerSettings(enabled: false));
    await LocaleSettings.setLocale(AppLocale.zhCn);
  });

  late AppDatabase db;
  late SettingsRepository settings;
  late _PluginAdapter plugin;
  late (int, String) Function() probe;
  late List<String> opened;

  setUp(() async {
    ModerateRepository.resetModeratorCache();
    BgmIndexRepository.resetMemory();
    opened = [];
    probe = () => (200, File('test/data/bgmindex/probe_member.json').readAsStringSync());
    plugin = _PluginAdapter(() => probe());
    db = AppDatabase(NativeDatabase.memory());
    final storage = StorageProvider(db, {}, {});
    settings = SettingsRepository(storage);
    getIt
      ..registerSingleton<StorageProvider>(storage)
      ..registerSingleton<SettingsRepository>(settings)
      ..registerSingleton<CookieProvider>(CookieProvider.buildEmpty())
      ..registerSingleton<NetErrorSaver>(NetErrorSaver())
      ..registerFactory<CookieProvider>(CookieProvider.buildEmpty, instanceName: ServiceKeys.empty)
      ..registerFactory<NetClientProvider>(
        () => NetClientProvider.buildNoCookie(dio: Dio()..httpClientAdapter = plugin),
      )
      ..registerSingleton<ImageCacheProvider>(
        ImageCacheProvider(NetClientProvider.buildNoCookie(dio: Dio()..httpClientAdapter = plugin)),
      );
    await settings.init();
    // The list alone, without the detail pane of the wide windows.
    await settings.setValue(SettingsKeys.twoPaneLayout, false);
  });
  tearDown(() async {
    await getIt.get<ImageCacheProvider>().dispose();
    await getIt.reset();
    await settings.dispose();
    await db.close();
  });

  /// `pumpAndSettle` never returns while a refresh indicator animates.
  Future<void> pumpFrames(WidgetTester tester) async {
    for (var i = 0; i < 12; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
    await tester.pump();
  }

  Future<void> pumpPage(WidgetTester tester, {FilterType? threadType}) async {
    tester.view
      ..physicalSize = const Size(400, 800)
      ..devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final auth = _Auth();
    addTearDown(auth.dispose);
    final storage = getIt.get<StorageProvider>();
    final blocks = UserBlockCubit(
      repository: UserBlockRepository(storage),
      currentUid: () => null,
      authStatus: auth.status,
    );
    addTearDown(blocks.close);
    await tester.runAsync(() async {
      for (var i = 0; i < 50 && !blocks.state.isKnown; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 20));
      }
    });
    final router = GoRouter(
      routes: [
        GoRoute(
          path: '/',
          builder: (_, _) => ForumPage(fid: '$_fid', threadType: threadType),
        ),
        GoRoute(
          path: ScreenPaths.bgmIndexWall,
          name: ScreenPaths.bgmIndexWall,
          builder: (_, state) {
            opened.add(state.uri.toString());
            return const SizedBox();
          },
        ),
      ],
    );
    addTearDown(router.dispose);
    await tester.pumpWidget(
      TranslationProvider(
        child: MultiRepositoryProvider(
          providers: [
            RepositoryProvider<ForumRepository>.value(value: _Forum()),
            RepositoryProvider<AuthenticationRepository>.value(value: auth),
            RepositoryProvider<FragmentsRepository>(create: (_) => FragmentsRepository()),
            RepositoryProvider<NotificationRepository>(create: (_) => NotificationRepository()),
            RepositoryProvider<NotificationInfoRepository>(create: (_) => NotificationInfoRepository()),
          ],
          child: MultiBlocProvider(
            providers: [
              BlocProvider<UserBlockCubit>.value(value: blocks),
              BlocProvider<SettingsBloc>(
                create: (ctx) => SettingsBloc(
                  settingsRepository: settings,
                  fragmentsRepository: RepositoryProvider.of<FragmentsRepository>(ctx),
                ),
              ),
              BlocProvider<NotificationStateCubit>(
                create: (ctx) => NotificationStateCubit(RepositoryProvider.of<NotificationInfoRepository>(ctx)),
              ),
              BlocProvider<NotificationBloc>(
                create: (ctx) => NotificationBloc(
                  notificationRepository: RepositoryProvider.of<NotificationRepository>(ctx),
                  infoRepository: RepositoryProvider.of<NotificationInfoRepository>(ctx),
                  authRepo: auth,
                  storageProvider: getIt.get<StorageProvider>(),
                ),
              ),
            ],
            child: MaterialApp.router(routerConfig: router),
          ),
        ),
      ),
    );
    await pumpFrames(tester);
    // The probe's answer goes through the real network client.
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
    await pumpFrames(tester);
  }

  /// Open the page's menu.
  Future<void> openMenu(WidgetTester tester) async {
    await tester.tap(find.byType(PopupMenuButton<MenuItemId>));
    // Pumped, not settled: the page keeps frames coming.
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
  }

  const chip = ValueKey('bgmindex-entry-chip');

  testWidgets('an indexed forum: the filter row starts with the chip, named as the menu item', (tester) async {
    await pumpPage(tester);
    expect(find.text('Thread 100'), findsOneWidget);
    expect(find.byKey(chip), findsOneWidget);
    expect(find.descendant(of: find.byKey(chip), matching: find.text(_menu)), findsOneWidget);
    // First in the row: left of the row's lead icon and of every filter chip.
    final chipRight = tester.getRect(find.byKey(chip)).right;
    expect(chipRight, lessThanOrEqualTo(tester.getRect(find.byIcon(Icons.tune_outlined)).left));
    expect(chipRight, lessThan(tester.getRect(find.byType(FilterChip).first).left));
    // Same row.
    expect(
      (tester.getCenter(find.byKey(chip)).dy - tester.getCenter(find.byIcon(Icons.tune_outlined)).dy).abs(),
      lessThan(2),
    );
    await openMenu(tester);
    expect(_menuItem, findsOneWidget);
  });

  testWidgets('the chip opens the wall of the forum, without a thread type when none is chosen', (tester) async {
    await pumpPage(tester);
    await tester.tap(find.byKey(chip));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
    expect(opened, ['/bgmIndexWall/$_fid']);
  });

  testWidgets('filtered by a thread type: the chip and the menu item carry it', (tester) async {
    await pumpPage(
      tester,
      threadType: const FilterType(name: 'Type', typeID: '7'),
    );
    expect(find.byKey(chip), findsOneWidget);
    await tester.tap(find.byKey(chip));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
    expect(opened, ['/bgmIndexWall/$_fid?typeid=7']);
    // Back to the forum, then its menu.
    tester.state<NavigatorState>(find.byType(Navigator).first).pop();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
    await openMenu(tester);
    await tester.tap(_menuItem);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
    expect(opened, ['/bgmIndexWall/$_fid?typeid=7', '/bgmIndexWall/$_fid?typeid=7']);
  });

  testWidgets('the answer coming once the page is settled: the chip shows', (tester) async {
    // Nothing else builds the page again after the answer: the page itself must.
    plugin.gate = Completer();
    await pumpPage(tester);
    expect(find.byKey(chip), findsNothing);
    plugin.gate!.complete();
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
    await pumpFrames(tester);
    expect(find.byKey(chip), findsOneWidget);
  });

  testWidgets('a forum whose index is not enabled: no chip, no item', (tester) async {
    probe = () => (404, '{"error":"forum_disabled"}');
    await pumpPage(tester);
    expect(plugin.asked, hasLength(1));
    expect(find.text('Thread 100'), findsOneWidget);
    expect(find.byKey(chip), findsNothing);
    await openMenu(tester);
    expect(_menuItem, findsNothing);
  });

  test('one name: the menu item and the chip are named as the wall page', () {
    for (final locale in AppLocale.values) {
      final tr = locale.translations;
      expect(tr.bgmIndex.menu, tr.bgmIndex.wall.title, reason: locale.languageTag);
    }
  });
}
