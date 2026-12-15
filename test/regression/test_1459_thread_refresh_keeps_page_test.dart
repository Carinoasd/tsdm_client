/// The reader's own refresh of a thread stays where the reading is (usability audit, item read-1).
///
/// The refresh of the page menu, F5 or Ctrl+R and the app bar's refresh loaded the first page whatever page was being
/// read: the floors on screen were replaced by the start of the thread, and a second later that start was kept as
/// where the reading stopped, so the place was lost for the next visit as well.
///
/// * On a later page the refresh loads that page again: the page in view (not the first one, nor the last one
///   loaded), in the order and for the author asked before, with the floor that was at the top of the list at the top
///   again. The place kept is still that floor.
/// * The page in view is the page of the floor at the top of the list, also while the app bar tells another one (a
///   page read on to after a refresh that failed) and while the page loads again (the key held).
/// * A refresh that fails puts the floors back at that floor.
/// * On the first page the refresh is what it was; so it is after a change of order that failed, when no floor of
///   that order is on screen: the page read before was a page of the other order.
/// * Floors read on from the start of the thread stay so through the refresh (the thread is taken off the read later
///   list at its last floor); floors jumped to do not become so.
/// * The same with the structured answers of the forum's app API as with web pages.
/// * A thread the forum answers with a notice (no permission to read it, a banned account) or with its login prompt
///   shows the page loading while it loads again, as the floors do, and that answer once the forum answered: not the
///   answer of before told as the answer of a reload that has none yet. A reload that fails tells its own failure,
///   with the retry, not the answer of before; so it does when a notice answered the next page of floors on screen:
///   those floors do not come back. (A thread deleted or under review is answered with HTTP 404: a load that fails.)
///   The retry of such a reload asks what the reload asked (the page in view), also when pages past the one read had
///   been loaded (for the search) before the notice.
/// * New replies asked at the end of the thread and answered with the notice of the forum's app API: the notice alone,
///   the pages read kept, nothing more to load, and no "no new replies" under it.
library;

import 'dart:async';
import 'dart:convert';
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
import 'package:tsdm_client/features/blocking/cubit/user_block_cubit.dart';
import 'package:tsdm_client/features/blocking/repository/user_block_repository.dart';
import 'package:tsdm_client/features/blocking/utils/thread_author_cache.dart';
import 'package:tsdm_client/features/favorite/repository/favorite_repository.dart';
import 'package:tsdm_client/features/jump_page/cubit/jump_page_cubit.dart';
import 'package:tsdm_client/features/keyboard/widgets/keyboard_page_actions.dart';
import 'package:tsdm_client/features/keyboard/widgets/keyboard_shortcuts_host.dart';
import 'package:tsdm_client/features/need_login/view/need_login_page.dart';
import 'package:tsdm_client/features/notification/bloc/notification_bloc.dart';
import 'package:tsdm_client/features/notification/bloc/notification_state_cubit.dart';
import 'package:tsdm_client/features/notification/repository/notification_info_repository.dart';
import 'package:tsdm_client/features/read_later/cubit/read_later_cubit.dart';
import 'package:tsdm_client/features/reading_progress/cubit/reading_progress_cubit.dart';
import 'package:tsdm_client/features/reading_progress/models/reading_progress.dart';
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
import 'package:tsdm_client/widgets/card/post_card/post_card.dart';
import 'package:tsdm_client/widgets/failure_view.dart';
import 'package:tsdm_client/widgets/indicator.dart';
import 'package:tsdm_client/widgets/list_app_bar/list_app_bar.dart';
import 'package:tsdm_client/widgets/list_app_bar/menu_item_id.dart';

const _alice = UserLoginInfo(username: 'Alice', uid: 1000);
const _tid = 7000;

/// Floors on a page of the thread served as web pages, and its pages unless a test asks for more
/// ([_Forum.threadPages]).
const _ppp = 10;
const _pages = 3;

/// The thread of the recorded structured answers (`thread_v3_long_p1.json`, `thread_v3_long_p2.json`).
const _apiTid = 1120;

int _pidOf(int floor) => 9700000 + floor;

/// How long the forum takes to answer: longer than a frame, as the real one does, so the page shows that it is
/// loading (the floors are gone meanwhile) before the answer comes.
const _latency = Duration(milliseconds: 150);

/// The forum: a thread of [threadPages] pages of [_ppp] floors served as web pages; a link to a floor (`findpost`)
/// is answered with the page of that floor, where the forum's redirect leads. Records the thread pages asked.
final class _Forum implements HttpClientAdapter {
  /// The pages of the thread.
  int threadPages = _pages;

  /// The query of every thread page asked, in the order asked.
  final asked = <Map<String, String>>[];

  /// No network while set: every request fails.
  bool failing = false;

  /// The body answered to the query of a request instead of the web pages (the structured answers), when set.
  String Function(Map<String, String> query)? api;

  /// What the forum answers instead of the thread while set: its notice page with this sentence.
  String? notice;

  /// What the forum answers instead of the thread while set: its login prompt (a guest, or logged out meanwhile).
  bool loginPrompt = false;

  /// The page of each request in [asked]; 0 for a link to a floor, which names no page.
  List<int> get pages => [
    for (final query in asked) query['goto'] == 'findpost' ? 0 : int.tryParse(query['page'] ?? '') ?? 1,
  ];

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    final query = options.uri.queryParameters;
    final findPost = query['goto'] == 'findpost';
    if (query['mod'] == 'viewthread' || findPost) {
      asked.add(query);
    }
    await Future<void>.delayed(_latency);
    if (failing) {
      throw DioException.connectionError(requestOptions: options, reason: 'offline');
    }
    if (loginPrompt) {
      return ResponseBody.fromString(
        '<html><body><div id="messagetext"><p>Login-2c3d</p></div><div id="messagelogin"></div></body></html>',
        200,
        headers: {
          Headers.contentTypeHeader: ['text/html; charset=utf-8'],
        },
      );
    }
    if (notice case final notice?) {
      return ResponseBody.fromString(
        '<html><body><div id="messagetext" class="alert_error"><p>$notice</p></div></body></html>',
        200,
        headers: {
          Headers.contentTypeHeader: ['text/html; charset=utf-8'],
        },
      );
    }
    if (api case final api?) {
      return ResponseBody.fromString(
        api(query),
        200,
        headers: {
          Headers.contentTypeHeader: ['application/json; charset=utf-8'],
        },
      );
    }
    final page = findPost
        ? ((int.tryParse(query['pid'] ?? '') ?? _pidOf(1)) - _pidOf(1)) ~/ _ppp + 1
        : int.tryParse(query['page'] ?? '') ?? 1;
    return ResponseBody.fromString(
      _threadPage(page, threadPages),
      200,
      headers: {
        Headers.contentTypeHeader: ['text/html; charset=utf-8'],
      },
    );
  }

  @override
  void close({bool force = false}) {}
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

String _floor(int floor) {
  final pid = _pidOf(floor);
  return '''
<div id="post_$pid"><table><tbody><tr>
<td class="pls"></td>
<td class="plc"><div class="pi"><strong><a href="forum.php?mod=redirect&goto=findpost&pid=$pid"><em>$floor</em></a>
</strong><div class="authi"><a href="home.php?mod=space&amp;uid=1001" class="xi2">Bob</a></div></div>
<div class="pct"><div class="pcb"><div class="t_f" id="postmessage_$pid">floor $floor text<br />${'line<br />' * 6}
</div></div></div></td>
</tr></tbody></table></div>''';
}

/// Page [page] of the thread of [pages] pages, [_ppp] floors each.
String _threadPage(int page, int pages) {
  final pager =
      '<div class="pg">${[
        for (var i = 1; i <= pages; i++) i == page ? '<strong>$i</strong>' : '<a href="forum.php?mod=viewthread&tid=$_tid&page=$i">$i</a>',
      ].join()}<label><input type="text" name="custompage"/><span title="共 $pages 页"> / $pages 页</span></label></div>';
  return '''
<html><head><link rel="canonical" href="forum.php?mod=viewthread&tid=$_tid" /></head><body>
$pager
<div id="postlist"><table><tr><td><span class="xi1">100</span><span class="xi1">${pages * _ppp - 1}</span></td></tr></table>
<h1 class="ts"><span id="thread_subject">Thread title</span></h1><div class="bm">
${[for (var f = (page - 1) * _ppp + 1; f <= page * _ppp; f++) _floor(f)].join('\n')}
</div></div>
</body></html>''';
}

/// The recorded structured answer of page [page] of thread [_apiTid] (its pages 1 and 2), as served to Alice; the
/// thread ends with its second page here.
String _apiPage(int page) {
  final json =
      jsonDecode(File('test/data/tsdmapp/thread_v3_long_p${page == 2 ? 2 : 1}.json').readAsStringSync())
          as Map<String, dynamic>;
  json['uid'] = _alice.uid;
  json['pages'] = 2;
  return jsonEncode(json);
}

void main() {
  late AppDatabase db;
  late StorageProvider storage;
  late SettingsRepository settings;
  late SettingsBloc settingsBloc;
  late _Forum forum;
  late MemoryReadingProgressStore store;

  setUpAll(() async {
    talker = TalkerFlutter.init(settings: TalkerSettings(enabled: false));
    await LocaleSettings.setLocale(AppLocale.zhTw);
  });

  setUp(() async {
    TsdmAppApi.reset();
    // F5 reaches the page whatever machine runs the test.
    KeyboardShortcutsHost.enabledOverride = true;
    db = AppDatabase(NativeDatabase.memory());
    storage = StorageProvider(db, {}, {});
    settings = SettingsRepository(storage);
    forum = _Forum();
    store = MemoryReadingProgressStore();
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
    // The app bar stays while reading on, so its menu is at hand wherever the list is.
    await settings.setValue(SettingsKeys.collapseAppBarWhenScroll, false);
    settingsBloc = SettingsBloc(settingsRepository: settings, fragmentsRepository: FragmentsRepository());
    ThreadAuthorCache.clear();
  });

  tearDown(() async {
    KeyboardShortcutsHost.enabledOverride = null;
    await settingsBloc.close();
    await getIt.get<ImageCacheProvider>().dispose();
    await getIt.reset();
    await settings.dispose();
    await db.close();
  });

  /// Let the requests (real futures) and the frames they cause finish.
  Future<void> settle(WidgetTester tester) async {
    for (var i = 0; i < 6; i++) {
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 40)));
      await tester.pump(const Duration(milliseconds: 100));
    }
  }

  /// The thread page under the providers of the app: opened from a list by default, on [pageNumber] or at the floor
  /// [findPostID] (a link to a floor, which names no thread) when given.
  Future<ReadingProgressCubit> pumpThread(
    WidgetTester tester, {
    int tid = _tid,
    String pageNumber = '1',
    String? findPostID,
    String? onlyVisibleUid,
    ReadLaterCubit? readLater,
  }) async {
    final auth = AuthenticationRepository(user: _alice);
    final blocks = UserBlockRepository(storage);
    final info = NotificationInfoRepository();
    final counts = NotificationStateCubit(info);
    final cubit = UserBlockCubit(repository: blocks, currentUid: () => _alice.uid, authStatus: auth.status);
    final progress = ReadingProgressCubit(store: store, uid: _alice.uid);
    // A page that names its forum (the structured answers) records the visit.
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
                threadID: findPostID == null ? '$tid' : null,
                findPostID: findPostID,
                pageNumber: pageNumber,
                onlyVisibleUid: onlyVisibleUid,
                overrideReverseOrder: true,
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
                if (readLater != null) BlocProvider<ReadLaterCubit>.value(value: readLater),
              ],
              child: MaterialApp.router(
                routerConfig: router,
                scaffoldMessengerKey: snackbarKey,
                // The keys of the app (F5), as the app has them around its pages.
                builder: (context, child) => KeyboardShortcutsHost(onSearch: () {}, onSettings: () {}, child: child!),
              ),
            ),
          ),
        ),
      ),
    );
    unawaited(router.push('/thread'));
    await settle(tester);
    return progress;
  }

  Future<void> leave(WidgetTester tester) async {
    await tester.binding.handlePopRoute();
    await settle(tester);
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 3));
  }

  /// Scroll the floors down by [distance], as a reader does, and let the pages this asks for arrive.
  Future<void> readOn(WidgetTester tester, double distance) async {
    await tester.drag(find.byType(PostList), Offset(0, -distance));
    await settle(tester);
  }

  /// The page of the floor at the top of the list, as the app bar tells it.
  int pageInView(WidgetTester tester) => tester.element(find.byType(PostList)).read<JumpPageCubit>().state.currentPage;

  /// Read on until the floor at the top of the list is on [page], then a few floors into it.
  Future<void> readOnTo(WidgetTester tester, int page) async {
    for (var i = 0; i < 30 && pageInView(tester) < page; i++) {
      await readOn(tester, 500);
    }
    expect(pageInView(tester), page);
    await readOn(tester, 700);
    expect(pageInView(tester), page);
  }

  /// Where the reading is kept once the list stayed still.
  Future<ReadingProgress> keptWhenStill(WidgetTester tester, ReadingProgressCubit progress, {int tid = _tid}) async {
    await tester.pump(const Duration(seconds: 2));
    return progress.state.of(tid)!;
  }

  /// How far the card of the floor with [pid] starts below the top of the list.
  double topOfFloor(WidgetTester tester, int pid) {
    final card = find.byWidgetPredicate((widget) => widget is PostCard && widget.post.postID == '$pid');
    return tester.getTopLeft(card).dy - tester.getTopLeft(find.byType(PostList)).dy;
  }

  /// The floor at the top of the list, from where the cards are on screen.
  Post floorAtTop(WidgetTester tester) {
    final listTop = tester.getTopLeft(find.byType(PostList)).dy;
    final cards = find
        .byType(PostCard)
        .evaluate()
        .where((e) => tester.getBottomLeft(find.byWidget(e.widget)).dy > listTop + 1);
    return cards.map((e) => (e.widget as PostCard).post).reduce((a, b) => a.postFloor! < b.postFloor! ? a : b);
  }

  /// The reader's refresh from the page menu.
  Future<void> refreshFromMenu(WidgetTester tester) async {
    await tester.tap(find.byType(PopupMenuButton<MenuItemId>));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('menu-item-refresh')));
    await settle(tester);
    await tester.pump(const Duration(seconds: 1));
  }

  /// The reader's refresh from the keyboard.
  Future<void> refreshWithF5(WidgetTester tester) async {
    await tester.sendKeyEvent(LogicalKeyboardKey.f5);
    await settle(tester);
    await tester.pump(const Duration(seconds: 1));
  }

  group('on a later page the refresh loads that page again, at the floor that was read', () {
    testWidgets('from the menu, in a thread opened by a link to a floor', (tester) async {
      final progress = await pumpThread(tester, findPostID: '${_pidOf(24)}');
      expect(forum.pages, [0]);
      await readOn(tester, 500);
      final before = await keptWhenStill(tester, progress);
      expect(before.page, 3);
      expect(before.floor, greaterThan(24), reason: 'read on from the floor of the link');

      await refreshFromMenu(tester);
      expect(forum.asked.last['mod'], 'viewthread', reason: 'the thread is known by now: its page, not the link');
      expect(forum.asked.last['tid'], '$_tid');
      expect(forum.pages, [0, 3], reason: 'the page being read, not the first one');
      expect(topOfFloor(tester, before.pid!), closeTo(0, 2), reason: 'the floor that was at the top is there again');
      expect(await keptWhenStill(tester, progress), before, reason: 'not kept as the start of the thread');
      await leave(tester);
      expect(progress.state.of(_tid), before);
    });

    testWidgets('with F5, in a thread read on from its first page: the page in view', (tester) async {
      final progress = await pumpThread(tester);
      await readOnTo(tester, 2);
      final before = await keptWhenStill(tester, progress);
      expect(before.page, 2);
      expect(before.floor, greaterThan(11));
      expect(forum.pages.take(2), [1, 2]);
      final loaded = forum.pages.length;

      await refreshWithF5(tester);
      expect(forum.pages[loaded], 2, reason: 'neither the first page nor the last one loaded');
      expect(tester.widget<PostList>(find.byType(PostList)).postList.first.postFloor, 11);
      expect(topOfFloor(tester, before.pid!), closeTo(0, 2));
      expect(await keptWhenStill(tester, progress), before);
      await leave(tester);
    });

    testWidgets('from the app bar, in a thread opened on a later page', (tester) async {
      final progress = await pumpThread(tester, pageNumber: '3');
      await readOn(tester, 500);
      final before = await keptWhenStill(tester, progress);
      expect(before.page, 3);
      expect(before.floor, greaterThan(21));

      await tester.widget<ListAppBar>(find.byType(ListAppBar)).onRefresh();
      await settle(tester);
      await tester.pump(const Duration(seconds: 1));
      expect(forum.pages, [3, 3]);
      expect(topOfFloor(tester, before.pid!), closeTo(0, 2));
      expect(await keptWhenStill(tester, progress), before);
      await leave(tester);
    });

    testWidgets('the page of the floor at the top, also when the app bar tells another, and with the key held', (
      tester,
    ) async {
      forum.threadPages = 6;
      final progress = await pumpThread(tester);
      await readOnTo(tester, 2);
      // A refresh that fails, then a page read on to: the app bar then tells the first page on screen, though the floor
      // at the top is on a later one.
      forum.failing = true;
      await refreshWithF5(tester);
      expect(find.text(t.general.failedToLoad), findsOneWidget);
      forum.failing = false;
      final loaded = forum.pages.length;
      for (var i = 0; i < 30 && forum.pages.length == loaded; i++) {
        await readOn(tester, 400);
      }
      expect(forum.pages, hasLength(loaded + 1), reason: 'a page was read on to');
      final before = await keptWhenStill(tester, progress);
      final page = floorAtTop(tester).page;
      expect(page, greaterThan(1));
      expect(before.page, page);

      final asked = forum.pages.length;
      await tester.sendKeyEvent(LogicalKeyboardKey.f5);
      await tester.pump(const Duration(milliseconds: 30));
      expect(find.byType(PostList), findsNothing, reason: 'the page loads again');
      await tester.sendKeyEvent(LogicalKeyboardKey.f5);
      await settle(tester);
      await tester.pump(const Duration(seconds: 1));
      expect(forum.pages.skip(asked).take(2), [page, page], reason: 'the page of the floor at the top, both times');
      expect(topOfFloor(tester, before.pid!), closeTo(0, 2));
      expect(await keptWhenStill(tester, progress), before);
      await leave(tester);
    });

    testWidgets('in the order and for the author asked before', (tester) async {
      await tester.runAsync(() => settings.setValue(SettingsKeys.threadReverseOrder, true));
      await pumpThread(tester, pageNumber: '2', onlyVisibleUid: '1001');
      expect(forum.asked.single['ordertype'], '1');
      expect(forum.asked.single['authorid'], '1001');

      await refreshWithF5(tester);
      expect(forum.asked, hasLength(2));
      expect(forum.asked.last, forum.asked.first, reason: 'the same request again');
      await leave(tester);
    });

    testWidgets("with the structured answers of the forum's app API", (tester) async {
      forum.api = (query) => _apiPage(int.tryParse(query['page'] ?? '') ?? 1);
      final progress = await pumpThread(tester, tid: _apiTid, pageNumber: '2');
      await readOn(tester, 500);
      final before = await keptWhenStill(tester, progress, tid: _apiTid);
      expect(before.page, 2);
      expect(before.floor, greaterThan(11));

      await refreshFromMenu(tester);
      expect(forum.pages, [2, 2]);
      expect(topOfFloor(tester, before.pid!), closeTo(0, 2));
      expect(await keptWhenStill(tester, progress, tid: _apiTid), before);
      await leave(tester);
    });
  });

  testWidgets('a refresh that fails puts the floors back at the floor that was read', (tester) async {
    final progress = await pumpThread(tester, pageNumber: '3');
    await readOn(tester, 500);
    final before = await keptWhenStill(tester, progress);
    expect(before.page, 3);
    expect(before.floor, greaterThan(21));

    forum.failing = true;
    await refreshFromMenu(tester);
    expect(forum.pages, [3, 3]);
    expect(find.text(t.general.failedToLoad), findsOneWidget);
    expect(topOfFloor(tester, before.pid!), closeTo(0, 2));
    expect(await keptWhenStill(tester, progress), before);
    await leave(tester);
  });

  testWidgets('failed to open: the refresh of the menu marks the failure view reloaded, as its retry and F5 do', (
    tester,
  ) async {
    forum.failing = true;
    await pumpThread(tester);
    expect(find.byType(FailureView), findsOneWidget);
    // What the view listens to: each reload heard marks it, so a reload failing at once, before a frame showed the
    // page loading (offline), is told by the view as that reload's, fading back in (test_1549).
    final reloads = KeyboardPageActions.reloadsOf(tester.element(find.byType(FailureView)))!;
    var heard = 0;
    void hear() => heard++;
    reloads.addListener(hear);
    addTearDown(() => reloads.removeListener(hear));

    await refreshFromMenu(tester);
    expect(heard, 1);
    expect(forum.asked, hasLength(2), reason: 'the thread was asked again');
    expect(find.byType(FailureView), findsOneWidget, reason: 'and failed again');
    await leave(tester);
  });

  testWidgets('on the first page the refresh is what it was: the first page from its start', (tester) async {
    final progress = await pumpThread(tester);
    await readOn(tester, 500);
    final before = await keptWhenStill(tester, progress);
    expect(before.page, 1);
    expect(before.floor, greaterThan(1));

    await refreshFromMenu(tester);
    expect(forum.pages, [1, 1]);
    expect(topOfFloor(tester, _pidOf(1)), greaterThan(0), reason: 'the title above the first floor shows');
    await leave(tester);
  });

  testWidgets('after a change of order that failed the refresh is what it was: the first page in that order', (
    tester,
  ) async {
    await pumpThread(tester, pageNumber: '3');
    await readOn(tester, 500);
    expect(forum.asked.single['ordertype'], '2');

    forum.failing = true;
    await tester.tap(find.byType(PopupMenuButton<MenuItemId>));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('menu-item-reverse-order')));
    await settle(tester);
    expect(find.byType(PostList), findsNothing, reason: 'no floor of the other order came');

    forum.failing = false;
    await refreshFromMenu(tester);
    expect(forum.asked.last['ordertype'], '1', reason: 'the order asked for');
    expect(forum.asked.last['page'], '1', reason: 'the page read before was a page of the other order');
    expect(topOfFloor(tester, _pidOf(1)), greaterThan(0), reason: 'the thread from its start');
    await leave(tester);
  });

  group('read later: the thread is taken off the list once read to its last floor', () {
    Future<ReadLaterCubit> putAside(WidgetTester tester) async {
      await tester.runAsync(() => storage.addReadLater(uid: _alice.uid!, tid: _tid, title: 'Thread title'));
      final readLater = ReadLaterCubit(storageProvider: storage, uid: _alice.uid);
      addTearDown(readLater.close);
      return readLater;
    }

    /// Scroll to the end of the floors, and let the list be written.
    Future<void> readToEnd(WidgetTester tester) async {
      for (var i = 0; i < 4; i++) {
        await readOn(tester, 1400);
      }
    }

    testWidgets('floors read on from the start stay so through a refresh on a later page', (tester) async {
      final readLater = await putAside(tester);
      await pumpThread(tester, readLater: readLater);
      expect(readLater.state.contains(_tid), isTrue);
      await readOnTo(tester, 2);
      final loaded = forum.pages.length;
      await refreshWithF5(tester);
      expect(forum.pages[loaded], 2);
      expect(readLater.state.contains(_tid), isTrue, reason: 'not at the end yet');

      await readToEnd(tester);
      expect(forum.pages.last, 3);
      expect(readLater.state.contains(_tid), isFalse);
      await leave(tester);
    });

    testWidgets('floors jumped to do not become read on by a refresh', (tester) async {
      final readLater = await putAside(tester);
      await pumpThread(tester, pageNumber: '3', readLater: readLater);
      await readOn(tester, 500);
      await refreshWithF5(tester);
      expect(forum.pages, [3, 3]);

      await readToEnd(tester);
      expect(readLater.state.contains(_tid), isTrue, reason: 'the last page alone is not the thread read');
      await leave(tester);
    });
  });

  group('a thread the forum answers with a notice', () {
    const sentence = '抱歉，本帖要求閱讀權限高於 10 才能瀏覽';

    testWidgets('F5 shows the page loading, then the notice of the answer, told again', (tester) async {
      final semantics = tester.ensureSemantics();
      forum.notice = sentence;
      await pumpThread(tester);
      expect(find.text(sentence), findsOneWidget);
      final first = tester.getSemantics(find.text(sentence)).id;

      await tester.sendKeyEvent(LogicalKeyboardKey.f5);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));
      // The forum has not answered yet: the notice of before is not told as the answer of the reload.
      expect(forum.asked, hasLength(2));
      expect(find.text(sentence), findsNothing);
      expect(find.byType(CenteredCircularIndicator), findsOneWidget);

      // Looked at on the first frame the answer is on screen: a notice faded in from then on would still be fully shown
      // once the frames after it are pumped.
      for (var i = 0; i < 100 && find.text(sentence).evaluate().isEmpty; i++) {
        await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 5)));
        await tester.pump(const Duration(milliseconds: 10));
      }
      expect(find.text(sentence), findsOneWidget);
      final fade = find.descendant(of: find.byType(FailureView), matching: find.byType(FadeTransition)).first;
      expect(tester.widget<FadeTransition>(fade).opacity.value, 1, reason: 'shown at once, as a page first opened');
      expect(tester.getSemantics(find.text(sentence)).id, isNot(first), reason: 'a new live region: read out again');
      await settle(tester);
      await leave(tester);
      semantics.dispose();
    });

    testWidgets('a reload that fails: its own failure, with the retry, not the notice of before', (tester) async {
      forum.notice = sentence;
      await pumpThread(tester);
      expect(find.text(sentence), findsOneWidget);

      forum.failing = true;
      await refreshWithF5(tester);
      expect(find.text(sentence), findsNothing);
      expect(find.byType(FailureView), findsOneWidget);
      expect(find.text(t.loadState.failure.noNetwork.title), findsOneWidget);

      // Retried once the network is back: the forum answers the same notice.
      forum.failing = false;
      await tester.tap(find.text(t.general.retry));
      await settle(tester);
      expect(forum.asked, hasLength(3));
      expect(find.text(sentence), findsOneWidget);
      await leave(tester);
    });

    testWidgets('the next page answered with a notice, then a reload that fails: its failure, not the floors before', (
      tester,
    ) async {
      await pumpThread(tester);
      expect(find.byType(PostCard), findsWidgets);

      // Read on to the end of the first page: the forum answers the next one with a notice (its read permission raised
      // meanwhile).
      forum.notice = sentence;
      for (var i = 0; i < 20 && forum.asked.length < 2; i++) {
        await readOn(tester, 1500);
      }
      expect(forum.pages, [1, 2]);
      expect(find.text(sentence), findsOneWidget);
      expect(find.byType(PostCard), findsNothing);

      forum.failing = true;
      await refreshWithF5(tester);
      expect(find.byType(PostCard), findsNothing, reason: 'the floors the notice took the place of do not come back');
      expect(find.text(sentence), findsNothing);
      expect(find.byType(FailureView), findsOneWidget);
      expect(find.text(t.loadState.failure.noNetwork.title), findsOneWidget);
      expect(find.text(t.general.retry), findsOneWidget);
      await leave(tester);
    });

    testWidgets("the next page answered with the app API's notice: nothing more to load, the pages read kept", (
      tester,
    ) async {
      // The structured answer of a notice names the page asked as the last page of the thread: it has no pager.
      forum.api = (query) => (int.tryParse(query['page'] ?? '') ?? 1) == 1
          ? _apiPage(1)
          : jsonEncode({'ok': 0, 'schema': 3, 'error': 'message', 'login': 0, 'message': sentence});
      await pumpThread(tester, tid: _apiTid);
      for (var i = 0; i < 20 && forum.asked.length < 2; i++) {
        await readOn(tester, 1500);
      }
      expect(forum.pages, [1, 2]);
      expect(find.text(sentence), findsOneWidget);
      final state = tester.element(find.text(sentence)).read<ThreadBloc>().state;
      expect(state.canLoadMore, isFalse, reason: 'a notice is no page to read on from');
      expect((state.firstPage, state.currentPage, state.totalPages), (1, 1, 2));
      await leave(tester);
    });

    testWidgets("new replies asked at the end, answered with the app API's notice: the notice, the pages read kept", (
      tester,
    ) async {
      forum.api = (query) => _apiPage(int.tryParse(query['page'] ?? '') ?? 1);
      await pumpThread(tester, tid: _apiTid);
      for (var i = 0; i < 20 && forum.asked.length < 2; i++) {
        await readOn(tester, 1500);
      }
      expect(forum.pages, [1, 2]);
      final bloc = tester.element(find.byType(PostList)).read<ThreadBloc>();
      expect(bloc.state.canLoadMore, isFalse, reason: 'the end of the thread');

      forum.api = (_) => jsonEncode({'ok': 0, 'schema': 3, 'error': 'message', 'login': 0, 'message': sentence});
      final button = find.byKey(const ValueKey('thread-end-new-replies'));
      for (var i = 0; i < 20 && button.evaluate().isEmpty; i++) {
        await readOn(tester, 1500);
      }
      await tester.ensureVisible(button);
      await tester.pump();
      await tester.tap(button);
      await settle(tester);
      await tester.pump(const Duration(seconds: 1));
      expect(forum.pages, [1, 2, 2], reason: 'the last page once: nothing more is asked after the notice');
      expect(find.text(sentence), findsOneWidget);
      expect(find.byType(PostCard), findsNothing);
      expect(bloc.state.canLoadMore, isFalse);
      expect((bloc.state.firstPage, bloc.state.currentPage, bloc.state.totalPages), (1, 2, 2));
      expect(find.text(t.threadPage.noNewReplies), findsNothing, reason: 'the notice answered, not the floors');
      await leave(tester);
    });

    group('a later page answered with a notice: the page read before it is still the one refreshed', () {
      /// Read on through a thread of six pages until its third page is asked, then on to the end of the floors, where
      /// the forum answers the fourth page with the notice (too many requests at once, a read permission raised
      /// meanwhile). Returned: the page being read (the app bar's) once the notice is on screen, and the floor at the
      /// top just before the last move (the place on screen was there or a little further on).
      Future<({int page, Post top})> noticeAfterReadingOn(WidgetTester tester) async {
        forum.threadPages = 6;
        await pumpThread(tester);
        for (var i = 0; i < 40 && forum.pages.length < 3; i++) {
          await readOn(tester, 300);
        }
        expect(forum.pages, [1, 2, 3]);
        forum.notice = sentence;
        var top = floorAtTop(tester);
        for (var i = 0; i < 40 && forum.pages.length == 3; i++) {
          top = floorAtTop(tester);
          await readOn(tester, 300);
        }
        expect(forum.pages, [1, 2, 3, 4]);
        expect(find.text(sentence), findsOneWidget);
        expect(find.byType(PostCard), findsNothing);
        final page = tester.element(find.text(sentence)).read<JumpPageCubit>().state.currentPage;
        expect(page, greaterThan(1), reason: 'a page the first one does not stand for');
        expect(page, greaterThanOrEqualTo(top.page));
        return (page: page, top: top);
      }

      testWidgets('F5 once the forum allows it again: the page being read, at the floor read, not the first page', (
        tester,
      ) async {
        final read = await noticeAfterReadingOn(tester);

        forum.notice = null;
        await refreshWithF5(tester);
        expect(forum.pages[4], read.page, reason: 'the page being read, not the first one');
        expect(floorAtTop(tester).page, read.page);
        expect(
          floorAtTop(tester).postFloor,
          greaterThanOrEqualTo(read.top.postFloor!),
          reason: 'where the reading was',
        );
        await leave(tester);
      });

      testWidgets('a reload that fails, then its retry: the page being read both times', (tester) async {
        final read = await noticeAfterReadingOn(tester);

        forum.failing = true;
        await refreshWithF5(tester);
        expect(forum.pages, [1, 2, 3, 4, read.page], reason: 'the page being read');
        expect(find.byType(FailureView), findsOneWidget);

        forum
          ..failing = false
          ..notice = null;
        await tester.tap(find.text(t.general.retry));
        await settle(tester);
        await tester.pump(const Duration(seconds: 1));
        expect(forum.pages[5], read.page, reason: 'what the reload asked, not the page that answered with the notice');
        expect(floorAtTop(tester).page, read.page);
        await leave(tester);
      });

      testWidgets('pages loaded past the one read (the search looks in them): the retry asks the page read too', (
        tester,
      ) async {
        forum.threadPages = 6;
        await pumpThread(tester);
        await readOnTo(tester, 2);
        // The search loads the pages after the floors on screen while the reader stays on the second page: the last
        // page loaded is not the page read.
        final bloc = tester.element(find.byType(PostList)).read<ThreadBloc>();
        bloc.add(ThreadLoadMoreRequested(bloc.state.currentPage + 1));
        await settle(tester);
        expect(bloc.state.currentPage, greaterThan(2));
        expect(pageInView(tester), 2);
        forum.notice = sentence;
        bloc.add(ThreadLoadMoreRequested(bloc.state.currentPage + 1));
        await settle(tester);
        expect(find.text(sentence), findsOneWidget);
        expect(tester.element(find.text(sentence)).read<JumpPageCubit>().state.currentPage, 2);

        forum.failing = true;
        await refreshWithF5(tester);
        expect(forum.pages.last, 2, reason: 'the page being read');
        expect(find.byType(FailureView), findsOneWidget);

        forum
          ..failing = false
          ..notice = null;
        final asked = forum.pages.length;
        await tester.tap(find.text(t.general.retry));
        await settle(tester);
        await tester.pump(const Duration(seconds: 1));
        // What the retry asked first (the floors then read on to the pages after it).
        expect(forum.pages[asked], 2, reason: 'the request of the reload that failed, not the last page loaded');
        expect(floorAtTop(tester).page, 2);
        await leave(tester);
      });

      testWidgets('the first page read: a reload that fails, then its retry, ask the first page', (tester) async {
        forum.threadPages = 6;
        await pumpThread(tester);
        final bloc = tester.element(find.byType(PostList)).read<ThreadBloc>();
        for (var i = 0; i < 2; i++) {
          bloc.add(ThreadLoadMoreRequested(bloc.state.currentPage + 1));
          await settle(tester);
        }
        expect(bloc.state.currentPage, greaterThan(1));
        expect(pageInView(tester), 1);
        forum.notice = sentence;
        bloc.add(ThreadLoadMoreRequested(bloc.state.currentPage + 1));
        await settle(tester);
        expect(find.text(sentence), findsOneWidget);

        forum.failing = true;
        await refreshWithF5(tester);
        expect(forum.pages.last, 1);
        expect(find.byType(FailureView), findsOneWidget);

        forum
          ..failing = false
          ..notice = null;
        final asked = forum.pages.length;
        await tester.tap(find.text(t.general.retry));
        await settle(tester);
        await tester.pump(const Duration(seconds: 1));
        expect(forum.pages[asked], 1, reason: 'the request of the reload that failed, not the last page loaded');
        expect(floorAtTop(tester).page, 1);
        await leave(tester);
      });
    });

    testWidgets('its login prompt: F5 shows the page loading, and a reload that fails its failure, with the retry', (
      tester,
    ) async {
      forum.loginPrompt = true;
      await pumpThread(tester);
      expect(find.byType(NeedLoginPage), findsOneWidget);

      forum.failing = true;
      await tester.sendKeyEvent(LogicalKeyboardKey.f5);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));
      // The forum has not answered yet: the login prompt of before is not shown as the answer of the reload.
      expect(forum.asked, hasLength(2));
      expect(find.byType(NeedLoginPage), findsNothing);
      expect(find.byType(CenteredCircularIndicator), findsOneWidget);

      await settle(tester);
      await tester.pump(const Duration(seconds: 1));
      expect(find.byType(NeedLoginPage), findsNothing, reason: 'the login prompt is no answer of the load that failed');
      expect(find.byType(FailureView), findsOneWidget);
      expect(find.text(t.loadState.failure.noNetwork.title), findsOneWidget);

      // Retried once the network is back: the forum answers the same prompt.
      forum.failing = false;
      await tester.tap(find.text(t.general.retry));
      await settle(tester);
      expect(forum.asked, hasLength(3));
      expect(find.byType(NeedLoginPage), findsOneWidget);
      await leave(tester);
    });
  });
}
