/// The forum page's menu offers the search limited to the forum under its own name (搜索本版), in the menu's first
/// group with the page's own actions; the app wide search item further down searches the whole site again.
///
/// The forum itself is a fake repository; the network client answers the index plugin's probe only.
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

Translations get t => LocaleSettings.instance.currentTranslations;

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

  Future<void> pumpPage(WidgetTester tester) async {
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
          builder: (_, _) => const ForumPage(fid: '$_fid'),
        ),
        GoRoute(
          path: ScreenPaths.search,
          name: ScreenPaths.search,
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

  /// The texts of the open menu's rows from the top, a divider as `-`.
  List<String> menuRows(WidgetTester tester) => [
    for (final e in tester.widgetList<Widget>(
      find.byWidgetPredicate((w) => w is PopupMenuItem<MenuItemId> || w is PopupMenuDivider),
    ))
      if (e is PopupMenuItem<MenuItemId>)
        tester.widget<Text>(find.descendant(of: find.byWidget(e), matching: find.byType(Text)).first).data!
      else
        '-',
  ];

  testWidgets('the forum search is named for the forum and sits in the first group', (tester) async {
    await pumpPage(tester);
    await openMenu(tester);
    final rows = menuRows(tester);
    final group = rows.sublist(0, rows.indexOf('-'));
    expect(group, contains(t.forumPage.searchHere));
    expect(group, contains(t.networkList.actionRefresh), reason: 'the group of the page actions');
    // The app wide search is still there, under its own name, further down.
    expect(rows.indexOf(t.searchPage.title), greaterThan(rows.indexOf('-')));
    expect(find.byKey(const ValueKey('menu-item-forum-search-here')), findsOneWidget);
  });

  testWidgets('the forum search searches the forum', (tester) async {
    await pumpPage(tester);
    await openMenu(tester);
    await tester.tap(find.text(t.forumPage.searchHere));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
    expect(opened, ['/search?fid=$_fid']);
  });

  testWidgets('the app wide search searches the whole site', (tester) async {
    await pumpPage(tester);
    await openMenu(tester);
    await tester.tap(find.text(t.searchPage.title));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
    expect(opened, ['/search']);
  });

  test('every language names the forum search apart from the app wide one', () {
    for (final locale in AppLocale.values) {
      final tr = locale.translations;
      expect(tr.forumPage.searchHere, isNot(tr.searchPage.title), reason: locale.languageTag);
    }
  });
}
