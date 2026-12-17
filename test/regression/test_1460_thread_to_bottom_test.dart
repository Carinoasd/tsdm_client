/// The page menu goes to the end of a thread by touch (usability audit, item read-4).
///
/// The End key went to the end of the floors (the last page opened when more followed), but the page menu offered
/// "back to top" only: on a phone the newest reply of a long thread took the page pill, the last page of its dialog,
/// then a scroll through that whole page (the list has no scroll bar to drag).
///
/// * The item is right below "back to top".
/// * Oldest floor first with pages after the floors on screen: the last page is asked (a page past it, as for
///   `goto=lastpost`) and the list lands on its last floor.
/// * Nothing more to load: no request, the list goes to its last floor and its end; also with floors taller than the
///   list guesses them before they are laid out, where an animation to the end of the list stops short.
/// * Newest floor first (asked so, or the thread's own order): the end of the list is its oldest floor, on the last
///   page. That page is asked, never the first one: landing on the last floor means the top of the first page there.
/// * The same with the structured answers of the forum's app API as with web pages.
/// * Another page asked while the last page loads (back to top, a refresh) is shown as it was asked: the landing on
///   the last floor is the last page's only.
/// * Opened from a list, the floor read last time is offered and kept as where the reading is until the reader scrolls,
///   goes on with it or jumps to a floor. "Go to bottom" before scrolling is such a jump: the floor landed on is kept,
///   not the one offered (which the next visit offered again), with pages to load and on a thread of one page.
///
/// The same page, out of the menu: the forum path under the title (the breadcrumbs) is reached with Tab, opened with
/// Enter and told as links by a screen reader, as the pills of its row are; it was text with a gesture detector,
/// skipped by the keyboard and read as plain text.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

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
import 'package:tsdm_client/features/notification/bloc/notification_bloc.dart';
import 'package:tsdm_client/features/notification/bloc/notification_state_cubit.dart';
import 'package:tsdm_client/features/notification/repository/notification_info_repository.dart';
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
import 'package:tsdm_client/widgets/card/post_card/post_card.dart';
import 'package:tsdm_client/widgets/list_app_bar/menu_item_id.dart';

const _alice = UserLoginInfo(username: 'Alice', uid: 1000);
const _tid = 7000;

/// Floors on a page of the thread served as web pages, and its pages.
const _ppp = 10;
const _pages = 3;

/// The thread of the recorded structured answers (`thread_v3_long_p1.json`, `thread_v3_long_p2.json`), and its pages
/// here.
const _apiTid = 1120;
const _apiPages = 2;

int _pidOf(int floor) => 9700000 + floor;

/// How long the forum takes to answer: longer than a frame, as the real one does.
const _latency = Duration(milliseconds: 150);

/// The forum: a thread of [pageCount] pages of [_ppp] floors served as web pages, or of [_apiPages] pages of the
/// recorded structured answers ([api]). A page past the last one is answered with the last page, as the forum does.
/// The floors come in the order asked (`ordertype`), else in the thread's own ([newestFirstByAuthor]). Records the
/// thread pages asked.
final class _Forum implements HttpClientAdapter {
  /// The query of every thread page asked, in the order asked.
  final asked = <Map<String, String>>[];

  /// Lines of text of every floor of the web pages: more make the floors taller than the list guesses them.
  int lines = 6;

  /// Answer with the structured answers of the forum's app API instead of web pages.
  bool api = false;

  /// The thread's author set the newest floors first: the order of the floors when none is asked.
  bool newestFirstByAuthor = false;

  /// How long the page past the last one takes to come.
  Duration lastPageLatency = _latency;

  /// Pages of the thread served as web pages.
  int pageCount = _pages;

  /// The page of each request in [asked].
  List<int> get pages => [for (final query in asked) int.tryParse(query['page'] ?? '') ?? 1];

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    final query = options.uri.queryParameters;
    if (query['mod'] == 'viewthread') {
      asked.add(query);
    }
    final page = int.tryParse(query['page'] ?? '') ?? 1;
    await Future<void>.delayed(page >= lastPageAsked ? lastPageLatency : _latency);
    final newestFirst = switch (query['ordertype']) {
      '1' => true,
      '2' => false,
      _ => newestFirstByAuthor,
    };
    if (api) {
      return ResponseBody.fromString(
        _apiPage(math.min(page, _apiPages), newestFirst: newestFirst),
        200,
        headers: {
          Headers.contentTypeHeader: ['application/json; charset=utf-8'],
        },
      );
    }
    return ResponseBody.fromString(
      _threadPage(math.min(page, pageCount), pages: pageCount, newestFirst: newestFirst, lines: lines),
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

String _floor(int floor, int lines) {
  final pid = _pidOf(floor);
  return '''
<div id="post_$pid"><table><tbody><tr>
<td class="pls"></td>
<td class="plc"><div class="pi"><strong><a href="forum.php?mod=redirect&goto=findpost&pid=$pid"><em>$floor</em></a>
</strong><div class="authi"><a href="home.php?mod=space&amp;uid=1001" class="xi2">Bob</a></div></div>
<div class="pct"><div class="pcb"><div class="t_f" id="postmessage_$pid">floor $floor text<br />${'line<br />' * lines}
</div></div></div></td>
</tr></tbody></table></div>''';
}

/// Page [page] of the thread of [pages] pages, [_ppp] floors each, the oldest floor first or the newest.
String _threadPage(int page, {required int pages, required bool newestFirst, required int lines}) {
  final pager =
      '<div class="pg">${[
        for (var i = 1; i <= pages; i++) i == page ? '<strong>$i</strong>' : '<a href="forum.php?mod=viewthread&tid=$_tid&page=$i">$i</a>',
      ].join()}<label><input type="text" name="custompage"/><span title="共 $pages 页"> / $pages 页</span></label></div>';
  final floors = [
    for (var i = (page - 1) * _ppp + 1; i <= page * _ppp; i++) newestFirst ? pages * _ppp + 1 - i : i,
  ];
  return '''
<html><head><link rel="canonical" href="forum.php?mod=viewthread&tid=$_tid" /></head><body>
$pager
<div id="postlist"><table><tr><td><span class="xi1">100</span><span class="xi1">${pages * _ppp - 1}</span></td></tr></table>
<h1 class="ts"><span id="thread_subject">Thread title</span></h1><div class="bm">
${[for (final floor in floors) _floor(floor, lines)].join('\n')}
</div></div>
</body></html>''';
}

/// The structured answer of page [page] of thread [_apiTid] as served to Alice, the thread ending with its second
/// page. Newest floor first, the page holds the floors of the other recorded page, the newest first.
String _apiPage(int page, {required bool newestFirst}) {
  final recorded = newestFirst ? _apiPages + 1 - page : page;
  final json =
      jsonDecode(File('test/data/tsdmapp/thread_v3_long_p$recorded.json').readAsStringSync()) as Map<String, dynamic>;
  json['uid'] = _alice.uid;
  json['pages'] = _apiPages;
  if (newestFirst) {
    json['page'] = page;
    json['ordertype'] = 1;
    json['posts'] = (json['posts'] as List<dynamic>).reversed.toList();
  }
  return jsonEncode(json);
}

/// The pid of the last floor of the last page of thread [_apiTid].
String _apiLastPid({required bool newestFirst}) {
  final json = jsonDecode(_apiPage(_apiPages, newestFirst: newestFirst)) as Map<String, dynamic>;
  return '${((json['posts'] as List<dynamic>).last as Map<String, dynamic>)['pid']}';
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
    // The app bar stays while the list scrolls, so its menu is at hand wherever the list is.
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

  /// Let the requests (real futures) and the frames they cause finish.
  Future<void> settle(WidgetTester tester) async {
    for (var i = 0; i < 6; i++) {
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 40)));
      await tester.pump(const Duration(milliseconds: 100));
    }
  }

  /// The thread page under the providers of the app, opened from a list on [pageNumber]; in the order of the settings
  /// ([overrideReverseOrder]) or in the thread's own. Where the reading stopped is kept in [store].
  Future<ReadingProgressCubit> pumpThread(
    WidgetTester tester, {
    int tid = _tid,
    String pageNumber = '1',
    bool overrideReverseOrder = true,
  }) async {
    final auth = AuthenticationRepository(user: _alice);
    final blocks = UserBlockRepository(storage);
    final info = NotificationInfoRepository();
    final counts = NotificationStateCubit(info);
    final cubit = UserBlockCubit(repository: blocks, currentUid: () => _alice.uid, authStatus: auth.status);
    final progress = ReadingProgressCubit(store: store, uid: _alice.uid);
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
                overrideReverseOrder: overrideReverseOrder,
                overrideWithExactOrder: null,
              ),
            ),
          ],
        ),
        // Where the group in the forum path goes.
        GoRoute(
          path: ScreenPaths.forumGroup,
          name: ScreenPaths.forumGroup,
          builder: (_, state) => Scaffold(body: Text('group ${state.pathParameters['gid']}')),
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
    return progress;
  }

  Future<void> leave(WidgetTester tester) async {
    await tester.binding.handlePopRoute();
    await settle(tester);
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 3));
  }

  ThreadState threadState(WidgetTester tester) =>
      BlocProvider.of<ThreadBloc>(tester.element(find.byType(PostList))).state;

  /// The scroll position of the floors.
  ScrollPosition position(WidgetTester tester) => tester
      .state<ScrollableState>(find.descendant(of: find.byType(PostList), matching: find.byType(Scrollable)).first)
      .position;

  Finder card(String pid) => find.byWidgetPredicate((widget) => widget is PostCard && widget.post.postID == pid);

  /// How far the card of the floor with [pid] starts below the top of the list.
  double topOfFloor(WidgetTester tester, String pid) =>
      tester.getTopLeft(card(pid)).dy - tester.getTopLeft(find.byType(PostList)).dy;

  /// Whether the card of the floor with [pid] shows whole in the list.
  bool showsWhole(WidgetTester tester, String pid) {
    if (card(pid).evaluate().isEmpty) {
      return false;
    }
    final list = tester.getRect(find.byType(PostList));
    final floor = tester.getRect(card(pid));
    return floor.top >= list.top - 1 && floor.bottom <= list.bottom + 1;
  }

  /// Whether the start of the card of the floor with [pid] is in the list's view.
  bool showsStartOf(WidgetTester tester, String pid) {
    if (card(pid).evaluate().isEmpty) {
      return false;
    }
    final top = topOfFloor(tester, pid);
    return top > -2 && top < tester.getSize(find.byType(PostList)).height;
  }

  Future<void> openMenu(WidgetTester tester) async {
    await tester.tap(find.byType(PopupMenuButton<MenuItemId>));
    await tester.pumpAndSettle();
  }

  /// The menu opened while a page loads: the frames never settle under the spinner.
  Future<void> openMenuWhileLoading(WidgetTester tester) async {
    expect(find.byType(PostList), findsNothing, reason: 'a page loads');
    await tester.tap(find.byType(PopupMenuButton<MenuItemId>));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
  }

  /// "Go to bottom" of the page menu.
  Future<void> toBottom(WidgetTester tester) async {
    await openMenu(tester);
    await tester.tap(find.byKey(const ValueKey('menu-item-to-bottom')));
    await settle(tester);
    await tester.pump(const Duration(seconds: 1));
  }

  group('oldest floor first', () {
    testWidgets('pages after the ones on screen: the last page is asked and the list lands on its last floor', (
      tester,
    ) async {
      await pumpThread(tester);
      expect(forum.pages, [1]);
      expect(forum.asked.single['ordertype'], '2');

      await openMenu(tester);
      final backToTop = find.byKey(const ValueKey('menu-item-back-to-top'));
      final item = find.byKey(const ValueKey('menu-item-to-bottom'));
      expect(find.descendant(of: item, matching: find.text(t.networkList.actionToBottom)), findsOneWidget);
      expect(tester.getTopLeft(item).dy, closeTo(tester.getBottomLeft(backToTop).dy, 1), reason: 'below back to top');
      await tester.tap(item);
      await settle(tester);
      await tester.pump(const Duration(seconds: 1));

      expect(forum.pages, [1, lastPageAsked], reason: 'the last page, asked past it as for the last floor of a link');
      expect(threadState(tester).currentPage, _pages);
      expect(threadState(tester).canLoadMore, isFalse);
      expect(showsWhole(tester, '${_pidOf(30)}'), isTrue, reason: 'the last floor');
      expect(position(tester).pixels, closeTo(position(tester).maxScrollExtent, 1), reason: 'the end of the list');
      await leave(tester);
    });

    testWidgets('the last page on screen already: no request, the list goes to its last floor and its end', (
      tester,
    ) async {
      await pumpThread(tester, pageNumber: '3');
      expect(forum.pages, [3]);
      expect(showsWhole(tester, '${_pidOf(30)}'), isFalse, reason: 'opened at the start of the page');

      await toBottom(tester);
      expect(forum.pages, [3], reason: 'nothing more to load');
      expect(showsWhole(tester, '${_pidOf(30)}'), isTrue);
      expect(position(tester).pixels, closeTo(position(tester).maxScrollExtent, 1));
      await leave(tester);
    });

    testWidgets('floors taller than the list guesses them: the list lands on the last floor, not short of it', (
      tester,
    ) async {
      forum.lines = 60;
      await pumpThread(tester, pageNumber: '3');
      expect(forum.pages, [3]);

      await toBottom(tester);
      expect(forum.pages, [3]);
      expect(card('${_pidOf(30)}'), findsOneWidget, reason: 'the last floor is built');
      expect(topOfFloor(tester, '${_pidOf(30)}'), closeTo(0, 2), reason: 'it starts at the top of the list');
      await leave(tester);
    });
  });

  testWidgets('newest floor first, asked so: the last page with the oldest floors, then the end of the list', (
    tester,
  ) async {
    await tester.runAsync(() => settings.setValue(SettingsKeys.threadReverseOrder, true));
    await pumpThread(tester);
    expect(forum.asked.single['ordertype'], '1');
    expect(threadState(tester).postList.first.postFloor, 30, reason: 'the newest floor first');

    await toBottom(tester);
    expect(forum.pages, [1, lastPageAsked], reason: 'the last page, and not the first one after it');
    expect(threadState(tester).currentPage, _pages);
    expect(threadState(tester).postList.last.postFloor, 1);

    await toBottom(tester);
    expect(forum.pages, [1, lastPageAsked], reason: 'nothing more to load');
    expect(showsWhole(tester, '${_pidOf(1)}'), isTrue, reason: 'the oldest floor, the last of the list');
    expect(position(tester).pixels, closeTo(position(tester).maxScrollExtent, 1));
    await leave(tester);
  });

  group('another page asked while the last page loads', () {
    /// On page 2 of the thread, "go to bottom", then the item [id] of the page menu before the last page came.
    Future<void> toBottomThen(WidgetTester tester, String id) async {
      forum.lastPageLatency = const Duration(seconds: 3);
      await pumpThread(tester, pageNumber: '2');
      await openMenu(tester);
      await tester.tap(find.byKey(const ValueKey('menu-item-to-bottom')));
      await tester.pump();
      await openMenuWhileLoading(tester);
      await tester.tap(find.byKey(ValueKey('menu-item-$id')));
      await settle(tester);
      // The last page comes after the other one: dropped.
      await tester.pump(const Duration(seconds: 3));
      await settle(tester);
    }

    testWidgets('back to top: the first page from its top, not on its last floor', (tester) async {
      await toBottomThen(tester, 'back-to-top');
      expect(position(tester).pixels, closeTo(position(tester).minScrollExtent, 1), reason: 'the top of the thread');
      expect(forum.pages, [2, lastPageAsked, 1], reason: 'nothing more: the list is not at the end of the page');
      expect(threadState(tester).currentPage, 1);
      await leave(tester);
    });

    testWidgets('a refresh: the page read again at the floor read, not on its last floor', (tester) async {
      await toBottomThen(tester, 'refresh');
      expect(card('${_pidOf(11)}'), findsOneWidget, reason: 'the floor at the top before');
      expect(topOfFloor(tester, '${_pidOf(11)}'), closeTo(0, 2));
      expect(forum.pages, [2, lastPageAsked, 2]);
      expect(threadState(tester).currentPage, 2);
      await leave(tester);
    });
  });

  group("the structured answers of the forum's app API", () {
    testWidgets('oldest floor first: the last page, on its last floor', (tester) async {
      forum.api = true;
      await pumpThread(tester, tid: _apiTid);
      expect(forum.pages, [1]);
      expect(threadState(tester).canLoadMore, isTrue);

      await toBottom(tester);
      expect(forum.pages, [1, lastPageAsked]);
      expect(threadState(tester).currentPage, _apiPages);
      expect(showsStartOf(tester, _apiLastPid(newestFirst: false)), isTrue, reason: 'the last floor');
      await leave(tester);
    });

    testWidgets("newest floor first, the thread's own order: the last page, never the first one", (tester) async {
      forum
        ..api = true
        ..newestFirstByAuthor = true;
      await pumpThread(tester, tid: _apiTid, overrideReverseOrder: false);
      expect(forum.asked.single.containsKey('ordertype'), isFalse, reason: "the thread's own order");
      expect(threadState(tester).newestFirst, isTrue);
      expect(threadState(tester).canLoadMore, isTrue);

      await toBottom(tester);
      expect(forum.pages, [1, lastPageAsked], reason: 'the oldest floors are on the last page: not the first after it');
      expect(threadState(tester).currentPage, _apiPages);
      expect(threadState(tester).postList.last.postID, _apiLastPid(newestFirst: true), reason: 'the oldest floor');
      await leave(tester);
    });
  });

  group('where the reading stopped, offered as the thread opens', () {
    // Opened from a list with the default setting ("ask"): the page opens at the start of the thread, offers to go on
    // from the floor read last time and keeps that floor as where the reading is until the reader scrolls, goes on
    // with it or jumps to a floor. "Go to bottom" is a jump to the last floor: the reading is there now.
    Future<ReadingProgressCubit> openOffering(WidgetTester tester, {required int floor, required int page}) async {
      await store.save(
        _alice.uid!,
        _tid,
        ReadingProgress(page: page, pid: _pidOf(floor), floor: floor, seenReplies: forum.pageCount * _ppp - 1),
      );
      final progress = await pumpThread(tester);
      expect(find.byKey(const ValueKey('thread-resume-banner')), findsOneWidget, reason: 'floor $floor offered');
      expect(forum.pages, [1], reason: 'opened at the start');
      return progress;
    }

    testWidgets('pages after the ones on screen, gone to the bottom before scrolling: the last page is kept, not the '
        'floor offered', (tester) async {
      final progress = await openOffering(tester, floor: 15, page: 2);

      await toBottom(tester);
      expect(threadState(tester).currentPage, _pages);
      expect(showsWhole(tester, '${_pidOf(30)}'), isTrue, reason: 'on the last floor');
      expect(find.byKey(const ValueKey('thread-resume-banner')), findsNothing);
      await tester.pump(const Duration(seconds: 2));
      final kept = progress.state.of(_tid)!;
      expect(kept.page, _pages, reason: 'kept once the list stays still: the last page, not the page of floor 15');
      expect(kept.floor, greaterThan(2 * _ppp), reason: 'a floor of the last page');
      expect((kept.pid, kept.seenReplies), (_pidOf(kept.floor!), 29));

      // The newest floor read there, and the page left without scrolling.
      await leave(tester);
      expect(progress.state.of(_tid), kept, reason: 'the next visit offers the last page');
    });

    testWidgets('one page, gone to the bottom before scrolling: the floors at its end are kept', (tester) async {
      forum.pageCount = 1;
      final progress = await openOffering(tester, floor: 5, page: 1);
      expect(threadState(tester).canLoadMore, isFalse);

      await toBottom(tester);
      expect(forum.pages, [1], reason: 'nothing more to load');
      expect(showsWhole(tester, '${_pidOf(10)}'), isTrue, reason: 'on the last floor');
      await leave(tester);
      final kept = progress.state.of(_tid)!;
      expect(kept.floor, greaterThan(5), reason: 'not the floor offered');
      expect((kept.page, kept.pid, kept.seenReplies), (1, _pidOf(kept.floor!), 9));
    });
  });

  testWidgets('the forum path is links, reached with Tab and opened with Enter', (tester) async {
    final semantics = tester.ensureSemantics();
    forum.api = true;
    await pumpThread(tester, tid: _apiTid);
    for (final name in ['🌸 動漫番劇區', '新番追蹤']) {
      expect(
        tester.getSemantics(find.text(name)),
        isSemantics(label: name, isLink: true, hasTapAction: true, isFocusable: true),
        reason: name,
      );
    }

    // Tab goes through the path: the group of the forum is reached and Enter opens it.
    const group = '🌸 動漫番劇區';
    var reached = false;
    for (var i = 0; i < 40 && !reached; i++) {
      await tester.sendKeyEvent(LogicalKeyboardKey.tab);
      await tester.pump();
      reached = Focus.of(tester.element(find.text(group))).hasPrimaryFocus;
    }
    expect(reached, isTrue, reason: 'the group in the path takes the focus');
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await settle(tester);
    expect(find.text('group 3'), findsOneWidget);
    semantics.dispose();
  });
}
