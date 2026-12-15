/// B8: a page with a reply bar (a thread, a notice, a private message and its full history) stops the local draft of
/// its bar when it goes. The autosaver of the bar listens to the drafts store for drafts arriving, and the store lives
/// as long as the app: nothing disposed the autosaver, so every such page opened stayed reachable from the store, its
/// listener still reacting to the drafts arriving.
///
/// * once the page is left nothing of it listens to the store, and what the bar held is written all the same, also
///   when the page goes within the autosave interval, the editor open;
/// * the thread page dropping its bar while it loads again keeps it: the bar built then still writes, still listened;
/// * the "復原" of a discarded draft tapped once the page is gone still stores the draft, and nothing breaks;
/// * a floor picked while the store is still at work, the page left before it answered: the draft of the thread keeps
///   what was written (the text was moving to the floor, which the page gone never writes).
///
/// Synthetic pages and accounts only: no network.
library;

import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_bbcode_editor/flutter_bbcode_editor.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:talker_flutter/talker_flutter.dart';
import 'package:tsdm_client/constants/url.dart';
import 'package:tsdm_client/extensions/bbcode_editor_controller.dart';
import 'package:tsdm_client/features/authentication/repository/authentication_repository.dart';
import 'package:tsdm_client/features/blocking/cubit/user_block_cubit.dart';
import 'package:tsdm_client/features/blocking/repository/user_block_repository.dart';
import 'package:tsdm_client/features/blocking/utils/thread_author_cache.dart';
import 'package:tsdm_client/features/chat/view/chat_history_page.dart';
import 'package:tsdm_client/features/chat/view/chat_page.dart';
import 'package:tsdm_client/features/editor/repository/recent_emoji_store.dart';
import 'package:tsdm_client/features/editor/widgets/rich_editor.dart';
import 'package:tsdm_client/features/favorite/repository/favorite_repository.dart';
import 'package:tsdm_client/features/local_draft/models/local_draft.dart';
import 'package:tsdm_client/features/local_draft/repository/local_draft_store.dart';
import 'package:tsdm_client/features/local_draft/utils/draft_autosaver.dart';
import 'package:tsdm_client/features/notification/bloc/notification_bloc.dart';
import 'package:tsdm_client/features/notification/bloc/notification_state_cubit.dart';
import 'package:tsdm_client/features/notification/models/models.dart';
import 'package:tsdm_client/features/notification/repository/notification_info_repository.dart';
import 'package:tsdm_client/features/notification/view/notification_detail_page.dart';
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
import 'package:tsdm_client/widgets/reply_bar/reply_bar.dart';

Translations get tr => LocaleSettings.instance.currentTranslations;

const _alice = UserLoginInfo(username: 'Alice', uid: 1000);
const _bob = UserLoginInfo(username: 'Bob', uid: 1001);

const _tid = '9600001';
const _pid = '9700002';

/// The draft of the reply to the thread, of its floor, and of a private message to Alice (the member of the
/// conversation fixtures).
final _threadKey = LocalDraftKey.threadReply(_tid);
final _floorKey = LocalDraftKey.floorReply(_tid, _pid);
final _messageKey = LocalDraftKey.message('1000');

/// The reply link of the floor (`repquote`: the forum quotes the floor and tells its author).
const _floorAction = 'forum.php?mod=post&action=reply&fid=2&tid=$_tid&repquote=$_pid&extra=&page=1';

const _noticeUrl = '$baseUrl/forum.php?mod=redirect&goto=findpost&pid=$_pid&ptid=$_tid';

/// The page of the thread, to the thread page and to the notice: the floor of Bob with its reply link, and the fast
/// reply form of a thread open for replies.
final _threadPage =
    '''
<html><head><link rel="canonical" href="forum.php?mod=viewthread&tid=$_tid" /></head><body>
<form id="scbar_form"><input type="hidden" name="srhfid" value="2" /></form>
<div id="postlist"><h1 class="ts"><span id="thread_subject">Thread title</span></h1><div class="bm">
<div id="post_$_pid"><table><tbody><tr>
<td class="pls"></td>
<td class="plc"><div class="pi"><strong><a href="forum.php?mod=redirect&goto=findpost&pid=$_pid"><em>2</em></a>
</strong><div class="authi"><a href="home.php?mod=space&amp;uid=1001" class="xi2">Bob</a></div></div>
<div class="pct"><div class="pcb"><div class="t_f" id="postmessage_$_pid">@Alice floor text</div></div></div>
<div class="po hin"><div class="pob cl"><em>
<a class="fastre" href="${_floorAction.replaceAll('&', '&amp;')}" onclick="showWindow('reply', this.href)">回复</a>
</em></div></div></td>
</tr></tbody></table></div>
</div></div>
<form method="post" id="fastpostform" action="forum.php?mod=post&amp;action=reply&amp;fid=2&amp;tid=$_tid&amp;extra=&amp;replysubmit=yes&amp;infloat=yes&amp;handlekey=fastpost">
<div class="area"><textarea rows="6" cols="80" name="message" id="fastpostmessage" class="pt"></textarea></div>
<input type="hidden" name="posttime" id="posttime" value="1700000000" />
<input type="hidden" name="formhash" value="XXXXXXXX" />
<input type="hidden" name="subject" value="  " />
</form>
</body></html>''';

/// The reply window of the floor, as the forum serves it to the reply link.
const _replyWindow =
    '''
<?xml version="1.0" encoding="utf-8"?>
<root><![CDATA[<form method="post" id="postform" action="forum.php?mod=post&amp;action=reply&amp;fid=2&amp;tid=$_tid&amp;extra=page%3D1&amp;replysubmit=yes&amp;infloat=yes&amp;handlekey=reply">
<input type="hidden" name="formhash" value="XXXXXXXX" />
<input type="hidden" name="handlekey" value="reply" />
<input type="hidden" name="noticeauthor" value="x" />
<input type="hidden" name="noticetrimstr" value="[quote]floor text[/quote]" />
<input type="hidden" name="noticeauthormsg" value="floor text" />
<input type="hidden" name="reppid" value="$_pid" />
<input type="hidden" name="reppost" value="$_pid" />
<input type="hidden" name="usesig" value="1" />
</form>]]></root>''';

String _data(String name) => File('test/data/$name').readAsStringSync();

/// The dialog of the private messages with Alice, and their full history.
final String _dialog = _data('chat_dialog_x5.xml');
final String _history = _data('chat_history_bare_url_x5.html');

/// The forum: the page of the thread (every other page asked), the reply window of its floor, the dialog with Alice
/// and its history. Nothing is posted here.
final class _Forum implements HttpClientAdapter {
  /// While set, the page of the thread is answered only once it completes: the thread page shows its loading state.
  Completer<void>? gate;

  @override
  Future<ResponseBody> fetch(RequestOptions options, Stream<Uint8List>? requestStream, Future<void>? cancel) async {
    await requestStream?.drain<void>();
    final q = options.uri.queryParameters;
    final String answer;
    final String type;
    if (options.method != 'GET') {
      throw DioException.connectionError(requestOptions: options, reason: 'nothing is posted here');
    } else if (q['op'] == 'showmsg') {
      (answer, type) = (_dialog, 'text/xml');
    } else if (q['subop'] == 'view') {
      (answer, type) = (_history, 'text/html');
    } else if (q['mod'] == 'post') {
      if (q['repquote'] == null) {
        // The window of the reply to the thread: only a hint for the editor, read again when sending.
        throw DioException.connectionError(requestOptions: options, reason: 'offline');
      }
      (answer, type) = (_replyWindow, 'text/xml');
    } else {
      await gate?.future;
      (answer, type) = (_threadPage, 'text/html');
    }
    return ResponseBody.fromString(
      answer,
      200,
      headers: {
        Headers.contentTypeHeader: ['$type; charset=utf-8'],
      },
    );
  }

  @override
  void close({bool force = false}) {}
}

/// Every image request fails at once.
final class _OfflineAdapter implements HttpClientAdapter {
  @override
  Future<ResponseBody> fetch(RequestOptions options, Stream<Uint8List>? requestStream, Future<void>? cancel) =>
      throw DioException.connectionError(requestOptions: options, reason: 'offline');

  @override
  void close({bool force = false}) {}
}

/// Notification bloc with a fixed state, events ignored.
final class _Notifications extends Fake implements NotificationBloc {
  @override
  NotificationState get state => const NotificationState(status: NotificationStatus.success);

  @override
  Stream<NotificationState> get stream => const Stream.empty();

  @override
  void add(NotificationEvent event) {}

  @override
  bool get isClosed => false;

  @override
  Future<void> close() async {}
}

const _screen = Size(420, 900);

Finder _box() => find.byKey(const ValueKey('reply-bar-field'));

Finder _home() => find.text('home');

Finder _banner() => find.byKey(const ValueKey('draft-offer-banner'));

Finder _deleted() => find.text(tr.localDraft.deleted);

Finder _undo() => find.widgetWithText(SnackBarAction, tr.localDraft.undo);

/// A few frames with real time in between, for the database, the store and the fake network; [rounds] times 50 ms of
/// the test's time, far less than the autosave interval in all.
Future<void> _settle(WidgetTester tester, {int rounds = 8}) async {
  for (var i = 0; i < rounds; i++) {
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
    await tester.pump(const Duration(milliseconds: 50));
  }
}

/// [future], once the frames let it complete (the work of the page runs in the fake time of the test).
Future<T> _wait<T>(WidgetTester tester, Future<T> future) async {
  var done = false;
  late T value;
  unawaited(
    future.then((v) {
      value = v;
      done = true;
    }),
  );
  for (var i = 0; i < 50 && !done; i++) {
    await tester.pump(const Duration(milliseconds: 10));
  }
  expect(done, isTrue, reason: 'the store answered');
  return value;
}

/// [future] of a drafts store keeping files: real time for the files in between the frames.
Future<T> _withFiles<T>(WidgetTester tester, Future<T> future) async {
  var done = false;
  late T value;
  unawaited(
    future.then((v) {
      value = v;
      done = true;
    }),
  );
  for (var i = 0; i < 100 && !done; i++) {
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 10)));
    await tester.pump(const Duration(milliseconds: 10));
  }
  expect(done, isTrue, reason: 'the store answered');
  return value;
}

/// Let the queued work of the drafts store (in memory, on microtasks) and the frames it causes finish.
Future<void> _io(WidgetTester tester) async {
  await _wait(tester, getIt.get<LocalDraftStore>().pendingWrites);
  await tester.pump();
}

/// The back button: closes the editor when it is open, else leaves the page ([_untilGone] then).
Future<void> _back(WidgetTester tester) async {
  await tester.binding.handlePopRoute();
  await _settle(tester);
}

/// Frames of 100 ms of the test's time until the page of the reply box went (its route's exit transition), at most
/// 1.2 s: what was written meanwhile is not written by the autosave interval.
Future<void> _untilGone(WidgetTester tester) async {
  for (var i = 0; i < 12 && _box().evaluate().isNotEmpty; i++) {
    await tester.pump(const Duration(milliseconds: 100));
  }
  await _io(tester);
  expect(_home(), findsOneWidget);
  expect(_box(), findsNothing, reason: 'the page is gone');
}

/// Take the app down and let the timers of its indicators and of the messages run out.
Future<void> _unpump(WidgetTester tester) async {
  await tester.pumpWidget(const SizedBox());
  await _io(tester);
  await tester.pump(const Duration(seconds: 5));
}

void main() {
  late AppDatabase db;
  late StorageProvider storage;
  late SettingsRepository settings;
  late SettingsBloc settingsBloc;
  late UserBlockRepository blocks;
  late LocalDraftStore drafts;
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
    drafts = LocalDraftStore.memory();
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
      )
      ..registerSingleton<LocalDraftStore>(drafts)
      ..registerSingleton<RecentEmojiStore>(RecentEmojiStore.memory());
    await settings.init();
    settingsBloc = SettingsBloc(settingsRepository: settings, fragmentsRepository: FragmentsRepository());
    blocks = UserBlockRepository(storage);
    ThreadAuthorCache.clear();
  });

  tearDown(() async {
    await settingsBloc.close();
    await blocks.dispose();
    await getIt.get<ImageCacheProvider>().dispose();
    await getIt.reset();
    await settings.dispose();
    await db.close();
  });

  /// The app showing [location] (`/thread`, `/notice`, `/chat` or `/history`) over its home page, read by [user];
  /// returns once the reply box of the page is there.
  Future<GoRouter> pumpPage(WidgetTester tester, String location, {UserLoginInfo user = _alice}) async {
    tester.view
      ..physicalSize = _screen
      ..devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final auth = AuthenticationRepository(user: user);
    final info = NotificationInfoRepository();
    final counts = NotificationStateCubit(info);
    final history = ThreadVisitHistoryBloc(ThreadVisitHistoryRepo(storage));
    final blockCubit = UserBlockCubit(
      repository: blocks,
      currentUid: () => auth.currentUser?.uid,
      authStatus: auth.status,
      retryDelays: const [],
    );
    final router = GoRouter(
      initialLocation: location,
      routes: [
        GoRoute(
          path: '/',
          builder: (_, _) => const Scaffold(body: Center(child: Text('home'))),
          routes: [
            GoRoute(
              path: 'thread',
              builder: (_, _) => const ThreadPage(
                threadID: _tid,
                findPostID: null,
                pageNumber: '1',
                overrideReverseOrder: false,
                overrideWithExactOrder: null,
              ),
            ),
            GoRoute(
              path: 'notice',
              builder: (_, _) => const NoticeDetailPage(url: _noticeUrl, noticeType: NoticeType.reply),
            ),
            GoRoute(
              path: 'chat',
              builder: (_, _) => const ChatPage(username: 'Alice', uid: '1000'),
            ),
            GoRoute(
              path: 'history',
              builder: (_, _) => const ChatHistoryPage(uid: '1000'),
            ),
          ],
        ),
      ],
    );
    addTearDown(() async {
      router.dispose();
      await blockCubit.close();
      await history.close();
      await counts.close();
      await info.dispose();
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
              BlocProvider<UserBlockCubit>.value(value: blockCubit),
              BlocProvider<NotificationBloc>.value(value: _Notifications()),
              BlocProvider<NotificationStateCubit>.value(value: counts),
              BlocProvider<ThreadVisitHistoryBloc>.value(value: history),
            ],
            child: MaterialApp.router(routerConfig: router, scaffoldMessengerKey: snackbarKey),
          ),
        ),
      ),
    );
    for (var i = 0; i < 100 && _box().evaluate().isEmpty; i++) {
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 10)));
      await tester.pump(const Duration(milliseconds: 16));
    }
    await _settle(tester);
    expect(_box(), findsOneWidget, reason: 'the page and its reply box are there');
    expect(drafts.arrivedListened, isTrue, reason: 'the bar of the page listens to the store for drafts arriving');
    return router;
  }

  /// Open the editor from the box and write [text] in it.
  Future<void> write(WidgetTester tester, String text) async {
    await tester.tap(_box());
    await _settle(tester, rounds: 4);
    expect(find.byType(RichEditor), findsOneWidget, reason: 'the editor opened');
    tester.widget<RichEditor>(find.byType(RichEditor)).controller.insertBBCode(text);
    await tester.pump();
  }

  /// The draft stored for [user] under [key], null when none is.
  Future<LocalDraft?> stored(WidgetTester tester, LocalDraftKey key, {UserLoginInfo user = _alice}) =>
      _wait(tester, drafts.load(user.uid!, key));

  /// Leave the page at once (the app goes home, the editor may be open), within the autosave interval.
  Future<void> goHome(WidgetTester tester, GoRouter router) async {
    router.go('/');
    await _untilGone(tester);
  }

  testWidgets('the thread left within the autosave interval, the editor open: what was written is the draft of the '
      'thread, nothing of the page listens to the store any more', (tester) async {
    final router = await pumpPage(tester, '/thread');
    await write(tester, 'reply being written');
    expect(await stored(tester, _threadKey), isNull, reason: 'not written yet: the interval did not pass');

    await goHome(tester, router);
    expect((await stored(tester, _threadKey))?.body, 'reply being written', reason: 'written when the page went');
    expect(drafts.arrivedListened, isFalse, reason: 'nothing of the page listens to the store');
    expect(tester.takeException(), isNull);
    await _unpump(tester);
  });

  testWidgets('the thread loaded again drops its bar and builds a new one: still listened, the new bar writes; left, '
      'nothing listens', (tester) async {
    final router = await pumpPage(tester, '/thread');
    forum.gate = Completer<void>();
    BlocProvider.of<ThreadBloc>(tester.element(find.byType(PostList))).add(ThreadRefreshRequested());
    await _settle(tester);
    expect(_box(), findsNothing, reason: 'no reply bar while the page loads');
    expect(drafts.arrivedListened, isTrue, reason: 'the page stays: its bar comes back');
    forum.gate!.complete();
    forum.gate = null;
    for (var i = 0; i < 100 && _box().evaluate().isEmpty; i++) {
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 10)));
      await tester.pump(const Duration(milliseconds: 16));
    }
    await _settle(tester);
    expect(_box(), findsOneWidget, reason: 'the bar is back');
    expect(drafts.arrivedListened, isTrue);

    await write(tester, 'written after the reload');
    await _back(tester);
    expect(find.byType(RichEditor), findsNothing, reason: 'the editor closed');
    await _io(tester);
    expect((await stored(tester, _threadKey))?.body, 'written after the reload', reason: 'the new bar writes');

    await goHome(tester, router);
    expect(drafts.arrivedListened, isFalse, reason: 'nothing of the page listens to the store');
    expect(tester.takeException(), isNull);
    await _unpump(tester);
  });

  testWidgets('a notice: the reply to its floor written, the editor closed, the page left with the back button: the '
      'draft of the floor is kept, nothing listens', (tester) async {
    await pumpPage(tester, '/notice');
    await write(tester, 'reply to the floor');
    await _back(tester);
    expect(find.byType(RichEditor), findsNothing, reason: 'the editor closed');
    expect(_box(), findsOneWidget, reason: 'the page is still there');
    expect(drafts.arrivedListened, isTrue);

    await _back(tester);
    await _untilGone(tester);
    expect((await stored(tester, _floorKey))?.body, 'reply to the floor');
    expect(drafts.arrivedListened, isFalse, reason: 'nothing of the page listens to the store');
    expect(tester.takeException(), isNull);
    await _unpump(tester);
  });

  testWidgets('a private message left within the autosave interval, the editor open: the draft for the member is '
      'kept, nothing listens', (tester) async {
    final router = await pumpPage(tester, '/chat', user: _bob);
    await write(tester, 'message being written');

    await goHome(tester, router);
    expect((await stored(tester, _messageKey, user: _bob))?.body, 'message being written');
    expect(drafts.arrivedListened, isFalse, reason: 'nothing of the page listens to the store');
    expect(tester.takeException(), isNull);
    await _unpump(tester);
  });

  testWidgets('the full history of the private messages left the same way: kept, nothing listens', (tester) async {
    final router = await pumpPage(tester, '/history', user: _bob);
    await write(tester, 'message written in the history');

    await goHome(tester, router);
    expect((await stored(tester, _messageKey, user: _bob))?.body, 'message written in the history');
    expect(drafts.arrivedListened, isFalse, reason: 'nothing of the page listens to the store');
    expect(tester.takeException(), isNull);
    await _unpump(tester);
  });

  testWidgets('the draft offered in the box discarded, the page left, then "復原": the draft is stored again, nothing '
      'of the page gone is used', (tester) async {
    drafts.save(_alice.uid!, LocalDraft(key: _threadKey, body: 'reply kept earlier', updatedAt: DateTime(2026, 12)));
    await _wait(tester, drafts.pendingWrites);
    await pumpPage(tester, '/thread');
    expect(_banner(), findsOneWidget, reason: 'the draft of the thread is offered');

    await tester.tap(find.byKey(const ValueKey('draft-offer-discard')));
    await _settle(tester, rounds: 2);
    await _io(tester);
    expect(await _wait(tester, drafts.list(_alice.uid!)), isEmpty, reason: 'discarded at once');
    expect(_deleted(), findsOneWidget);

    await _back(tester);
    await _untilGone(tester);
    expect(drafts.arrivedListened, isFalse, reason: 'nothing of the page listens to the store');
    expect(_undo(), findsOneWidget, reason: 'the message stays over the page under it');

    await tester.tap(_undo());
    await _settle(tester, rounds: 2);
    await _io(tester);
    expect((await stored(tester, _threadKey))?.body, 'reply kept earlier', reason: 'stored again');
    expect(tester.takeException(), isNull);
    await _unpump(tester);
  });

  testWidgets('a floor picked while the store is still at work, then the page left: the draft of the thread keeps '
      'what was written', (tester) async {
    // A store keeping files, whose every read and write waits while [gate] is held.
    Completer<void>? gate;
    final dir = Directory.systemTemp.createTempSync('reply_bar_saver_disposed_');
    addTearDown(() => dir.deleteSync(recursive: true));
    drafts = LocalDraftStore(
      directory: () async {
        await gate?.future;
        return dir;
      },
    );
    getIt
      ..unregister<LocalDraftStore>()
      ..registerSingleton<LocalDraftStore>(drafts);
    await pumpPage(tester, '/thread');
    await write(tester, 'reply being written');
    await tester.pump(DraftAutosaver.defaultInterval);
    expect((await _withFiles(tester, drafts.load(_alice.uid!, _threadKey)))?.body, 'reply being written');

    gate = Completer<void>();
    final editor = tester.widget<RichEditor>(find.byType(RichEditor)).controller
      ..moveCursorToEnd()
      ..insertBBCode(', and more');
    await tester.pump();
    final text = editor.toForumBBCode();
    expect(text, contains('and more'));
    // The text goes with the editor to the floor: written for the thread first, then looked for a draft of the floor,
    // both waiting on the store.
    tester.widget<ReplyBar>(find.byType(ReplyBar)).controller
      ..replyAction = _floorAction
      ..setHintText('回覆 Bob #2');
    await tester.pump();

    await tester.pumpWidget(const SizedBox());
    expect(drafts.arrivedListened, isFalse, reason: 'the page went: its draft stopped');
    gate.complete();
    gate = null;
    await _withFiles(tester, drafts.pendingWrites);
    expect(
      (await _withFiles(tester, drafts.load(_alice.uid!, _threadKey)))?.body,
      text,
      reason: 'the move to the floor, not finished, takes nothing from the thread',
    );
    expect(tester.takeException(), isNull);
    await _unpump(tester);
  });
}
