/// reply-1: a reply sent from a notice (`NoticeDetailPage`, the floor that replied to or mentioned the member) ends as
/// one sent from the thread page:
///
/// 1. the editor closes and the keyboard goes down before "回覆成功" is shown: the page does not resize for the
///    keyboard, and the message was drawn under it while the editor and the keyboard stayed up;
/// 2. the next reply written there still answers the floor of the notice: the reply bar forgets the floor once a reply
///    went out, and the second reply went to the thread instead (nothing quoted, the floor's author not told);
/// 3. only the focus of the notice is dropped: a page opened over it while the reply was on its way (the thread, from
///    the app bar) keeps the field being typed in and its keyboard.
///
/// Synthetic pages and accounts only: no network.
library;

import 'dart:async';
import 'dart:convert';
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
import 'package:tsdm_client/features/authentication/repository/authentication_repository.dart';
import 'package:tsdm_client/features/blocking/cubit/user_block_cubit.dart';
import 'package:tsdm_client/features/blocking/repository/user_block_repository.dart';
import 'package:tsdm_client/features/blocking/utils/thread_author_cache.dart';
import 'package:tsdm_client/features/editor/repository/recent_emoji_store.dart';
import 'package:tsdm_client/features/editor/widgets/rich_editor.dart';
import 'package:tsdm_client/features/favorite/repository/favorite_repository.dart';
import 'package:tsdm_client/features/local_draft/repository/local_draft_store.dart';
import 'package:tsdm_client/features/notification/bloc/notification_bloc.dart';
import 'package:tsdm_client/features/notification/bloc/notification_state_cubit.dart';
import 'package:tsdm_client/features/notification/models/models.dart';
import 'package:tsdm_client/features/notification/repository/notification_info_repository.dart';
import 'package:tsdm_client/features/notification/view/notification_detail_page.dart';
import 'package:tsdm_client/features/settings/bloc/settings_bloc.dart';
import 'package:tsdm_client/features/settings/repositories/settings_repository.dart';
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

Translations get tr => LocaleSettings.instance.currentTranslations;

const _alice = UserLoginInfo(username: 'Alice', uid: 1000);

const _tid = '9600001';
const _pid = '9700002';

/// The reply link of the floor (`repquote`: the forum quotes the floor and tells its author).
const _floorAction = 'forum.php?mod=post&action=reply&fid=2&tid=$_tid&repquote=$_pid&extra=&page=1';

const _noticeUrl = '$baseUrl/forum.php?mod=redirect&goto=findpost&pid=$_pid&ptid=$_tid';

/// The page the notice leads to: the floor of Bob that replied to Alice, with its reply link (as the forum prints it,
/// see `test/data/tsdmapp/thread_page2.html`), and the fast reply form of a thread open for replies.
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

/// The forum's answer to a stored reply, to the floor (`reply`) or to the thread (`fastpost`).
String _replyStored(String handleKey) =>
    '<?xml version="1.0" encoding="utf-8"?><root><![CDATA[<script type="text/javascript" reload="1"> '
    "succeedhandle_$handleKey('forum.php?mod=viewthread&tid=$_tid&pid=9700009&page=1#pid9700009', "
    "'非常感謝，回覆發佈成功', {'fid':'2','tid':'$_tid','pid':'9700009'});</script>]]></root>";

/// A request the fake forum saw.
typedef _Request = ({String method, Uri uri, Map<String, String> form});

/// The forum: the thread page for the notice, the reply window of the floor, and every reply stored; records the
/// requests.
final class _Forum implements HttpClientAdapter {
  final requests = <_Request>[];

  /// The replies posted, in order.
  Iterable<_Request> get posts => requests.where((r) => r.method == 'POST');

  /// While set, a reply posted is answered only once it completes: the reply is on its way.
  Completer<void>? holdPosts;

  @override
  Future<ResponseBody> fetch(RequestOptions options, Stream<Uint8List>? requestStream, Future<void>? cancel) async {
    var body = '';
    if (requestStream != null) {
      body = utf8.decode(await requestStream.fold<List<int>>([], (a, b) => a..addAll(b)));
    }
    final uri = options.uri;
    requests.add((method: options.method, uri: uri, form: body.isEmpty ? {} : Uri.splitQueryString(body)));
    final q = uri.queryParameters;
    final String answer;
    final String type;
    if (options.method == 'POST') {
      await holdPosts?.future;
      (answer, type) = (_replyStored(q['handlekey'] ?? 'reply'), 'text/xml');
    } else if (q['mod'] == 'redirect') {
      (answer, type) = (_threadPage, 'text/html');
    } else if (q['mod'] == 'post' && q['handlekey'] == 'reply') {
      (answer, type) = (_replyWindow, 'text/xml');
    } else {
      throw DioException.connectionError(requestOptions: options, reason: 'offline');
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

/// The phone: 384 x 792, its soft keyboard 300 high.
const _screen = Size(384, 792);
const _keyboard = 300.0;

/// The soft keyboard follows what the text fields ask for, as on the phone: up while one has it shown.
void _syncKeyboard(WidgetTester tester) {
  tester.view.viewInsets = tester.testTextInput.isVisible
      ? const FakeViewPadding(bottom: _keyboard)
      : FakeViewPadding.zero;
}

/// A few frames with real time in between, for the database and the fake network.
Future<void> _settle(WidgetTester tester, {int rounds = 8}) async {
  for (var i = 0; i < rounds; i++) {
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
    await tester.pump(const Duration(milliseconds: 50));
  }
}

Finder _field() => find.byKey(const ValueKey('reply-bar-field'));

Finder _sent() => find.text(tr.threadPage.replySuccess);

void main() {
  late AppDatabase db;
  late StorageProvider storage;
  late SettingsRepository settings;
  late SettingsBloc settingsBloc;
  late UserBlockRepository blocks;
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
        ImageCacheProvider(NetClientProvider.buildNoCookie(dio: Dio()..httpClientAdapter = _OfflineAdapter())),
      )
      ..registerSingleton<LocalDraftStore>(LocalDraftStore.memory())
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

  /// The notice page of the reply of Bob, under the providers of the app, loaded; [above] is the page `/above` opens
  /// over it.
  Future<GoRouter> pumpNotice(WidgetTester tester, {Widget above = const SizedBox()}) async {
    tester.view
      ..physicalSize = _screen
      ..devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final auth = AuthenticationRepository(user: _alice);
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
      routes: [
        GoRoute(
          path: '/',
          builder: (_, _) => const NoticeDetailPage(url: _noticeUrl, noticeType: NoticeType.reply),
          routes: [GoRoute(path: 'above', builder: (_, _) => above)],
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
    for (var i = 0; i < 100 && _field().evaluate().isEmpty; i++) {
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 10)));
      await tester.pump(const Duration(milliseconds: 16));
    }
    await _settle(tester);
    return router;
  }

  /// Open the editor from the box, write [text] and send it; returns once the forum stored it and the page told so.
  Future<void> reply(WidgetTester tester, String text) async {
    await tester.tap(_field());
    await _settle(tester);
    expect(find.byType(RichEditor), findsOneWidget, reason: 'the editor opened');
    expect(tester.testTextInput.isVisible, isTrue, reason: 'the editor has the focus, the keyboard is up');
    _syncKeyboard(tester);
    await tester.pump();
    tester.widget<RichEditor>(find.byType(RichEditor)).controller.insertBBCode(text);
    await tester.pump();
    final posts = forum.posts.length;
    await tester.tap(find.byKey(const ValueKey('reply-bar-send')));
    for (var i = 0; i < 100 && (forum.posts.length == posts || _sent().evaluate().isEmpty); i++) {
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 10)));
      await tester.pump(const Duration(milliseconds: 16));
    }
    expect(forum.posts.length, posts + 1, reason: 'the reply was posted');
    expect(_sent(), findsOneWidget, reason: 'the page told the reply was sent');
  }

  testWidgets('sent: the editor closes and the keyboard goes down, the message is shown above it', (tester) async {
    await pumpNotice(tester);
    expect(_field(), findsOneWidget, reason: 'the notice loaded, with its reply box');

    await reply(tester, '第一則回覆');
    // The keyboard goes down with the message, without waiting for the editor's closing animation.
    await tester.pump();
    _syncKeyboard(tester);
    await tester.pump();
    expect(
      tester.getRect(_sent()).bottom,
      lessThanOrEqualTo(_screen.height - tester.view.viewInsets.bottom),
      reason: 'the message is not drawn under the keyboard',
    );
    expect(tester.testTextInput.isVisible, isFalse, reason: 'the focus left the editor at once');
    await tester.pumpAndSettle();
    expect(find.byType(RichEditor), findsNothing, reason: 'the editor closed');
    expect(_sent(), findsOneWidget, reason: 'the message stays for its time');
    expect(tester.takeException(), isNull);
  });

  testWidgets('a second reply from the same notice still answers the floor', (tester) async {
    await pumpNotice(tester);
    await reply(tester, '第一則回覆');
    await tester.pumpAndSettle();
    _syncKeyboard(tester);
    await tester.pump(const Duration(seconds: 5));
    await tester.pumpAndSettle();
    expect(_sent(), findsNothing, reason: 'the first message is gone');
    expect(find.byKey(const ValueKey('draft-offer-banner')), findsNothing, reason: 'the reply sent is no draft');

    await reply(tester, '第二則回覆');
    await tester.pumpAndSettle();

    final posts = forum.posts.toList();
    expect(posts, hasLength(2));
    for (final (i, post) in posts.indexed) {
      expect(
        post.uri.queryParameters['handlekey'],
        isNot('fastpost'),
        reason: 'reply ${i + 1} is not the reply to the thread',
      );
      expect(post.form['reppost'], _pid, reason: 'reply ${i + 1} answers the floor of the notice');
      expect(post.form['noticetrimstr'], '[quote]floor text[/quote]', reason: 'reply ${i + 1} quotes the floor');
    }
    expect(posts.last.form['message'], '第二則回覆');
    expect(tester.takeException(), isNull);
  });

  testWidgets('sent while a page opened over the notice is typed in: that page keeps the focus and the keyboard', (
    tester,
  ) async {
    final aboveFocus = FocusNode();
    addTearDown(aboveFocus.dispose);
    final router = await pumpNotice(
      tester,
      above: Scaffold(
        appBar: AppBar(title: const Text('Thread title')),
        body: Column(
          children: [TextField(key: const ValueKey('above-field'), focusNode: aboveFocus)],
        ),
      ),
    );
    await tester.tap(_field());
    await _settle(tester);
    _syncKeyboard(tester);
    await tester.pump();
    tester.widget<RichEditor>(find.byType(RichEditor)).controller.insertBBCode('第一則回覆');
    await tester.pump();
    final held = forum.holdPosts = Completer<void>();
    await tester.tap(find.byKey(const ValueKey('reply-bar-send')));
    for (var i = 0; i < 100 && forum.posts.isEmpty; i++) {
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 10)));
      await tester.pump(const Duration(milliseconds: 16));
    }
    expect(forum.posts, hasLength(1), reason: 'the reply is on its way');

    // Meanwhile the member opens a page over the notice (the thread, from the app bar) and types in it.
    unawaited(router.push('/above'));
    for (var i = 0; i < 10; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    await tester.tap(find.byKey(const ValueKey('above-field')));
    await tester.pump();
    _syncKeyboard(tester);
    tester.testTextInput.enterText('打到一半');
    await tester.pump();
    expect(aboveFocus.hasFocus, isTrue);
    expect(tester.testTextInput.isVisible, isTrue);

    held.complete();
    for (var i = 0; i < 100 && _sent().evaluate().isEmpty; i++) {
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 10)));
      await tester.pump(const Duration(milliseconds: 16));
    }
    expect(_sent(), findsOneWidget, reason: 'the reply was stored and told');
    await tester.pump();
    expect(aboveFocus.hasFocus, isTrue, reason: 'the page on top keeps the focus');
    expect(tester.testTextInput.isVisible, isTrue, reason: 'and the keyboard');
    expect(find.text('打到一半'), findsOneWidget);

    // Back on the notice: its editor closed all the same.
    router.pop();
    await tester.pumpAndSettle();
    expect(find.byType(RichEditor), findsNothing, reason: 'the editor of the notice closed');
    expect(tester.takeException(), isNull);
  });
}
