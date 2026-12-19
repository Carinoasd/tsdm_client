/// The forum page offers the music wall of the music index plugin, wired as in the app:
///
/// - Once the forum loaded, the plugin is asked about the forum through the account's network client (its bare page,
///   never the whole wall); for a music board the page's menu then has the item opening the wall, and the thread
///   filter row starts with a chip that opens it, also when the answer comes after everything else on the page
///   settled (the page builds itself again for it).
/// - A forum that is no music board gets neither.
/// - The chip opens the wall of the forum.
/// - A forum that has both plugins shows both chips and both menu items, the Bangumi index's first.
///
/// The forum itself is a fake repository; the network client answers the music plugin's probe, and the Bangumi
/// index's only when a test gives it an answer (otherwise it fails as offline, which gives no entry of its own).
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
import 'package:tsdm_client/features/bgmmusic/repository/bgmmusic_repository.dart';
import 'package:tsdm_client/features/bgmmusic/repository/bgmmusic_shared.dart';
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

const _fid = 21;

String get _menu => LocaleSettings.instance.currentTranslations.bgmMusic.menu;

String get _indexMenu => LocaleSettings.instance.currentTranslations.bgmIndex.menu;

/// The plugin's bare page of a music board (index.inc.php with `embed=1`), cut to what tells it apart.
const _boardPage =
    '<!doctype html><html><body><div id="bgmmusic-app" data-api="plugin.php?id=bgmmusic:api" data-embed="1" '
    'data-frame="app" data-fid="21" data-typeid="0"></div></body></html>';

/// The forum's message for a forum that is no music board (`showmessage` with `inajax`).
const _otherPage = '<?xml version="1.0" encoding="utf-8"?>\n<root><![CDATA[not a music board]]></root>';

/// Answers the music plugin with [probe] (status, body), once [gate] (when set) completes, and the Bangumi index
/// plugin with [indexProbe] when set; anything else fails as offline. Records the music plugin's urls.
final class _PluginAdapter implements HttpClientAdapter {
  _PluginAdapter(this.probe);

  final (int, String) Function() probe;

  /// The Bangumi index plugin's answer (status, body); offline when null.
  (int, String)? indexProbe;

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
    if (url.contains('id=bgmindex') && indexProbe != null) {
      final (status, body) = indexProbe!;
      return ResponseBody.fromString(
        body,
        status,
        headers: {
          Headers.contentTypeHeader: ['application/json; charset=utf-8'],
        },
      );
    }
    if (!url.contains('id=bgmmusic')) {
      throw DioException.connectionError(requestOptions: options, reason: 'offline');
    }
    asked.add(url);
    await gate?.future;
    final (status, body) = probe();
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
    BgmMusicRepository.resetMemory();
    probe = () => (200, _boardPage);
    plugin = _PluginAdapter(() => probe());
    opened = [];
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
          path: ScreenPaths.bgmMusicWall,
          name: ScreenPaths.bgmMusicWall,
          builder: (_, state) {
            opened.add(state.uri.toString());
            return const Scaffold(body: Text('wall'));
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

  const chip = ValueKey('bgmmusic-entry-chip');

  testWidgets('a music board: the menu has the item and the filter row starts with the chip', (tester) async {
    await pumpPage(tester);
    expect(find.text('Thread 100'), findsOneWidget);
    // `mobile=no` is added by the net client to every request. The bare page is asked, not the wall.
    expect(plugin.asked, ['$bgmMusicPageUrl&fid=$_fid&embed=1&frame=app&inajax=1&mobile=no']);
    expect(find.byKey(chip), findsOneWidget);
    expect(find.descendant(of: find.byKey(chip), matching: find.text(_menu)), findsOneWidget);
    // Before the filters: nothing of the row is to its left.
    final row = tester.getRect(find.byKey(chip));
    final filter = tester.getRect(find.byType(FilterChip).first);
    expect(row.right, lessThan(filter.left));
    await openMenu(tester);
    // The forum page's items have no key of their own (`customMenuItems`): the item is found by its text, beside the
    // chip under the menu.
    expect(find.text(_menu), findsNWidgets(2));
  });

  testWidgets('a forum with both plugins: both chips and both items, the Bangumi index first', (tester) async {
    // The index's probe of a member, made the answer for this forum.
    plugin.indexProbe = (
      200,
      File('test/data/bgmindex/probe_member.json')
          .readAsStringSync()
          .replaceAll('"fid": 11', '"fid": $_fid')
          .replaceAll(
            '"11":',
            '"$_fid":',
          ),
    );
    await pumpPage(tester);
    const indexChip = ValueKey('bgmindex-entry-chip');
    expect(find.byKey(indexChip), findsOneWidget);
    expect(find.byKey(chip), findsOneWidget);
    expect(find.descendant(of: find.byKey(indexChip), matching: find.text(_indexMenu)), findsOneWidget);
    // In one row, the index's chip, the music chip right after it, then the filters.
    final index = tester.getRect(find.byKey(indexChip));
    final music = tester.getRect(find.byKey(chip));
    expect(index.right, lessThanOrEqualTo(music.left));
    expect((index.center.dy - music.center.dy).abs(), lessThan(2));
    expect(music.right, lessThanOrEqualTo(tester.getRect(find.byIcon(Icons.tune_outlined)).left));
    expect(music.right, lessThan(tester.getRect(find.byType(FilterChip).first).left));
    await openMenu(tester);
    final items = find.byType(PopupMenuItem<MenuItemId>);
    final indexItem = find.descendant(of: items, matching: find.text(_indexMenu));
    final musicItem = find.descendant(of: items, matching: find.text(_menu));
    expect(indexItem, findsOneWidget);
    expect(musicItem, findsOneWidget);
    expect(tester.getRect(indexItem).top, lessThan(tester.getRect(musicItem).top));
  });

  testWidgets('the chip opens the wall of the forum', (tester) async {
    await pumpPage(tester);
    await tester.tap(find.byKey(chip));
    await pumpFrames(tester);
    expect(opened, ['/bgmMusicWall?fid=$_fid']);
    expect(find.text('wall'), findsOneWidget);
  });

  testWidgets('the answer coming once the page is settled: the chip and the item show', (tester) async {
    // Nothing else builds the page again after the answer: the page itself must.
    plugin.gate = Completer();
    await pumpPage(tester);
    expect(plugin.asked, hasLength(1));
    expect(find.byKey(chip), findsNothing);
    plugin.gate!.complete();
    // As for the first answer: real time for the client, frames (and their clock) for the page.
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
    await pumpFrames(tester);
    expect(find.byKey(chip), findsOneWidget);
    await openMenu(tester);
    expect(find.text(_menu), findsNWidgets(2));
  });

  testWidgets('a forum that is no music board: neither the chip nor the item', (tester) async {
    probe = () => (200, _otherPage);
    await pumpPage(tester);
    expect(plugin.asked, hasLength(1));
    expect(find.byKey(chip), findsNothing);
    await openMenu(tester);
    expect(find.text(_menu), findsNothing);
    expect(find.text('Thread 100'), findsOneWidget, reason: 'the menu is open over the loaded forum');
  });

  testWidgets('a forum without the plugin: nothing, and no other forum is asked for an hour', (tester) async {
    probe = () => (200, '<root><![CDATA[插件不存在或已关闭]]></root>');
    await pumpPage(tester);
    expect(plugin.asked, hasLength(1));
    expect(find.byKey(chip), findsNothing);
    final repository = BgmMusicRepository.network(getIt.get<NetClientProvider>(), currentUid: () => 0);
    expect(await tester.runAsync(() => repository.probe(99)), isA<BgmMusicPluginAbsent>());
    expect(plugin.asked, hasLength(1), reason: 'known for the account: not asked again');
  });
}
