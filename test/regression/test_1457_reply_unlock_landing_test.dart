/// After a reply that opens a part hidden until replied, the thread page lands on the floor of that part.
///
/// The page went to the new reply after every reply stored: the last page of a long thread. The floor whose hidden
/// part the reply had just opened was no longer loaded, and nothing said it could be read now; on the web the quick
/// reply reloads such floors in place (the page's `replyreload` list). The page now loads that floor's page again and
/// brings the floor into view; without such a floor among those on screen it lands as before.
///
/// The hidden part is told from the floor's content, the same block on both data paths ([hasReplyLock]); where the
/// page lands is [replyLandingOf]. The recorded pages are those of `test/data/tsdmapp`: answers of the forum's app API
/// built from their fields (`thread_v14_hide_*`, `thread_v3_*`), answers of a plugin before 2.1.0 read from their
/// `document`, and web pages.
library;

// Answers of the forum are split into lines at tag boundaries.
// ignore_for_file: missing_whitespace_between_adjacent_strings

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
import 'package:tsdm_client/features/settings/bloc/settings_bloc.dart';
import 'package:tsdm_client/features/settings/repositories/settings_repository.dart';
import 'package:tsdm_client/features/thread/v1/bloc/thread_bloc.dart';
import 'package:tsdm_client/features/thread/v1/utils/parse_thread_document.dart';
import 'package:tsdm_client/features/thread/v1/utils/reply_landing.dart';
import 'package:tsdm_client/features/thread/v1/utils/thread_page_api.dart';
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
import 'package:tsdm_client/widgets/card/lock_card/locked_card.dart';
import 'package:tsdm_client/widgets/reply_bar/bloc/reply_bloc.dart';
import 'package:universal_html/parsing.dart';

const _alice = UserLoginInfo(username: 'Alice', uid: 1000);
const _bob = 1001;
const _carol = 1002;

/// The thread on the fake forum.
const _tid = '9600001';

/// What the hidden part of the fake thread holds, shown once the account replied.
const _secret = 'REVEALED_1457';

/// The post id of floor [floor] of the fake thread.
int _pidOf(int floor) => 9700000 + floor;

/// The floor the reply of the tests is stored as: the 26th, on the third page.
const _newFloor = 26;

/// The content of a floor with a part hidden until the account replies, as the forum prints it before the reply
/// (the markup of `test/data/tsdmapp/thread_hide.html`) and once [replied] (`thread_v14_hide_replied.json`).
String _hideBody(int pid, {required bool replied}) => replied
    ? '<div class="t_fsz"><table cellspacing="0" cellpadding="0"><tr><td class="t_f" id="postmessage_$pid">'
          '公開介紹 <div class="showhide"><h4>本帖隐藏的内容</h4>$_secret</div><br /> 結尾公開</td></tr></table></div>'
    : '<div class="t_fsz"><table cellspacing="0" cellpadding="0"><tr><td class="t_f" id="postmessage_$pid">'
          '<script type="text/javascript">replyreload += \',\' + $pid;</script>公開介紹 '
          '<div class="locked">Alice，如果您要查看本帖隐藏内容请'
          '<a href="forum.php?mod=post&amp;action=reply&amp;fid=2&amp;tid=$_tid" '
          'onclick="showWindow(\'reply\', this.href)">回复</a></div> 結尾公開</td></tr></table></div>';

String _plainBody(int pid, int floor) =>
    '<div class="t_fsz"><table cellspacing="0" cellpadding="0"><tr>'
    '<td class="t_f" id="postmessage_$pid">floor $floor text</td></tr></table></div>';

/// The fake forum's thread: 25 floors of Bob, ten a page, and the reply of the test as the 26th once it is stored.
/// The floors [hide] hold a part hidden until the account replies ([opened]: it did before); [carol] are the floors
/// Carol wrote.
final class _Thread {
  _Thread({this.hide = const {}, this.carol = const {}, this.opened = false});

  final Set<int> hide;
  final Set<int> carol;

  /// The account replied to the thread: its hidden parts show.
  bool opened;

  /// The reply of the test was stored.
  bool stored = false;

  /// The pages asked before the reply of the test.
  final asked = <int>[];

  /// The pages asked since the reply of the test was stored.
  final askedAfterReply = <int>[];

  String _floor(int floor) {
    final pid = _pidOf(floor);
    final (uid, name) = floor == _newFloor
        ? (_alice.uid!, 'Alice')
        : (carol.contains(floor) ? (_carol, 'Carol') : (_bob, 'Bob'));
    return '<div id="post_$pid"><table><tbody><tr><td class="pls"></td><td class="plc"><div class="pi"><strong>'
        '<a href="forum.php?mod=redirect&goto=findpost&pid=$pid"><em>$floor</em></a></strong>'
        '<div class="authi"><a href="home.php?mod=space&amp;uid=$uid" class="xi2">$name</a></div></div>'
        '<div class="pct"><div class="pcb">'
        '${hide.contains(floor) ? _hideBody(pid, replied: opened) : _plainBody(pid, floor)}'
        '</div></div></td></tr></tbody></table></div>';
  }

  /// Page [page] of the thread as the web page.
  String page(int page) {
    final last = stored ? _newFloor : _newFloor - 1;
    final floors = [for (var floor = (page - 1) * 10 + 1; floor <= page * 10 && floor <= last; floor++) floor];
    final pager = [
      for (var i = 1; i <= 3; i++)
        i == page ? '<strong>$i</strong>' : '<a href="forum.php?mod=viewthread&tid=$_tid&page=$i">$i</a>',
    ].join();
    return '<html><head><link rel="canonical" href="forum.php?mod=viewthread&tid=$_tid" /></head><body>'
        '<div class="pg">$pager<label><input type="text" name="custompage"/>'
        '<span title="共 3 页"> / 3 页</span></label></div>'
        '<div id="postlist"><h1 class="ts"><span id="thread_subject">Thread title</span></h1><div class="bm">'
        '${floors.map(_floor).join('\n')}'
        '</div></div></body></html>';
  }

  /// The forum's answer to the reply it stored: the new post and the page it is on.
  String get storedAnswer =>
      '<?xml version="1.0" encoding="utf-8"?><root><![CDATA[<script type="text/javascript" reload="1">'
      "succeedhandle_fastpost('forum.php?mod=viewthread&tid=$_tid&pid=${_pidOf(_newFloor)}&page=3"
      "#pid${_pidOf(_newFloor)}', '非常感謝，回覆發佈成功', "
      "{'fid':'2','tid':'$_tid','pid':'${_pidOf(_newFloor)}'});</script>]]></root>";
}

/// The forum serving [thread] to every request, a web page each (a forum without the plugin).
final class _Forum implements HttpClientAdapter {
  _Forum(this.thread);

  _Thread thread;

  /// What a page asked waits for before it is answered, as an answer takes its time over a network.
  Future<void>? hold;

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    await requestStream?.drain<void>();
    if (options.method == 'POST') {
      thread
        ..stored = true
        ..opened = true;
      return ResponseBody.fromString(
        thread.storedAnswer,
        200,
        headers: {
          Headers.contentTypeHeader: ['text/xml; charset=utf-8'],
        },
      );
    }
    final page = int.tryParse(options.uri.queryParameters['page'] ?? '') ?? 1;
    (thread.stored ? thread.askedAfterReply : thread.asked).add(page);
    await hold;
    return ResponseBody.fromBytes(
      utf8.encode(thread.page(page)),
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

const _replyParameters = ReplyParameters(
  fid: '2',
  tid: _tid,
  postTime: '1700000000',
  formHash: 'XXXXXXXX',
  subject: '',
  viewerUid: 1000,
);

String _recorded(String name) => File('test/data/tsdmapp/$name').readAsStringSync();

/// The floors of the page built from the fields of the recorded answer [name] of the forum's app API.
List<Post> _apiFloors(String name) =>
    threadPageFromApi(jsonDecode(_recorded(name)) as Map<String, dynamic>, 1).postList;

/// The floors of the recorded answer [name] of a plugin before 2.1.0, read from its `document`.
List<Post> _documentFloors(String name) => parseThreadDocument(tsdmAppPageDocument(_recorded(name)), 1).postList;

/// The floors of the recorded web page [name].
List<Post> _webFloors(String name) => parseThreadDocument(parseHtmlDocument(_recorded(name)), 1).postList;

/// The post ids of the floors of [floors] with a part hidden until the account replies.
List<String> _replyLocked(List<Post> floors) => [
  for (final post in floors)
    if (hasReplyLock(post.data)) post.postID,
];

/// Floor [floor] of the fake thread as the page holds it, loaded on page [page]; [locked]: with a part hidden until
/// the account replies.
Post _post(int floor, {int page = 1, bool locked = false, bool hot = false, int authorUid = _bob}) => Post(
  postID: '${_pidOf(floor)}',
  postFloor: hot ? null : floor,
  author: User(name: authorUid == _carol ? 'Carol' : 'Bob', uid: '$authorUid', url: ''),
  publishTime: DateTime(2026, 12, 9),
  data: locked ? _hideBody(_pidOf(floor), replied: false) : _plainBody(_pidOf(floor), floor),
  replyAction: null,
  rateAction: null,
  lastEditUsername: null,
  lastEditTime: null,
  shareLink: null,
  page: page,
  isDraft: false,
  packetAllTaken: false,
  hot: hot,
);

/// The state of a thread page showing [floors].
ThreadState _showing(List<Post> floors, {int totalPages = 3, bool? reverseOrder, int? exactOrder}) => ThreadState(
  tid: _tid,
  status: ThreadStatus.success,
  postList: floors,
  totalPages: totalPages,
  reverseOrder: reverseOrder,
  exactOrder: exactOrder,
);

void main() {
  setUpAll(() async {
    talker = TalkerFlutter.init(settings: TalkerSettings(enabled: false));
    await LocaleSettings.setLocale(AppLocale.zhTw);
  });

  group('a part hidden until the account replies, told from the content of the floor', () {
    test("an answer of the forum's app API: the floor not replied to, none once replied", () {
      // Floor 4991 is hidden by points, floor 4995 by a password: other blocks of the same kind, no reply opens them.
      expect(_replyLocked(_apiFloors('thread_v14_hide_viewer_not_replied.json')), ['4990']);
      expect(_replyLocked(_apiFloors('thread_v3_hide.json')), ['3976']);
      final replied = _apiFloors('thread_v14_hide_replied.json');
      expect(replied.firstWhere((e) => e.postID == '4990').data, contains('showhide'));
      expect(_replyLocked(replied), isEmpty);
    });

    test('the web page, and the document of a plugin before 2.1.0: the same floor', () {
      expect(_replyLocked(_webFloors('thread_hide.html')), ['3976']);
      expect(_replyLocked(_documentFloors('thread_hide.json')), ['3976']);
    });

    test('a thread to purchase holds none, on any path', () {
      for (final floors in [
        _apiFloors('thread_v3_paid.json'),
        _documentFloors('thread_paid.json'),
        _webFloors('thread_paid.html'),
      ]) {
        expect(floors, isNotEmpty);
        expect(floors.first.data, contains('class="locked"'), reason: 'the purchase block is in the content');
        expect(_replyLocked(floors), isEmpty);
      }
    });

    test('the notice in the text of a floor is no hidden part', () {
      expect(hasReplyLock('<div class="t_f">如果您要查看本帖隐藏内容请回复</div>'), isFalse);
      expect(
        hasReplyLock('<div class="t_f">如果您要查看本帖隐藏内容请<a href="forum.php?mod=post&amp;action=reply">回复</a></div>'),
        isFalse,
      );
      expect(hasReplyLock('<div class="locked">此帖仅作者可见</div>'), isFalse);
      expect(hasReplyLock(_hideBody(1, replied: false)), isTrue);
      expect(hasReplyLock(_hideBody(1, replied: true)), isFalse);
    });
  });

  group('where the page lands after a reply', () {
    const posted = '9700026';

    ReplyLanding landing(ThreadState thread, {String postedPid = posted, int postedPage = 3}) =>
        replyLandingOf(thread, postedPid: postedPid, postedPage: postedPage);

    test("an answer of the forum's app API: the floor with the hidden part, on its page", () {
      final floors = _apiFloors('thread_v14_hide_viewer_not_replied.json');
      expect(landing(_showing(floors, totalPages: 2), postedPage: 2), (pid: '4990', page: 1));
      expect(landing(_showing(_apiFloors('thread_v3_hide.json'), totalPages: 1), postedPage: 1), (
        pid: '3976',
        page: 1,
      ));
    });

    test('the web page, and the document of a plugin before 2.1.0: the same', () {
      for (final floors in [_webFloors('thread_hide.html'), _documentFloors('thread_hide.json')]) {
        expect(landing(_showing(floors, totalPages: 1), postedPage: 1), (pid: '3976', page: 1));
      }
    });

    test('a part open already (replied before), a thread to purchase: the new reply', () {
      for (final floors in [
        _apiFloors('thread_v14_hide_replied.json'),
        _apiFloors('thread_v3_paid.json'),
        _webFloors('thread_paid.html'),
      ]) {
        expect(landing(_showing(floors, totalPages: 2), postedPage: 2), (pid: posted, page: 2));
      }
    });

    test('the page the floor was loaded on, among the pages on screen', () {
      final floors = [
        for (var floor = 1; floor <= 20; floor++) _post(floor, page: (floor - 1) ~/ 10 + 1, locked: floor == 14),
      ];
      expect(landing(_showing(floors)), (pid: '${_pidOf(14)}', page: 2));
    });

    test('several: the first in the order shown, oldest or newest first', () {
      final floors = [for (var floor = 1; floor <= 10; floor++) _post(floor, locked: floor == 3 || floor == 7)];
      expect(landing(_showing(floors)), (pid: '${_pidOf(3)}', page: 1));
      expect(
        landing(_showing(floors.reversed.toList(), reverseOrder: true)),
        (pid: '${_pidOf(7)}', page: 1),
        reason: 'asked newest first, its page is loaded again in that order all the same',
      );
    });

    test('the copy of a hot reply on the first page is passed over: the floor where it is', () {
      final floors = [
        _post(1),
        _post(27, hot: true, locked: true),
        for (var floor = 2; floor <= 10; floor++) _post(floor),
      ];
      expect(landing(_showing(floors)), (pid: posted, page: 3), reason: 'the floor itself is not on screen');
      expect(
        landing(_showing([...floors, _post(27, page: 3, locked: true)])),
        (pid: '${_pidOf(27)}', page: 3),
      );
    });

    test('a floor that is not shown is passed over', () {
      final floors = [
        _post(1),
        _post(2, locked: true, authorUid: _carol),
        _post(3, locked: true),
      ];
      bool hidden(Post post) => post.author.uid == '$_carol';
      expect(
        replyLandingOf(_showing(floors), postedPid: posted, postedPage: 3, hidden: hidden),
        (pid: '${_pidOf(3)}', page: 1),
      );
      expect(
        replyLandingOf(_showing(floors.take(2).toList()), postedPid: posted, postedPage: 3, hidden: hidden),
        (pid: posted, page: 3),
      );
    });

    group('no hidden part on screen: as before', () {
      final floors = [for (var floor = 1; floor <= 10; floor++) _post(floor)];

      test('oldest first: the page of the new reply, a refresh when it is the first', () {
        expect(landing(_showing(floors)), (pid: posted, page: 3));
        expect(landing(_showing(floors), postedPage: 1), (pid: posted, page: null));
        expect(landing(_showing(floors, reverseOrder: false)), (pid: posted, page: 3));
        expect(landing(_showing(floors, reverseOrder: true, exactOrder: 2)), (pid: posted, page: 3));
      });

      test('the forum told no page: the last page known; no post: no floor to scroll to', () {
        expect(landing(_showing(floors, totalPages: 4), postedPage: 0), (pid: posted, page: 4));
        expect(landing(_showing(floors, totalPages: 1), postedPage: 0), (pid: posted, page: null));
        expect(landing(_showing(floors), postedPid: ''), (pid: null, page: 3));
      });

      test('asked newest first: a refresh, the new reply is on the first page', () {
        expect(landing(_showing(floors, reverseOrder: true)), (pid: posted, page: null));
        expect(landing(_showing(floors, exactOrder: 1)), (pid: posted, page: null));
        expect(landing(_showing(floors, reverseOrder: false, exactOrder: 1)), (pid: posted, page: null));
      });

      test('no floor on screen (still loading): the new reply', () {
        expect(landing(_showing(const [])), (pid: posted, page: 3));
      });
    });
  });

  group('the thread page after a reply', () {
    late AppDatabase db;
    late StorageProvider storage;
    late SettingsRepository settings;
    late SettingsBloc settingsBloc;
    late _Forum forum;

    setUp(() async {
      TsdmAppApi.reset();
      db = AppDatabase(NativeDatabase.memory());
      storage = StorageProvider(db, {}, {});
      settings = SettingsRepository(storage);
      forum = _Forum(_Thread());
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

    /// Let the requests of the page go on until [done]: they are real futures of the client, what the page does with
    /// their answers runs with the frames.
    Future<void> pumpUntil(WidgetTester tester, bool Function() done) async {
      for (var i = 0; i < 100 && !done(); i++) {
        await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
        await tester.pump(const Duration(milliseconds: 50));
      }
    }

    /// Let the page finish what it does once its floors are on screen.
    Future<void> settle(WidgetTester tester) async {
      await pumpUntil(tester, () => find.byType(PostList).evaluate().isNotEmpty);
      for (var i = 0; i < 5; i++) {
        await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
        await tester.pump(const Duration(milliseconds: 100));
      }
      await tester.pumpAndSettle();
    }

    /// Pump the first page of [thread] for Alice, settled; [blocked] are the members she blocks.
    Future<ThreadBloc> pumpThread(WidgetTester tester, _Thread thread, {Map<int, String> blocked = const {}}) async {
      forum.thread = thread;
      final auth = AuthenticationRepository(user: _alice);
      final blocks = UserBlockRepository(storage);
      for (final MapEntry(key: uid, value: name) in blocked.entries) {
        await tester.runAsync(() => blocks.block(ownerUid: _alice.uid, uid: uid, username: name));
      }
      final info = NotificationInfoRepository();
      final counts = NotificationStateCubit(info);
      final cubit = UserBlockCubit(repository: blocks, currentUid: () => _alice.uid, authStatus: auth.status);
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
      return BlocProvider.of<ThreadBloc>(tester.element(find.byType(PostList)));
    }

    /// Alice replies to the thread on screen; settled once the page loaded again.
    ///
    /// The page asked again is answered after a frame, as over a network: the list is built anew for the floors that
    /// arrive, which is when it starts on a floor.
    Future<void> reply(WidgetTester tester) async {
      final answered = Completer<void>();
      forum.hold = answered.future;
      BlocProvider.of<ReplyBloc>(
        tester.element(find.byType(PostList)),
      ).add(const ReplyToThreadRequested(replyParameters: _replyParameters, replyMessage: 'hi'));
      await pumpUntil(tester, () => forum.thread.askedAfterReply.isNotEmpty);
      await tester.pump();
      await tester.pump();
      expect(forum.thread.askedAfterReply, isNotEmpty, reason: 'the reply was stored and a page asked again');
      expect(find.byType(PostList), findsNothing, reason: 'the list is gone while the page loads');
      answered.complete();
      await settle(tester);
    }

    /// Take the page down and let the timers of its indicators run out.
    Future<void> unpump(WidgetTester tester) async {
      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(seconds: 3));
    }

    ScrollPosition positionOf(WidgetTester tester) =>
        tester.widget<PostList>(find.byType(PostList)).scrollController.position;

    /// Whether the text [text] of a floor is within the part of the screen the floors take.
    bool inView(WidgetTester tester, String text) {
      final found = find.textContaining(text, findRichText: true);
      return found.evaluate().isNotEmpty && tester.getRect(found).overlaps(tester.getRect(find.byType(PostList)));
    }

    testWidgets('a hidden part of the first floor: its page is loaded again, the part shows', (tester) async {
      final thread = _Thread(hide: {1});
      final bloc = await pumpThread(tester, thread);
      expect(thread.asked, [1]);
      expect(find.byType(LockedCard), findsOneWidget);
      expect(find.textContaining(_secret, findRichText: true), findsNothing);

      await reply(tester);
      expect(find.text(t.threadPage.replySuccess), findsOneWidget);
      expect(thread.askedAfterReply, [1], reason: 'the page of the floor that opened, not the one of the new reply');
      expect(bloc.state.firstPage, 1);
      expect(bloc.state.currentPage, 1);
      expect(find.byType(LockedCard), findsNothing);
      expect(inView(tester, _secret), isTrue);
      await unpump(tester);
    });

    testWidgets('a hidden part of a later floor: the list starts on that floor', (tester) async {
      final thread = _Thread(hide: {5});
      final bloc = await pumpThread(tester, thread);
      expect(inView(tester, 'floor 1 text'), isTrue);

      await reply(tester);
      expect(thread.askedAfterReply.first, 1);
      expect(bloc.state.firstPage, 1);
      expect(inView(tester, _secret), isTrue);
      expect(positionOf(tester).pixels, greaterThan(positionOf(tester).minScrollExtent));
      expect(inView(tester, 'floor 1 text'), isFalse, reason: 'the list starts on the floor that opened');
      await unpump(tester);
    });

    testWidgets('no hidden part on screen: the new reply, as before', (tester) async {
      final thread = _Thread();
      final bloc = await pumpThread(tester, thread);

      await reply(tester);
      expect(thread.askedAfterReply, [3], reason: 'the page the forum stored the reply on');
      expect(bloc.state.firstPage, 3);
      expect(inView(tester, 'floor $_newFloor text'), isTrue);
      expect(positionOf(tester).pixels, greaterThan(positionOf(tester).minScrollExtent));
      await unpump(tester);
    });

    testWidgets('a part already open (replied before) is no reason to stay: the new reply', (tester) async {
      final thread = _Thread(hide: {1}, opened: true);
      await pumpThread(tester, thread);
      expect(find.textContaining(_secret, findRichText: true), findsOneWidget);

      await reply(tester);
      expect(thread.askedAfterReply, [3]);
      await unpump(tester);
    });

    testWidgets('a hidden part in the floor of a blocked member is not shown: the new reply', (tester) async {
      final thread = _Thread(hide: {5}, carol: {5});
      await pumpThread(tester, thread, blocked: {_carol: 'Carol'});
      expect(find.byType(LockedCard), findsNothing, reason: 'the floor is a placeholder');

      await reply(tester);
      expect(thread.askedAfterReply, [3]);
      await unpump(tester);
    });
  });
}
