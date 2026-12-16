/// A part of a floor hidden until the account replies ("部分需要回复才可浏览") offers the reply to the thread.
///
/// Its notice underlines 回复, the forum's link to its reply window on the web page, but nothing on the card could be
/// tapped: the member had to find the reply bar, hidden while reading immersed. The card now has a button 回复 that
/// opens the reply to the thread as the end card's does: the bars come back and the editor opens.
///
/// The card is munched with the floor's content and kept (the thread page's [MunchCache]): it takes the reply of the
/// floor showing it now, never one given when it was munched. No button where the account cannot reply now: a closed
/// thread or no reply form (no reply given to the floor), a guest (whose page has the reply form all the same: the
/// reply bar sends nothing before a login), a floor read back offline, outside a floor (a notice, the floor shared as
/// a picture).
///
/// The floors are recorded ones of `test/data/tsdmapp`, on the three data paths: an answer of the forum's app API built
/// from its fields (`thread_v3_hide.json`), one of a plugin before 2.1.0 read from its `document` (`thread_hide.json`)
/// and the web page (`thread_hide.html`). The thread page is served a page made like them.
library;

// Answers of the forum are split into lines at tag boundaries.
// ignore_for_file: missing_whitespace_between_adjacent_strings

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
import 'package:tsdm_client/features/settings/bloc/settings_bloc.dart';
import 'package:tsdm_client/features/settings/repositories/settings_repository.dart';
import 'package:tsdm_client/features/thread/v1/bloc/thread_bloc.dart';
import 'package:tsdm_client/features/thread/v1/utils/parse_thread_document.dart';
import 'package:tsdm_client/features/thread/v1/utils/thread_page_api.dart';
import 'package:tsdm_client/features/thread/v1/view/thread_page.dart';
import 'package:tsdm_client/features/thread/v1/widgets/collapsing_app_bar.dart';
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
import 'package:tsdm_client/widgets/card/lock_card/locked_card.dart';
import 'package:tsdm_client/widgets/card/post_card/post_card.dart';
import 'package:tsdm_client/widgets/munched_html.dart';
import 'package:universal_html/parsing.dart';

const _alice = UserLoginInfo(username: 'Alice', uid: 1000);

/// The button of a part hidden until the account replies.
final Finder _replyButton = find.byKey(const ValueKey('locked-reply'));

/// The card of a part hidden until the account replies.
final Finder _replyCard = find.ancestor(of: find.text(t.lockedCard.reply.title), matching: find.byType(LockedCard));

String _recorded(String name) => File('test/data/tsdmapp/$name').readAsStringSync();

/// The first floor of the recorded thread on each data path: a part hidden until the account replies, then one hidden
/// by points.
final _floors = <String, Post Function()>{
  "the forum's app API, from its fields": () =>
      threadPageFromApi(jsonDecode(_recorded('thread_v3_hide.json')) as Map<String, dynamic>, 1).postList.first,
  'a plugin before 2.1.0, from its document': () =>
      parseThreadDocument(tsdmAppPageDocument(_recorded('thread_hide.json')), 1).postList.first,
  'the web page': () => parseThreadDocument(parseHtmlDocument(_recorded('thread_hide.html')), 1).postList.first,
};

/// The card shows nothing that needs these.
Post _bare(Post post) => post.copyWith(
  author: User(name: post.author.name, uid: post.author.uid, url: post.author.url),
  userBriefProfile: null,
  postMedals: null,
  badge: null,
  secondBadge: null,
  signature: null,
  pokemon: null,
  checkin: null,
);

/// The thread page above a floor, its floors read back from an offline copy when [offline].
final class _ThreadOnScreen extends Fake implements ThreadBloc {
  _ThreadOnScreen({required this.offline});

  final bool offline;

  @override
  ThreadState get state => ThreadState(
    tid: '9199356',
    status: ThreadStatus.success,
    offlineSavedAt: offline ? DateTime(2026, 12) : null,
  );

  @override
  Stream<ThreadState> get stream => const Stream.empty();

  @override
  bool get isClosed => false;
}

/// The thread on the fake forum and its one floor.
const _tid = '9600001';
const _pid = 9700001;

/// The first page of the thread as the web page: Bob's floor with a part hidden until the account replies (the markup
/// of `thread_hide.html`), and the quick reply form; [closed]: the forum's notice of a closed thread in the form in
/// place of its text box; [guest]: the page a guest is served, the form asking for a login in place of its text box
/// (`fastpostform_guest_x5.html`), which is no closed thread.
String _page({required bool closed, bool guest = false}) =>
    '<html><head><link rel="canonical" href="forum.php?mod=viewthread&tid=$_tid" /></head><body>'
    '<input type="hidden" name="srhfid" value="2" />'
    '<div id="postlist"><h1 class="ts"><span id="thread_subject">Thread title</span></h1><div class="bm">'
    '<div id="post_$_pid"><table><tbody><tr><td class="pls"></td><td class="plc"><div class="pi"><strong>'
    '<a href="forum.php?mod=redirect&goto=findpost&pid=$_pid"><em>1</em></a></strong>'
    '<div class="authi"><a href="home.php?mod=space&amp;uid=1001" class="xi2">Bob</a></div></div>'
    '<div class="pct"><div class="pcb"><div class="t_fsz"><table cellspacing="0" cellpadding="0"><tr>'
    '<td class="t_f" id="postmessage_$_pid">'
    '<script type="text/javascript">replyreload += \',\' + $_pid;</script>公開介紹 '
    '<div class="locked">${guest ? '游客' : 'Alice'}，如果您要查看本帖隐藏内容请'
    '<a href="forum.php?mod=post&amp;action=reply&amp;fid=2&amp;tid=$_tid" '
    'onclick="showWindow(\'reply\', this.href)">回复</a></div> 結尾公開</td></tr></table></div>'
    '</div></div></td></tr></tbody></table></div>'
    '</div></div>'
    '<form method="post" autocomplete="off" id="fastpostform" '
    'action="forum.php?mod=post&amp;action=reply&amp;fid=2&amp;tid=$_tid&amp;extra=&amp;replysubmit=yes'
    '&amp;infloat=yes&amp;handlekey=fastpost">'
    '<div class="area">${_area(closed: closed, guest: guest)}</div>'
    '<input type="hidden" name="formhash" value="XXXXXXXX" />'
    '<input type="hidden" name="posttime" value="1700000000" />'
    '<input type="hidden" name="subject" value="  " />'
    '</form></body></html>';

/// What the quick reply form has where its text box goes, see [_page].
String _area({required bool closed, required bool guest}) => closed
    ? '<div class="pt hm">抱歉，本主题已关闭，不再接受新内容</div>'
    : guest
    ? '<div class="pt hm">您需要登录后才可以回帖 <a href="member.php?mod=logging&amp;action=login">登录</a> | '
          '<a href="member.php?mod=register">立即注册</a></div>'
    : '<textarea name="message"></textarea>';

/// The forum serving the page of the thread to every request (a forum without the plugin); [closed]: the thread takes
/// no more replies; [guest]: the page a guest is served.
final class _Forum implements HttpClientAdapter {
  bool closed = false;
  bool guest = false;

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    await requestStream?.drain<void>();
    return ResponseBody.fromBytes(
      utf8.encode(_page(closed: closed, guest: guest)),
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
final class _OfflineAdapter implements HttpClientAdapter {
  @override
  Future<ResponseBody> fetch(RequestOptions options, Stream<Uint8List>? requestStream, Future<void>? cancelFuture) {
    throw DioException.connectionError(requestOptions: options, reason: 'offline');
  }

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
    await LocaleSettings.setLocale(AppLocale.zhCn);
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
        ImageCacheProvider(NetClientProvider.buildNoCookie(dio: Dio()..httpClientAdapter = _OfflineAdapter())),
      );
    await settings.init();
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

  group('on a floor', () {
    /// [child] on the screen of Alice's account, or of a guest when [user] is null.
    Future<void> pump(WidgetTester tester, Widget child, {UserLoginInfo? user = _alice}) async {
      final auth = AuthenticationRepository(user: user);
      addTearDown(auth.dispose);
      await tester.pumpWidget(
        RepositoryProvider<AuthenticationRepository>.value(
          value: auth,
          child: BlocProvider<SettingsBloc>.value(
            value: settingsBloc,
            child: TranslationProvider(
              child: MaterialApp(
                home: Scaffold(body: SingleChildScrollView(child: child)),
              ),
            ),
          ),
        ),
      );
      await tester.pump();
    }

    Future<void> tapReply(WidgetTester tester) async {
      await tester.ensureVisible(_replyButton);
      await tester.tap(_replyButton);
      await tester.pump();
    }

    for (final MapEntry(key: path, value: floorOf) in _floors.entries) {
      testWidgets('$path: the card of the part hidden until replied opens the reply', (tester) async {
        final floor = floorOf();
        expect(floor.postID, '3976');
        var replied = 0;
        await pump(tester, PostCard(_bare(floor), onReplyToThread: () => replied++));
        expect(_replyCard, findsOneWidget);
        expect(find.text(t.lockedCard.points.title), findsOneWidget);
        expect(_replyButton, findsOneWidget, reason: 'the part hidden by points is opened by no reply');
        expect(find.descendant(of: _replyCard, matching: _replyButton), findsOneWidget);
        expect(find.descendant(of: _replyButton, matching: find.text(t.lockedCard.reply.detailReply)), findsOneWidget);
        // The notice stays as the forum words it.
        expect(
          find.descendant(of: _replyCard, matching: find.textContaining('以查看该部分内容', findRichText: true)),
          findsOneWidget,
        );

        await tapReply(tester);
        expect(replied, 1);
      });
    }

    testWidgets('the account cannot reply now (a closed thread, no reply form): no button', (tester) async {
      await pump(tester, PostCard(_bare(_floors['the web page']!())));
      expect(_replyCard, findsOneWidget);
      expect(_replyButton, findsNothing);
    });

    testWidgets('a guest, given the reply all the same (a reply bar sends nothing before a login): no button', (
      tester,
    ) async {
      var replied = 0;
      await pump(tester, PostCard(_bare(_floors['the web page']!()), onReplyToThread: () => replied++), user: null);
      expect(_replyCard, findsOneWidget);
      expect(_replyButton, findsNothing);
      expect(replied, 0);
    });

    testWidgets('a floor read back from an offline copy of the thread: no button', (tester) async {
      final floor = _bare(_floors['the web page']!());
      final locked = Locked.fromLockDivNode(parseHtmlDocument(floor.data).querySelector('div.locked')!);
      expect(locked.lockedWithReply, isTrue);
      var replied = 0;
      // The floor, and a card given the reply itself.
      for (final shown in [
        PostCard(floor, onReplyToThread: () => replied++),
        LockedCard(locked, onReplyToThread: () => replied++),
      ]) {
        for (final offline in [false, true]) {
          await tester.pumpWidget(const SizedBox());
          await pump(
            tester,
            BlocProvider<ThreadBloc>.value(
              value: _ThreadOnScreen(offline: offline),
              child: shown,
            ),
          );
          expect(_replyCard, findsOneWidget);
          expect(
            _replyButton,
            offline ? findsNothing : findsOneWidget,
            reason: '${shown.runtimeType}, offline $offline',
          );
        }
      }
      expect(replied, 0);
    });

    testWidgets('the content outside a floor (a notice, the floor shared as a picture): no button', (tester) async {
      await pump(tester, MunchedHtml(_floors['the web page']!().data));
      expect(_replyCard, findsOneWidget);
      expect(_replyButton, findsNothing);
    });

    testWidgets("kept with the content in the thread page's cache: the reply of the floor showing it now", (
      tester,
    ) async {
      final cache = MunchCache();
      final floor = _bare(_floors["the forum's app API, from its fields"]!());
      var first = 0;
      var second = 0;
      Widget shown(VoidCallback? onReplyToThread) => MunchCacheScope(
        cache: cache,
        child: PostCard(floor, onReplyToThread: onReplyToThread),
      );

      await pump(tester, shown(() => first++));
      final card = tester.widget<LockedCard>(_replyCard);
      expect(card.onReplyToThread, isNull, reason: 'munched with the content: nothing given to it');
      await tapReply(tester);
      expect((first, second), (1, 0));

      // Scrolled away (the card is not kept alive) and built again: a new card takes the content back.
      await pump(tester, const SizedBox());
      await pump(tester, shown(() => second++));
      expect(tester.widget<LockedCard>(_replyCard), same(card), reason: 'taken back from the cache');
      await tapReply(tester);
      expect((first, second), (1, 1));

      // The thread closed when the page was loaded again: the same floor, no reply.
      await pump(tester, shown(null));
      expect(tester.widget<LockedCard>(_replyCard), same(card));
      expect(_replyButton, findsNothing);
    });

    testWidgets('an exchange that needs a reply first keeps its own button', (tester) async {
      final floor = _bare(_floors["the forum's app API, from its fields"]!()).copyWith(
        locked: [
          Locked.purchase(
            price: 8,
            purchasedCount: 3,
            tid: '9199356',
            pid: '3976',
            exchangeCredit: '天使币',
            needsReply: true,
          ),
        ],
      );
      var replied = 0;
      await pump(tester, PostCard(floor, onReplyToThread: () => replied++));
      final exchange = find.byKey(const ValueKey('exchange-reply-first'));
      expect(exchange, findsOneWidget);
      expect(find.descendant(of: exchange, matching: find.text(t.lockedCard.exchange.replyFirst)), findsOneWidget);
      expect(_replyButton, findsOneWidget);
      expect(find.descendant(of: _replyCard, matching: exchange), findsNothing);

      await tester.ensureVisible(exchange);
      await tester.tap(exchange);
      await tapReply(tester);
      expect(replied, 2);
    });
  });

  group('the thread page', () {
    /// Let the requests (real futures) and the frames they cause finish.
    Future<void> settle(WidgetTester tester) async {
      for (var i = 0; i < 6; i++) {
        await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 40)));
        await tester.pump(const Duration(milliseconds: 100));
      }
      await tester.pumpAndSettle();
    }

    /// The thread page read with Alice's account, or as a guest when [user] is null.
    Future<void> pumpThread(WidgetTester tester, {UserLoginInfo? user = _alice}) async {
      final auth = AuthenticationRepository(user: user);
      final blocks = UserBlockRepository(storage);
      final info = NotificationInfoRepository();
      final counts = NotificationStateCubit(info);
      final cubit = UserBlockCubit(repository: blocks, currentUid: () => user?.uid, authStatus: auth.status);
      final history = ThreadVisitHistoryBloc(ThreadVisitHistoryRepo(storage));
      final router = GoRouter(
        routes: [
          GoRoute(
            path: '/',
            builder: (_, _) => const ThreadPage(
              threadID: _tid,
              findPostID: null,
              pageNumber: '1',
              overrideReverseOrder: false,
              overrideWithExactOrder: null,
            ),
          ),
        ],
      );
      addTearDown(() async {
        router.dispose();
        await cubit.close();
        await history.close();
        await info.dispose();
        await counts.close();
        await blocks.dispose();
        await auth.dispose();
      });
      await tester.pumpWidget(
        TranslationProvider(
          child: MultiRepositoryProvider(
            providers: [
              RepositoryProvider<AuthenticationRepository>.value(value: auth),
              RepositoryProvider<FavoriteRepository>(create: (_) => FavoriteRepository()),
            ],
            child: MultiBlocProvider(
              providers: [
                BlocProvider<SettingsBloc>.value(value: settingsBloc),
                BlocProvider<UserBlockCubit>.value(value: cubit),
                BlocProvider<ThreadVisitHistoryBloc>.value(value: history),
                BlocProvider<NotificationBloc>.value(value: _Notifications()),
                BlocProvider<NotificationStateCubit>.value(value: counts),
              ],
              child: MaterialApp.router(routerConfig: router, scaffoldMessengerKey: snackbarKey),
            ),
          ),
        ),
      );
      await settle(tester);
      expect(find.byType(PostList), findsOneWidget);
    }

    /// Take the page down and let the timers of its indicators run out.
    Future<void> unpump(WidgetTester tester) async {
      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(seconds: 3));
    }

    /// Shown part of the app bar.
    double appBarShown(WidgetTester tester) => tester.widget<CollapsingAppBar>(find.byType(CollapsingAppBar)).shown;

    /// Height of the reply bar (and the banner above it) on screen.
    double bottomBarsHeight(WidgetTester tester) =>
        tester.getSize(find.byKey(const ValueKey('thread-bottom-bars'))).height;

    testWidgets('reading immersed: the button brings the bars back and opens the editor', (tester) async {
      await pumpThread(tester);
      expect(_replyCard, findsOneWidget);
      expect(_replyButton, findsOneWidget);
      final bottom = bottomBarsHeight(tester);
      expect(bottom, greaterThan(0));

      // A tap on the floors nothing in them takes: the bars go.
      await tester.tap(find.descendant(of: find.byType(PostList), matching: find.text('Thread title')));
      await tester.pumpAndSettle();
      expect(appBarShown(tester), 0);
      expect(bottomBarsHeight(tester), 0);

      await tester.tap(_replyButton);
      await tester.pumpAndSettle();
      expect(appBarShown(tester), 1);
      expect(bottomBarsHeight(tester), bottom);
      expect(find.byType(BottomSheet), findsOneWidget, reason: 'the editor of the reply to the thread');
      expect(
        FocusManager.instance.primaryFocus?.context?.findAncestorWidgetOfExactType<BottomSheet>(),
        isNotNull,
        reason: 'the editor has the focus',
      );

      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      await unpump(tester);
    });

    testWidgets('a closed thread: the card without the button', (tester) async {
      forum.closed = true;
      await pumpThread(tester);
      expect(_replyCard, findsOneWidget);
      expect(_replyButton, findsNothing);
      await unpump(tester);
    });

    testWidgets('a guest: the card without the button, the reply bar asks for a login', (tester) async {
      forum.guest = true;
      await pumpThread(tester, user: null);
      // A guest's page is no closed thread and has the reply form: the page gives the floors the reply all the same.
      expect(tester.widget<PostCard>(find.byType(PostCard)).onReplyToThread, isNotNull);
      expect(_replyCard, findsOneWidget);
      expect(_replyButton, findsNothing);
      expect(find.text(t.threadPage.needLogin), findsWidgets);
      await unpump(tester);
    });
  });
}
