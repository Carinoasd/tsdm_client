/// The thread page lists the floors of the thread's starter in one tap, says so while one author's floors are listed,
/// and tags the starter's floors (usability review of v1.69.0, improvement 5).
///
/// Before, the filter hid in the menu of a floor ("only this author"): the starter's first floor had to be found
/// first, nothing on screen said that floors were left out, and taking the filter off took a floor's menu again.
///
/// * The page menu offers "only the thread starter" when the starter is known; the same place lists every author's
///   floors again while one author's are listed (also when a floor's menu picked another author).
/// * While one author's floors are listed, a pill in the row under the title says whose and lists every author's
///   floors again in one tap; gone once every author's floors are listed.
/// * The starter's floors carry a 樓主 tag, nobody else's; also on a later page of the forum's app API, whose answer
///   names the thread's author although the first floor is not on the page.
/// * A web page opened on a later page does not tell the starter: no menu item and no tag, rather than a guess. While
///   one author's floors are listed there, the menu still offers every author's floors again.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:talker_flutter/talker_flutter.dart';
import 'package:tsdm_client/constants/url.dart';
import 'package:tsdm_client/features/authentication/repository/authentication_repository.dart';
import 'package:tsdm_client/features/blocking/cubit/user_block_cubit.dart';
import 'package:tsdm_client/features/blocking/repository/user_block_repository.dart';
import 'package:tsdm_client/features/blocking/utils/thread_author_cache.dart';
import 'package:tsdm_client/features/favorite/repository/favorite_repository.dart';
import 'package:tsdm_client/features/notification/bloc/notification_bloc.dart';
import 'package:tsdm_client/features/notification/bloc/notification_state_cubit.dart';
import 'package:tsdm_client/features/notification/repository/notification_info_repository.dart';
import 'package:tsdm_client/features/reading_progress/cubit/reading_progress_cubit.dart';
import 'package:tsdm_client/features/reading_progress/repository/reading_progress_store.dart';
import 'package:tsdm_client/features/settings/bloc/settings_bloc.dart';
import 'package:tsdm_client/features/settings/repositories/settings_repository.dart';
import 'package:tsdm_client/features/thread/v1/bloc/thread_bloc.dart';
import 'package:tsdm_client/features/thread/v1/view/thread_page.dart';
import 'package:tsdm_client/features/thread/v1/widgets/post_list.dart';
import 'package:tsdm_client/features/thread_visit_history/bloc/thread_visit_history_bloc.dart';
import 'package:tsdm_client/features/thread_visit_history/repository/thread_visit_history_repository.dart';
import 'package:tsdm_client/features/tsdmapp/tsdmapp_api.dart';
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
import 'package:tsdm_client/widgets/list_app_bar/menu_item_id.dart';

const _alice = UserLoginInfo(username: 'Alice', uid: 1000);
const _tid = 7000;

/// The thread of the recorded structured answers; its second page does not hold the first floor, and the answer names
/// the thread's author (`thread.authorid` 7, who wrote floors 11 and 18 of that page).
const _apiTid = 1120;

/// Floors of a page of the web pages.
const _ppp = 6;

int _pidOf(int floor) => 9800000 + floor;

/// Bob started the thread and wrote the odd floors; Alice wrote the even ones.
({String name, int uid}) _authorOf(int floor) => floor.isOdd ? (name: 'Bob', uid: 1001) : (name: 'Alice', uid: 1000);

/// The forum: web pages of a thread of [pageCount] pages, or the recorded structured answers ([api]). A page asked
/// with `authorid` holds that author's floors only, as the forum's does.
final class _Forum implements HttpClientAdapter {
  /// The query of every thread page asked.
  final asked = <Map<String, String>>[];

  bool api = false;

  int pageCount = 1;

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    final query = options.uri.queryParameters;
    if (query.containsKey('tid')) {
      asked.add(query);
    }
    await Future<void>.delayed(const Duration(milliseconds: 60));
    final page = int.tryParse(query['page'] ?? '') ?? 1;
    final author = int.tryParse(query['authorid'] ?? '');
    if (api) {
      final json =
          jsonDecode(File('test/data/tsdmapp/thread_v3_long_p${page.clamp(1, 2)}.json').readAsStringSync())
              as Map<String, dynamic>;
      json['uid'] = _alice.uid;
      return ResponseBody.fromString(
        jsonEncode(json),
        200,
        headers: {
          Headers.contentTypeHeader: ['application/json; charset=utf-8'],
        },
      );
    }
    final floors = [
      for (var i = (page.clamp(1, pageCount) - 1) * _ppp + 1; i <= page.clamp(1, pageCount) * _ppp; i++)
        if (author == null || _authorOf(i).uid == author) i,
    ];
    final pager =
        '<div class="pg">${[for (var i = 1; i <= pageCount; i++) i == page ? '<strong>$i</strong>' : '<a href="forum.php?mod=viewthread&tid=$_tid&page=$i">$i</a>'].join()}'
        '<label><input type="text" name="custompage"/><span title="共 $pageCount 页"> / $pageCount 页</span></label></div>';
    return ResponseBody.fromString(
      '''
<html><head><link rel="canonical" href="forum.php?mod=viewthread&tid=$_tid" /></head><body>
${pageCount > 1 ? pager : ''}
<div id="postlist"><table><tr><td><span class="xi1">100</span><span class="xi1">${pageCount * _ppp - 1}</span></td></tr></table>
<h1 class="ts"><span id="thread_subject">Thread title</span></h1><div class="bm">
${[for (final floor in floors) _floor(floor)].join('\n')}
</div></div>
</body></html>''',
      200,
      headers: {
        Headers.contentTypeHeader: ['text/html; charset=utf-8'],
      },
    );
  }

  @override
  void close({bool force = false}) {}
}

String _floor(int floor) {
  final pid = _pidOf(floor);
  final author = _authorOf(floor);
  return '''
<div id="post_$pid"><table><tbody><tr>
<td class="pls"></td>
<td class="plc"><div class="pi"><strong><a href="forum.php?mod=redirect&goto=findpost&pid=$pid"><em>$floor</em></a>
</strong><div class="authi"><a href="home.php?mod=space&amp;uid=${author.uid}" class="xi2">${author.name}</a></div></div>
<div class="pct"><div class="pcb"><div class="t_f" id="postmessage_$pid">floor $floor text
</div></div></div></td>
</tr></tbody></table></div>''';
}

/// Every image request fails at once.
final class _NoImages implements HttpClientAdapter {
  @override
  Future<ResponseBody> fetch(RequestOptions options, Stream<Uint8List>? requestStream, Future<void>? cancelFuture) =>
      throw DioException.connectionError(requestOptions: options, reason: 'offline');

  @override
  void close({bool force = false}) {}
}

final class _Notifications extends Fake implements NotificationBloc {
  @override
  void add(NotificationEvent event) {}

  @override
  NotificationState get state => const NotificationState(status: NotificationStatus.success);

  @override
  Stream<NotificationState> get stream => const Stream.empty();

  @override
  bool get isClosed => false;

  @override
  Future<void> close() async {}
}

void main() {
  late AppDatabase db;
  late StorageProvider storage;
  late SettingsRepository settings;
  late SettingsBloc settingsBloc;
  late _Forum forum;

  setUpAll(() async {
    talker = TalkerFlutter.init(settings: TalkerSettings(enabled: false));
    await LocaleSettings.setLocale(AppLocale.zhTw);
  });

  setUp(() async {
    TsdmAppApi.reset();
    db = AppDatabase(NativeDatabase.memory());
    storage = StorageProvider(db, {}, {});
    settings = SettingsRepository(storage);
    forum = _Forum();
    getIt
      ..registerSingleton<StorageProvider>(storage)
      ..registerSingleton<SettingsRepository>(settings)
      ..registerSingleton<NetErrorSaver>(NetErrorSaver())
      ..registerSingleton<CookieProvider>(CookieProvider.buildEmpty())
      ..registerFactory<CookieProvider>(CookieProvider.buildEmpty, instanceName: ServiceKeys.empty)
      ..registerFactory<NetClientProvider>(
        () => NetClientProvider.buildNoCookie(dio: Dio(BaseOptions(baseUrl: baseUrl))..httpClientAdapter = forum),
      )
      ..registerSingleton<ImageCacheProvider>(
        ImageCacheProvider(NetClientProvider.buildNoCookie(dio: Dio()..httpClientAdapter = _NoImages())),
      );
    await settings.init();
    await settings.setValue(SettingsKeys.collapseAppBarWhenScroll, false);
    settingsBloc = SettingsBloc(settingsRepository: settings, fragmentsRepository: FragmentsRepository());
    ThreadAuthorCache.clear();
  });

  tearDown(() async {
    await settingsBloc.close();
    await getIt.get<ImageCacheProvider>().dispose();
    await getIt.reset();
    await settings.dispose();
    await db.close();
  });

  Future<void> settle(WidgetTester tester) async {
    for (var i = 0; i < 6; i++) {
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 40)));
      await tester.pump(const Duration(milliseconds: 100));
    }
  }

  Future<void> pumpThread(WidgetTester tester, {int tid = _tid, String pageNumber = '1'}) async {
    // Tall enough for every floor of a page to be built.
    tester.view
      ..physicalSize = const Size(800, 4000)
      ..devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final auth = AuthenticationRepository(user: _alice);
    final blocks = UserBlockRepository(storage);
    final info = NotificationInfoRepository();
    final counts = NotificationStateCubit(info);
    final cubit = UserBlockCubit(repository: blocks, currentUid: () => _alice.uid, authStatus: auth.status);
    final progress = ReadingProgressCubit(store: MemoryReadingProgressStore(), uid: _alice.uid);
    final history = ThreadVisitHistoryBloc(ThreadVisitHistoryRepo(storage));
    final router = GoRouter(
      routes: [
        GoRoute(
          path: '/',
          builder: (_, _) => const Scaffold(body: Text('the list')),
          routes: [
            GoRoute(
              path: 'thread',
              builder: (_, _) => ThreadPage(
                threadID: '$tid',
                findPostID: null,
                pageNumber: pageNumber,
                overrideReverseOrder: false,
                overrideWithExactOrder: null,
              ),
            ),
          ],
        ),
      ],
    );
    addTearDown(() async {
      router.dispose();
      await cubit.close();
      await progress.close();
      await history.close();
      await info.dispose();
      await counts.close();
      await blocks.dispose();
      await auth.dispose();
    });
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
    await tester.pumpWidget(
      TranslationProvider(
        child: RepositoryProvider<AuthenticationRepository>.value(
          value: auth,
          child: MultiRepositoryProvider(
            providers: [RepositoryProvider<FavoriteRepository>(create: (_) => FavoriteRepository())],
            child: MultiBlocProvider(
              providers: [
                BlocProvider<SettingsBloc>.value(value: settingsBloc),
                BlocProvider<UserBlockCubit>.value(value: cubit),
                BlocProvider<NotificationBloc>.value(value: _Notifications()),
                BlocProvider<NotificationStateCubit>.value(value: counts),
                BlocProvider<ReadingProgressCubit>.value(value: progress),
                BlocProvider<ThreadVisitHistoryBloc>.value(value: history),
              ],
              child: MaterialApp.router(routerConfig: router, scaffoldMessengerKey: snackbarKey),
            ),
          ),
        ),
      ),
    );
    unawaited(router.push('/thread'));
    await settle(tester);
  }

  Future<void> leave(WidgetTester tester) async {
    await tester.binding.handlePopRoute();
    await settle(tester);
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 3));
  }

  ThreadState threadState(WidgetTester tester) =>
      BlocProvider.of<ThreadBloc>(tester.element(find.byType(PostList))).state;

  /// The floors listed, by their numbers.
  List<int?> floors(WidgetTester tester) => [for (final post in threadState(tester).postList) post.postFloor];

  final menuItem = find.byKey(const ValueKey('menu-item-author-filter'));
  final pill = find.byKey(const ValueKey('thread-author-filter-pill'));
  Finder starterTag(int floor) => find.byKey(ValueKey('thread-starter-${_pidOf(floor)}'));

  /// Frames are counted, not settled: a floor's image placeholder of the recorded answers never settles.
  Future<void> openMenu(WidgetTester tester) async {
    await tester.tap(find.byType(PopupMenuButton<MenuItemId>));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
  }

  Future<void> closeMenu(WidgetTester tester) async {
    Navigator.of(tester.element(find.byKey(const ValueKey('menu-item-refresh')))).pop();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
  }

  testWidgets("the menu lists the starter's floors; the pill and the menu list every author's again", (tester) async {
    await pumpThread(tester);
    expect(floors(tester), [1, 2, 3, 4, 5, 6]);
    expect(pill, findsNothing, reason: "every author's floors: nothing to say");

    await openMenu(tester);
    expect(find.descendant(of: menuItem, matching: find.text(t.threadPage.onlyStarter)), findsOneWidget);
    await tester.tap(menuItem);
    await settle(tester);

    expect(forum.asked.last['authorid'], '1001', reason: 'Bob, who started the thread');
    expect(floors(tester), [1, 3, 5]);
    expect(threadState(tester).onlyVisibleUid, '1001');
    expect(find.descendant(of: pill, matching: find.text(t.threadPage.onlyStarter)), findsOneWidget);

    // The same place of the menu now lists every author's floors.
    await openMenu(tester);
    expect(find.descendant(of: menuItem, matching: find.text(t.postCard.viewAllAuthors)), findsOneWidget);
    expect(find.text(t.threadPage.onlyStarter), findsOneWidget, reason: 'the pill only, not the menu');
    await closeMenu(tester);

    // One tap on the pill.
    await tester.tap(pill);
    await settle(tester);
    expect(forum.asked.last.containsKey('authorid'), isFalse);
    expect(floors(tester), [1, 2, 3, 4, 5, 6]);
    expect(threadState(tester).onlyVisibleUid, isNull);
    expect(pill, findsNothing);

    // And by the menu.
    await openMenu(tester);
    await tester.tap(menuItem);
    await settle(tester);
    expect(floors(tester), [1, 3, 5]);
    await openMenu(tester);
    await tester.tap(menuItem);
    await settle(tester);
    expect(forum.asked.last.containsKey('authorid'), isFalse);
    expect(floors(tester), [1, 2, 3, 4, 5, 6]);
    await leave(tester);
  });

  testWidgets("another author picked by a floor's menu: the pill says so and lists every author again", (
    tester,
  ) async {
    await pumpThread(tester);
    BlocProvider.of<ThreadBloc>(tester.element(find.byType(PostList))).add(const ThreadOnlyViewAuthorRequested('1000'));
    await settle(tester);
    expect(floors(tester), [2, 4, 6]);
    expect(find.descendant(of: pill, matching: find.text(t.postCard.onlyViewAuthor)), findsOneWidget);
    expect(find.descendant(of: pill, matching: find.text(t.threadPage.onlyStarter)), findsNothing);

    await openMenu(tester);
    expect(find.descendant(of: menuItem, matching: find.text(t.postCard.viewAllAuthors)), findsOneWidget);
    await tester.tap(menuItem);
    await settle(tester);
    expect(floors(tester), [1, 2, 3, 4, 5, 6]);
    expect(pill, findsNothing);
    await leave(tester);
  });

  testWidgets("the starter's floors carry the tag, nobody else's", (tester) async {
    await pumpThread(tester);
    for (final floor in [1, 3, 5]) {
      expect(starterTag(floor), findsOneWidget, reason: "floor $floor is Bob's");
      expect(find.descendant(of: starterTag(floor), matching: find.text(t.postCard.threadStarter)), findsOneWidget);
    }
    for (final floor in [2, 4, 6]) {
      expect(starterTag(floor), findsNothing, reason: "floor $floor is Alice's");
    }
    await leave(tester);
  });

  testWidgets('a web page opened on a later page does not tell the starter: no item, no tag', (tester) async {
    forum.pageCount = 2;
    await pumpThread(tester, pageNumber: '2');
    expect(floors(tester), [7, 8, 9, 10, 11, 12]);
    for (final floor in [7, 8, 9, 10, 11, 12]) {
      expect(starterTag(floor), findsNothing);
    }
    await openMenu(tester);
    expect(menuItem, findsNothing);
    await closeMenu(tester);
    await leave(tester);
  });

  testWidgets("one author's floors with the starter not known: the menu and the pill still list every author's", (
    tester,
  ) async {
    forum.pageCount = 2;
    await pumpThread(tester, pageNumber: '2');
    BlocProvider.of<ThreadBloc>(tester.element(find.byType(PostList))).add(const ThreadOnlyViewAuthorRequested('1000'));
    await settle(tester);
    expect(floors(tester), [8, 10, 12]);
    expect(ThreadAuthorCache.authorOf('$_tid'), isNull, reason: 'nothing on the way told who started the thread');
    expect(find.descendant(of: pill, matching: find.text(t.postCard.onlyViewAuthor)), findsOneWidget);

    // The only way out of the filter in the page menu, whoever's floors are listed.
    await openMenu(tester);
    expect(find.descendant(of: menuItem, matching: find.text(t.postCard.viewAllAuthors)), findsOneWidget);
    await tester.tap(menuItem);
    await settle(tester);
    expect(forum.asked.last.containsKey('authorid'), isFalse);
    expect(threadState(tester).onlyVisibleUid, isNull);
    expect(floors(tester), [7, 8, 9, 10, 11, 12]);
    expect(pill, findsNothing);
    await leave(tester);
  });

  testWidgets("a later page of the app API names the thread's author: its floors tagged, the item offered", (
    tester,
  ) async {
    forum.api = true;
    await pumpThread(tester, tid: _apiTid, pageNumber: '2');
    final posts = threadState(tester).postList;
    expect(posts.any((e) => e.postFloor == 1), isFalse, reason: 'the first floor is not on the page');
    final starters = [
      for (final post in posts)
        if (post.author.uid == '7') post.postID,
    ];
    expect(starters, hasLength(2));
    for (final post in posts) {
      expect(
        find.byKey(ValueKey('thread-starter-${post.postID}')),
        post.author.uid == '7' ? findsOneWidget : findsNothing,
        reason: 'floor ${post.postFloor} by ${post.author.uid}',
      );
    }
    await openMenu(tester);
    await tester.tap(menuItem);
    await settle(tester);
    expect(forum.asked.last['authorid'], '7');
    await leave(tester);
  });
}
