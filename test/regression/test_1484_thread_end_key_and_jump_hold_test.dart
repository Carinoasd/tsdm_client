/// The End key lands on the last floor, and the hold after a jump to a floor lets go as soon as the reader scrolls.
///
/// End went to the end of the list as the list knew it when the key was pressed: the floors on the way were not laid
/// out yet, their real heights replaced the ones the list guessed, and the animation ended where the old end was, short
/// of the last floor (often by screens on a long page); with more pages it opened the last page at its top, while the
/// page menu's "go to bottom" landed on the last floor. End now goes where the menu goes; pressed again once there
/// (the last floor at the top of the view, or the list at its end) it goes on to the very end of the list, so a last
/// floor taller than the view is read to its end with End. Newest floor first with more pages, End opens the last page
/// as it did. Pressed before scrolling on a thread opened from a list, where the floor read last time is offered and
/// kept as the reading position, End is a jump to a floor: the last page is kept, not the floor offered.
///
/// After a jump to a floor the list keeps the floor at the top for up to two seconds, while the floors above it are
/// laid out. Only a pointer down ended that: a mouse wheel, two fingers on a trackpad or a key (J/K, Page Down, Home)
/// moved the list, and it was pulled back to the floor until the two seconds were over. Each of them now ends the hold;
/// the hold's own corrections and the list's still do not (the floor stays at the top while floors grow, with no
/// input).
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

import 'package:dio/dio.dart';
import 'package:drift/native.dart';
import 'package:flutter/gestures.dart';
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
import 'package:tsdm_client/features/keyboard/widgets/keyboard_shortcuts_host.dart';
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

const _alice = UserLoginInfo(username: 'Alice', uid: 1000);

// ---------------------------------------------------------------------------------------------------------------------
// The hold after a jump: the list of floors alone.

/// Floor [i] of a list on page 2.
Post _post(int i) => Post(
  postID: '$i',
  postFloor: i,
  author: User(name: 'u$i', url: 'u'),
  publishTime: DateTime(2026, 9, 5),
  data: 'body $i',
  replyAction: null,
  rateAction: null,
  lastEditUsername: null,
  lastEditTime: null,
  shareLink: null,
  page: 2,
  isDraft: false,
  packetAllTaken: false,
);

/// The floor jumped to: in the middle of the floors 11 to 30, so the list can go either way from it.
const _jumpedTo = 20;

/// The floors 11 to 30, opened at [_jumpedTo]; every floor holds a focusable part (a link of a floor, say).
class _Floors extends StatefulWidget {
  const _Floors({required this.controller, required this.listKey, required this.focus, super.key});

  final ScrollController controller;
  final GlobalKey<PostListState> listKey;
  final Map<String, FocusNode> focus;

  @override
  State<_Floors> createState() => _FloorsState();
}

class _FloorsState extends State<_Floors> {
  final List<Post> posts = List.generate(20, (i) => _post(i + 11));
  double height = 300;

  void grow(double to) => setState(() => height = to);

  @override
  Widget build(BuildContext context) => Scaffold(
    body: PostList(
      key: widget.listKey,
      threadID: '1',
      postList: posts,
      canLoadMore: false,
      scrollController: widget.controller,
      latestModAct: null,
      title: 'title',
      useDivider: true,
      initialPostID: _jumpedTo,
      widgetBuilder: (_, p) => SizedBox(
        height: height,
        child: Focus(
          focusNode: widget.focus.putIfAbsent(p.postID, () => FocusNode(debugLabel: 'floor ${p.postID}')),
          child: Text('post ${p.postID}'),
        ),
      ),
    ),
  );
}

// ---------------------------------------------------------------------------------------------------------------------
// The End key: the thread page on a fake forum (the one of test_1460).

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

/// The forum: a thread of [_pages] pages of [_ppp] floors served as web pages, or of [_apiPages] pages of the
/// recorded structured answers ([api]). A page past the last one is answered with the last page, as the forum does.
/// The floors come in the order asked (`ordertype`). Records the thread pages asked.
final class _Forum implements HttpClientAdapter {
  final asked = <Map<String, String>>[];

  /// Lines of text of every floor of the web pages: more make the floors taller than the list guesses them.
  int lines = 6;

  /// Answer with the structured answers of the forum's app API instead of web pages.
  bool api = false;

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
    await Future<void>.delayed(_latency);
    final newestFirst = query['ordertype'] == '1';
    if (api) {
      return ResponseBody.fromString(
        _apiPage(math.min(page, _apiPages)),
        200,
        headers: {
          Headers.contentTypeHeader: ['application/json; charset=utf-8'],
        },
      );
    }
    return ResponseBody.fromString(
      _threadPage(math.min(page, _pages), newestFirst: newestFirst, lines: lines),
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

/// Page [page] of the thread of [_pages] pages, [_ppp] floors each, the oldest floor first or the newest.
String _threadPage(int page, {required bool newestFirst, required int lines}) {
  final pager =
      '<div class="pg">${[
        for (var i = 1; i <= _pages; i++) i == page ? '<strong>$i</strong>' : '<a href="forum.php?mod=viewthread&tid=$_tid&page=$i">$i</a>',
      ].join()}<label><input type="text" name="custompage"/><span title="共 $_pages 页"> / $_pages 页</span></label></div>';
  final floors = [
    for (var i = (page - 1) * _ppp + 1; i <= page * _ppp; i++) newestFirst ? _pages * _ppp + 1 - i : i,
  ];
  return '''
<html><head><link rel="canonical" href="forum.php?mod=viewthread&tid=$_tid" /></head><body>
$pager
<div id="postlist"><table><tr><td><span class="xi1">100</span><span class="xi1">${_pages * _ppp - 1}</span></td></tr></table>
<h1 class="ts"><span id="thread_subject">Thread title</span></h1><div class="bm">
${[for (final floor in floors) _floor(floor, lines)].join('\n')}
</div></div>
</body></html>''';
}

/// The structured answer of page [page] of thread [_apiTid] as served to Alice, the thread ending with its second
/// page.
String _apiPage(int page) {
  final json =
      jsonDecode(File('test/data/tsdmapp/thread_v3_long_p$page.json').readAsStringSync()) as Map<String, dynamic>;
  json['uid'] = _alice.uid;
  json['pages'] = _apiPages;
  return jsonEncode(json);
}

/// The pid of the last floor of the last page of thread [_apiTid].
String _apiLastPid() {
  final json = jsonDecode(_apiPage(_apiPages)) as Map<String, dynamic>;
  return '${((json['posts'] as List<dynamic>).last as Map<String, dynamic>)['pid']}';
}

void main() {
  setUpAll(() async {
    talker = TalkerFlutter.init(settings: TalkerSettings(enabled: false));
    await LocaleSettings.setLocale(AppLocale.zhTw);
  });

  group('after a jump to a floor', () {
    final focus = <String, FocusNode>{};

    tearDown(() {
      for (final node in focus.values) {
        node.dispose();
      }
      focus.clear();
    });

    Future<void> pass(WidgetTester tester, Duration d) async {
      for (var t = Duration.zero; t < d; t += const Duration(milliseconds: 50)) {
        await tester.pump(const Duration(milliseconds: 50));
      }
    }

    /// The floors opened at [_jumpedTo], a little after the jump: the hold has more than a second to go.
    Future<(ScrollController, GlobalKey<PostListState>, GlobalKey<_FloorsState>)> pump(WidgetTester tester) async {
      final controller = ScrollController();
      addTearDown(controller.dispose);
      final listKey = GlobalKey<PostListState>();
      final key = GlobalKey<_FloorsState>();
      await tester.pumpWidget(
        BlocProvider(
          create: (_) => JumpPageCubit(),
          child: MaterialApp(
            home: _Floors(controller: controller, listKey: listKey, focus: focus, key: key),
          ),
        ),
      );
      await pass(tester, const Duration(milliseconds: 300));
      expect(tester.getTopLeft(find.text('post $_jumpedTo')).dy, closeTo(0, 2), reason: 'the floor jumped to on top');
      return (controller, listKey, key);
    }

    /// Where the list is now, and where it still is once the hold would be over.
    Future<void> staysAt(WidgetTester tester, ScrollController controller, double offset) async {
      expect(controller.position.pixels, closeTo(offset, 2), reason: 'moved by the reader');
      await pass(tester, const Duration(milliseconds: 2500));
      expect(controller.position.pixels, closeTo(offset, 2), reason: 'not pulled back to the floor jumped to');
    }

    testWidgets('a mouse wheel moves the list and it stays there', (tester) async {
      final (controller, _, _) = await pump(tester);
      final jumped = controller.position.pixels;
      final mouse = TestPointer(1, PointerDeviceKind.mouse);
      await tester.sendEventToBinding(mouse.hover(tester.getCenter(find.byType(PostList))));
      await tester.sendEventToBinding(mouse.scroll(const Offset(0, 250)));
      await tester.pump();
      await staysAt(tester, controller, jumped + 250);
    });

    testWidgets('two fingers on a trackpad move the list and it stays there', (tester) async {
      final (controller, _, _) = await pump(tester);
      final jumped = controller.position.pixels;
      final trackpad = TestPointer(2, PointerDeviceKind.trackpad);
      final center = tester.getCenter(find.byType(PostList));
      await tester.sendEventToBinding(trackpad.panZoomStart(center));
      for (var i = 1; i <= 6; i++) {
        await tester.sendEventToBinding(trackpad.panZoomUpdate(center, pan: Offset(0, -50.0 * i)));
        await tester.pump(const Duration(milliseconds: 50));
      }
      // Still before the end: no fling.
      await tester.pump(const Duration(milliseconds: 200));
      await tester.sendEventToBinding(trackpad.panZoomEnd());
      await tester.pump();
      final moved = controller.position.pixels;
      expect(moved - jumped, greaterThan(200), reason: 'the list followed the fingers');
      await staysAt(tester, controller, moved);
    });

    testWidgets('the next floor key (J) moves the list to the next floor and it stays there', (tester) async {
      final (controller, listKey, _) = await pump(tester);
      final jumped = controller.position.pixels;
      // What J does on the thread page.
      listKey.currentState!.scrollByFloor(1);
      await pass(tester, const Duration(milliseconds: 300));
      expect(tester.getTopLeft(find.text('post ${_jumpedTo + 1}')).dy, closeTo(0, 2), reason: 'the next floor on top');
      final moved = controller.position.pixels;
      expect(moved - jumped, greaterThanOrEqualTo(300), reason: 'a floor and the divider below it');
      await staysAt(tester, controller, moved);
    });

    testWidgets('Page Down from a focused part of a floor moves the list and it stays there', (tester) async {
      final (controller, _, _) = await pump(tester);
      final jumped = controller.position.pixels;
      focus['$_jumpedTo']!.requestFocus();
      await tester.pump();
      expect(controller.position.pixels, jumped, reason: 'the focus alone moves nothing');
      await tester.sendKeyEvent(LogicalKeyboardKey.pageDown);
      await pass(tester, const Duration(milliseconds: 200));
      await staysAt(tester, controller, jumped + 0.8 * controller.position.viewportDimension);
    });

    testWidgets('Home moves the list to its start and it stays there', (tester) async {
      final (controller, _, _) = await pump(tester);
      expect(controller.position.pixels, greaterThan(controller.position.minScrollExtent));
      // What Home (and the page menu's "back to top") does on the thread page once the first page is on screen.
      unawaited(
        controller.animateTo(
          controller.position.minScrollExtent,
          curve: Curves.ease,
          duration: const Duration(milliseconds: 500),
        ),
      );
      await pass(tester, const Duration(milliseconds: 600));
      await staysAt(tester, controller, controller.position.minScrollExtent);
      expect(find.text('post 11'), findsOneWidget, reason: 'the first floor shown');
    });

    testWidgets('with no input the floor jumped to stays on top while the floors grow', (tester) async {
      final (controller, _, key) = await pump(tester);
      key.currentState!.grow(700);
      await pass(tester, const Duration(milliseconds: 600));
      expect(tester.getTopLeft(find.text('post $_jumpedTo')).dy, closeTo(0, 2), reason: 'held at the top');
      // Later growth too, within the two seconds: the corrections of the list ended nothing.
      key.currentState!.grow(450);
      await pass(tester, const Duration(milliseconds: 400));
      expect(tester.getTopLeft(find.text('post $_jumpedTo')).dy, closeTo(0, 2), reason: 'still held');
      expect(controller.position.pixels, greaterThan(0));
    });
  });

  group('the End key', () {
    late AppDatabase db;
    late StorageProvider storage;
    late SettingsRepository settings;
    late SettingsBloc settingsBloc;
    late _Forum forum;
    late MemoryReadingProgressStore store;

    setUp(() async {
      TsdmAppApi.reset();
      // The keys reach the page whatever machine runs the test.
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

    /// The thread page under the providers and the keys of the app, opened from a list on [pageNumber]. Where the
    /// reading stopped is kept in [store].
    Future<ReadingProgressCubit> pumpThread(WidgetTester tester, {int tid = _tid, String pageNumber = '1'}) async {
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
                ],
                child: MaterialApp.router(
                  routerConfig: router,
                  scaffoldMessengerKey: snackbarKey,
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

    Future<void> end(WidgetTester tester) async {
      await tester.sendKeyEvent(LogicalKeyboardKey.end);
      await settle(tester);
      await tester.pump(const Duration(seconds: 1));
    }

    ThreadState threadState(WidgetTester tester) =>
        BlocProvider.of<ThreadBloc>(tester.element(find.byType(PostList))).state;

    ScrollPosition position(WidgetTester tester) => tester
        .state<ScrollableState>(find.descendant(of: find.byType(PostList), matching: find.byType(Scrollable)).first)
        .position;

    Finder card(String pid) => find.byWidgetPredicate((widget) => widget is PostCard && widget.post.postID == pid);

    double topOfFloor(WidgetTester tester, String pid) =>
        tester.getTopLeft(card(pid)).dy - tester.getTopLeft(find.byType(PostList)).dy;

    bool showsWhole(WidgetTester tester, String pid) {
      if (card(pid).evaluate().isEmpty) {
        return false;
      }
      final list = tester.getRect(find.byType(PostList));
      final floor = tester.getRect(card(pid));
      return floor.top >= list.top - 1 && floor.bottom <= list.bottom + 1;
    }

    bool showsStartOf(WidgetTester tester, String pid) {
      if (card(pid).evaluate().isEmpty) {
        return false;
      }
      final top = topOfFloor(tester, pid);
      return top > -2 && top < tester.getSize(find.byType(PostList)).height;
    }

    testWidgets('nothing more to load, floors taller than the list guesses them: on the last floor, then its end', (
      tester,
    ) async {
      forum.lines = 60;
      await pumpThread(tester, pageNumber: '3');
      expect(forum.pages, [3]);
      final last = '${_pidOf(30)}';

      await end(tester);
      expect(forum.pages, [3], reason: 'nothing more to load');
      expect(card(last), findsOneWidget, reason: 'the last floor is built');
      expect(topOfFloor(tester, last), closeTo(0, 2), reason: 'it starts at the top of the list, not below it');
      final height = tester.getSize(card(last)).height;
      final view = tester.getSize(find.byType(PostList)).height;
      expect(height, greaterThan(view), reason: 'taller than the view: its end is out of it');
      expect(position(tester).pixels, lessThan(position(tester).maxScrollExtent - 1));

      // Again: on to the very end of the list, the end of the last floor in view.
      await end(tester);
      expect(position(tester).pixels, closeTo(position(tester).maxScrollExtent, 1), reason: 'the end of the list');
      expect(tester.getBottomLeft(card(last)).dy, lessThanOrEqualTo(tester.getBottomLeft(find.byType(PostList)).dy));
      expect(forum.pages, [3]);

      // And again: nothing more.
      await end(tester);
      expect(position(tester).pixels, closeTo(position(tester).maxScrollExtent, 1));
      await leave(tester);
    });

    testWidgets('nothing more to load, short floors: the last floor whole, the list at its end', (tester) async {
      await pumpThread(tester, pageNumber: '3');
      expect(showsWhole(tester, '${_pidOf(30)}'), isFalse, reason: 'opened at the start of the page');

      await end(tester);
      expect(forum.pages, [3]);
      expect(showsWhole(tester, '${_pidOf(30)}'), isTrue);
      expect(position(tester).pixels, closeTo(position(tester).maxScrollExtent, 1));
      await leave(tester);
    });

    testWidgets('pages after the ones on screen, oldest floor first: the last page, on its last floor', (tester) async {
      await pumpThread(tester);
      expect(forum.pages, [1]);

      await end(tester);
      expect(forum.pages, [1, lastPageAsked], reason: 'the last page, asked past it as the menu asks it');
      expect(threadState(tester).currentPage, _pages);
      expect(showsWhole(tester, '${_pidOf(30)}'), isTrue, reason: 'the last floor, not the top of the page');
      await leave(tester);
    });

    testWidgets('pages after the ones on screen, newest floor first: the last page opens as before', (tester) async {
      await tester.runAsync(() => settings.setValue(SettingsKeys.threadReverseOrder, true));
      await pumpThread(tester);
      expect(forum.asked.single['ordertype'], '1');

      await end(tester);
      expect(forum.pages, [1, lastPageAsked], reason: 'the last page, never the first one after it');
      expect(threadState(tester).currentPage, _pages);
      expect(threadState(tester).postList.first.postFloor, 10, reason: 'the page of the oldest floors');
      expect(showsStartOf(tester, '${_pidOf(10)}'), isTrue, reason: 'at the top of the page, as End opened it');
      await leave(tester);
    });

    testWidgets("the structured answers of the forum's app API: the last page, on its last floor", (tester) async {
      forum.api = true;
      await pumpThread(tester, tid: _apiTid);
      expect(threadState(tester).canLoadMore, isTrue);

      await end(tester);
      expect(forum.pages, [1, lastPageAsked]);
      expect(threadState(tester).currentPage, _apiPages);
      expect(showsStartOf(tester, _apiLastPid()), isTrue, reason: 'the last floor');
      await leave(tester);
    });

    testWidgets('where the reading stopped offered as the thread opens, End before scrolling: the last page is kept, '
        'not the floor offered', (tester) async {
      // Opened from a list with the default setting ("ask"): floor 15 offered, and kept as where the reading is until
      // the reader scrolls, goes on with it or jumps to a floor. End jumps to the last floor.
      await store.save(_alice.uid!, _tid, ReadingProgress(page: 2, pid: _pidOf(15), floor: 15, seenReplies: 29));
      final progress = await pumpThread(tester);
      expect(find.byKey(const ValueKey('thread-resume-banner')), findsOneWidget);

      await end(tester);
      expect(forum.pages, [1, lastPageAsked]);
      expect(showsWhole(tester, '${_pidOf(30)}'), isTrue, reason: 'on the last floor');
      expect(find.byKey(const ValueKey('thread-resume-banner')), findsNothing);
      await tester.pump(const Duration(seconds: 2));
      final kept = progress.state.of(_tid)!;
      expect(kept.page, _pages, reason: 'kept once the list stays still: the last page, not the page of floor 15');
      expect(kept.floor, greaterThan((_pages - 1) * _ppp), reason: 'a floor of the last page');
      expect((kept.pid, kept.seenReplies), (_pidOf(kept.floor!), 29));

      await leave(tester);
      expect(progress.state.of(_tid), kept, reason: 'the next visit offers the last page');
    });
  });
}
