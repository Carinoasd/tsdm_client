/// notify-2: the conversation page (`ChatHistoryPage`) reloads its latest page from the app bar button and F5, shows a
/// newer message of the peer that the notification sync stored while it is open, and a tap on the notification of a
/// message of the peer whose conversation is already on top reloads that page instead of pushing a second copy.
library;

import 'dart:async';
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
import 'package:tsdm_client/features/chat/view/chat_history_page.dart';
import 'package:tsdm_client/features/keyboard/widgets/keyboard_page_actions.dart';
import 'package:tsdm_client/features/keyboard/widgets/keyboard_shortcuts_host.dart';
import 'package:tsdm_client/features/local_notice/keys.dart';
import 'package:tsdm_client/features/local_notice/tap.dart';
import 'package:tsdm_client/features/notification/bloc/notification_bloc.dart';
import 'package:tsdm_client/features/notification/models/models.dart';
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
import 'package:tsdm_client/widgets/failure_view.dart';

/// The account in use; the conversation is with Alice (uid 1000), as in the fixture.
const _bob = UserLoginInfo(username: 'Bob', uid: 1001);

/// The latest page of the conversation with Alice: two messages.
final String _historyPage = File('test/data/chat_history_bare_url_x5.html').readAsStringSync();

/// A one-line message [text] of Alice as the history page prints it.
String _aliceMessage(int pmid, String text) => [
  '<dl id="pmlist_$pmid" class="bbda cl">',
  '<dd class="m avt"><a href="home.php?mod=space&amp;uid=1000">',
  '<img data-src="./data/avatar/000/00/10/00_avatar_small.jpg"></a></dd>',
  '<dd class="ptm"><a href="home.php?mod=space&amp;uid=1000" class="xw1">Alice</a> &nbsp; <br />$text<br />',
  '<span class="xg1"><span title="2026-9-16 11:00">1&nbsp;秒前</span></span></dd></dl>',
].join();

/// [_historyPage] with Alice's answer [text] after its two messages.
String _withAnswer(String text) =>
    _historyPage.replaceFirst('<div id="pm_append"', '${_aliceMessage(999, text)}<div id="pm_append"');

/// A page of a longer conversation (25 messages): Alice's one-line messages [texts], oldest first, and the link to the
/// page before it, [earlier], when there is one.
String _page(List<String> texts, {int? earlier}) {
  const list = '<div id="pm_ul" class="xld xlda mbm pml">';
  const view = 'home.php?mod=space&amp;do=pm&amp;subop=view&amp;touid=1000';
  final pager = earlier == null
      ? ''
      : '<div class="pg"><span class="pgb"><a href="$view&amp;page=$earlier#last">上一页</a></span></div>';
  return _historyPage
      .replaceRange(
        _historyPage.indexOf(list) + list.length,
        _historyPage.indexOf('<div id="pm_append"'),
        [for (final (i, text) in texts.indexed) _aliceMessage(700 + i, text)].join(),
      )
      .replaceFirst('<span id="membernum" class="xi1">2</span>', '<span id="membernum" class="xi1">25</span>')
      .replaceFirst('<div id="pm_ul_post"', '$pager<div id="pm_ul_post"');
}

/// The forum: answers each page of a conversation from [pages] in request order (the plain page once it is empty),
/// recording them in [views]. An entry may be a future the test completes later, to hold an answer back.
final class _Forum implements HttpClientAdapter {
  final pages = <FutureOr<String>>[];
  final views = <Uri>[];
  final unexpected = <Uri>[];

  /// The next page asked fails with an error of the forum's server.
  bool failNext = false;

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    if (requestStream != null) {
      await requestStream.drain<void>();
    }
    if (options.uri.queryParameters['subop'] != 'view') {
      unexpected.add(options.uri);
      return ResponseBody.fromString('', 404);
    }
    views.add(options.uri);
    if (failNext) {
      failNext = false;
      return ResponseBody.fromString('', 500);
    }
    final body = pages.isEmpty ? _historyPage : await pages.removeAt(0);
    return ResponseBody.fromString(
      body,
      200,
      headers: {
        Headers.contentTypeHeader: ['text/html; charset=utf-8'],
      },
    );
  }

  @override
  void close({bool force = false}) {}
}

/// Avatars are not part of this test: every image request fails at once.
final class _OfflineAdapter implements HttpClientAdapter {
  @override
  Future<ResponseBody> fetch(RequestOptions options, Stream<Uint8List>? requestStream, Future<void>? cancelFuture) =>
      throw DioException.connectionError(requestOptions: options, reason: 'offline');

  @override
  void close({bool force = false}) {}
}

/// The notification sync of the app: the lists it holds, as [store] sets them, and the events the pages add.
final class _Notifications extends Fake implements NotificationBloc {
  _Notifications(this._state);

  final events = <NotificationEvent>[];
  final _states = StreamController<NotificationState>.broadcast();
  NotificationState _state;

  /// The sync stored [lists].
  void store(NotificationState lists) {
    _state = lists;
    _states.add(lists);
  }

  /// The conversations marked read.
  List<RecordMark> get marks => events.whereType<NotificationMarkReadRequested>().map((e) => e.recordMark).toList();

  @override
  NotificationState get state => _state;

  @override
  void add(NotificationEvent event) => events.add(event);

  @override
  Stream<NotificationState> get stream => _states.stream;

  @override
  bool get isClosed => false;

  @override
  Future<void> close() => _states.close();
}

/// The stored conversation with Alice: her last message [text] at [at] (seconds), or Bob's own with [sender].
PersonalMessageV2 _alice({required int at, required String text, bool sender = false, bool read = false}) =>
    PersonalMessageV2(
      timestamp: at,
      data: text,
      peerUid: 1000,
      peerUsername: 'Alice',
      sender: sender,
      alreadyRead: read,
    );

/// The lists of account [owner] holding [conversations].
NotificationState _lists(List<PersonalMessageV2> conversations, {int owner = 1001}) =>
    NotificationState(status: NotificationStatus.success, personalMessageList: conversations, ownerUid: owner);

const _read = RecordMarkPersonalMessage(uid: 1001, peerUid: 1000, alreadyRead: true);

Finder _text(String text) => find.textContaining(text, findRichText: true);

/// The spinner of the refresh button, shown while the latest page loads again.
Finder get _refreshSpinner =>
    find.descendant(of: find.byTooltip(t.chatPage.refresh), matching: find.byType(CircularProgressIndicator));

/// The tooltip of the button that has the keyboard focus.
String? _focusedButton() =>
    FocusManager.instance.primaryFocus?.context?.findAncestorWidgetOfExactType<IconButton>()?.tooltip;

void main() {
  late AppDatabase db;
  late StorageProvider storage;
  late SettingsRepository settings;
  late _Forum forum;

  setUpAll(() => talker = TalkerFlutter.init(settings: TalkerSettings(enabled: false)));

  setUp(() async {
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
        () => NetClientProvider.build(dio: Dio(BaseOptions(baseUrl: baseUrl))..httpClientAdapter = forum),
      )
      ..registerSingleton<ImageCacheProvider>(
        ImageCacheProvider(NetClientProvider.buildNoCookie(dio: Dio()..httpClientAdapter = _OfflineAdapter())),
      );
    await settings.init();
  });

  tearDown(() async {
    expect(forum.unexpected, isEmpty, reason: 'only the pages of the conversation are asked');
    await getIt.get<ImageCacheProvider>().dispose();
    await getIt.reset();
    await settings.dispose();
    await db.close();
  });

  /// [child] under the account in use, and the notification sync when given.
  Widget providers(Widget child, {_Notifications? notifications}) {
    final auth = AuthenticationRepository(user: _bob);
    addTearDown(auth.dispose);
    return RepositoryProvider<AuthenticationRepository>.value(
      value: auth,
      child: notifications == null
          ? TranslationProvider(child: child)
          : BlocProvider<NotificationBloc>.value(
              value: notifications,
              child: TranslationProvider(child: child),
            ),
    );
  }

  /// The conversation with Alice as the only page, the keys of the desktop app around it.
  Future<void> pumpPage(WidgetTester tester, {_Notifications? notifications}) async {
    await tester.pumpWidget(
      providers(
        MaterialApp(
          builder: (context, child) => KeyboardShortcutsHost(onSearch: () {}, onSettings: () {}, child: child!),
          home: const ChatHistoryPage(uid: '1000'),
        ),
        notifications: notifications,
      ),
    );
    await tester.pumpAndSettle();
  }

  /// Frames while a page of the conversation is held back: a spinner turns meanwhile, nothing settles.
  Future<void> whileLoading(WidgetTester tester) async {
    for (var i = 0; i < 5; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
  }

  group('the conversation page', () {
    testWidgets('the refresh button and F5 load the latest page again, the messages stay on screen meanwhile', (
      tester,
    ) async {
      KeyboardShortcutsHost.enabledOverride = true;
      addTearDown(() => KeyboardShortcutsHost.enabledOverride = null);
      // No notification sync here: the page works without one.
      await pumpPage(tester);
      expect(forum.views, hasLength(1));
      expect(_text('私訊 #n1'), findsOneWidget);

      final held = Completer<String>();
      forum.pages.add(held.future);
      await tester.tap(find.byTooltip(t.chatPage.refresh));
      await whileLoading(tester);
      expect(forum.views, hasLength(2), reason: 'the latest page is asked again');
      expect(forum.views.last.queryParameters.containsKey('page'), isFalse);
      expect(_text('私訊 #n1'), findsOneWidget, reason: 'the messages stay while it loads');
      expect(_refreshSpinner, findsOneWidget, reason: 'the button tells the reload under way');
      await tester.tap(find.byTooltip(t.chatPage.refresh));
      await whileLoading(tester);
      expect(forum.views, hasLength(2), reason: 'one reload at a time');

      held.complete(_withAnswer('回覆 #n3 剛到'));
      await tester.pumpAndSettle();
      expect(_text('回覆 #n3'), findsOneWidget, reason: 'the answer is on screen');
      expect(_text('私訊 #n1'), findsOneWidget);
      expect(_refreshSpinner, findsNothing);

      await tester.sendKeyEvent(LogicalKeyboardKey.f5);
      await tester.pumpAndSettle();
      expect(forum.views, hasLength(3), reason: 'F5 asks it again too');
      expect(tester.takeException(), isNull);
    });

    testWidgets('pressed from the keyboard, the refresh button keeps the focus while it loads and after', (
      tester,
    ) async {
      KeyboardShortcutsHost.enabledOverride = true;
      addTearDown(() => KeyboardShortcutsHost.enabledOverride = null);
      // Opened above another page: Back comes before the button.
      await tester.pumpWidget(
        providers(
          MaterialApp(
            builder: (context, child) => KeyboardShortcutsHost(onSearch: () {}, onSettings: () {}, child: child!),
            home: Builder(
              builder: (context) => Scaffold(
                body: TextButton(
                  onPressed: () => Navigator.of(
                    context,
                  ).push(MaterialPageRoute<void>(builder: (_) => const ChatHistoryPage(uid: '1000'))),
                  child: const Text('home'),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('home'));
      await tester.pumpAndSettle();
      expect(forum.views, hasLength(1));

      await tester.sendKeyEvent(LogicalKeyboardKey.tab);
      await tester.pump();
      expect(_focusedButton(), const DefaultMaterialLocalizations().backButtonTooltip);
      await tester.sendKeyEvent(LogicalKeyboardKey.tab);
      await tester.pump();
      expect(_focusedButton(), t.chatPage.refresh);

      final held = Completer<String>();
      forum.pages.add(held.future);
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await whileLoading(tester);
      expect(forum.views, hasLength(2));
      expect(_focusedButton(), t.chatPage.refresh, reason: 'not handed to Back while it loads');

      held.complete(_withAnswer('回覆 #n3 剛到'));
      await tester.pumpAndSettle();
      expect(_text('回覆 #n3'), findsOneWidget);
      expect(_focusedButton(), t.chatPage.refresh);

      // Enter again loads it again, and stays in the conversation.
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();
      expect(forum.views, hasLength(3));
      expect(find.byType(ChatHistoryPage), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('a newer message of the peer stored by the sync is shown and read; nothing for the same copy, the '
        'account’s own message, the first lists of an account', (tester) async {
      final notifications = _Notifications(const NotificationState());
      await pumpPage(tester, notifications: notifications);
      expect(forum.views, hasLength(1));
      expect(notifications.marks, [_read], reason: 'opening it reads it');

      Future<void> sync(List<PersonalMessageV2> conversations, {int owner = 1001}) async {
        notifications.store(_lists(conversations, owner: owner));
        await tester.pumpAndSettle();
      }

      // The first lists after a start, then the same copy read meanwhile: nothing new for this page.
      await sync([_alice(at: 100, text: '分享帖子')]);
      await sync([_alice(at: 100, text: '分享帖子', read: true)]);
      expect(forum.views, hasLength(1));

      forum.pages.add(_withAnswer('回覆 #n3 剛到'));
      await sync([_alice(at: 160, text: '回覆 #n3 剛到')]);
      expect(forum.views, hasLength(2), reason: 'a newer message of Alice: the latest page again');
      expect(_text('回覆 #n3'), findsOneWidget);
      expect(notifications.marks, [_read, _read], reason: 'shown on the page in view: read');

      // Bob's own message (the reload after sending shows it), the lists of another account, Bob's first lists again.
      await sync([_alice(at: 220, text: '我的回覆', sender: true)]);
      await sync([_alice(at: 280, text: '別的帳號')], owner: 1002);
      await sync([_alice(at: 220, text: '我的回覆', sender: true)]);
      expect(forum.views, hasLength(2));

      // Times carry minutes only: the same minute with another last message of Alice is a new message.
      await sync([_alice(at: 220, text: '同一分鐘的另一則')]);
      expect(forum.views, hasLength(3));
      expect(notifications.marks, [_read, _read, _read]);
      expect(tester.takeException(), isNull);
    });

    testWidgets('out of view it is loaded and not read', (tester) async {
      final notifications = _Notifications(_lists([_alice(at: 100, text: '分享帖子')]));
      await pumpPage(tester, notifications: notifications);
      expect(notifications.marks, [_read]);

      // The app in the background.
      const [
        AppLifecycleState.inactive,
        AppLifecycleState.hidden,
        AppLifecycleState.paused,
      ].forEach(tester.binding.handleAppLifecycleStateChanged);
      await tester.pump();
      notifications.store(_lists([_alice(at: 160, text: '背景收到')]));
      await tester.pump();
      const [
        AppLifecycleState.hidden,
        AppLifecycleState.inactive,
        AppLifecycleState.resumed,
      ].forEach(tester.binding.handleAppLifecycleStateChanged);
      await tester.pumpAndSettle();
      expect(forum.views, hasLength(2), reason: 'loaded for when the member looks again');
      expect(notifications.marks, [_read], reason: 'not seen: still unread');

      // Another page above it (the profile of the peer).
      unawaited(
        Navigator.of(tester.element(find.byType(ChatHistoryPage))).push(
          MaterialPageRoute<void>(builder: (_) => const Scaffold(body: Text('profile'))),
        ),
      );
      await tester.pumpAndSettle();
      notifications.store(_lists([_alice(at: 220, text: '在別頁時收到')]));
      await tester.pumpAndSettle();
      expect(forum.views, hasLength(3));
      expect(notifications.marks, [_read], reason: 'not seen: still unread');
      Navigator.of(tester.element(find.text('profile'))).pop();
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
    });

    testWidgets('a reload by itself that failed under another page tells nothing there; seen, it is told', (
      tester,
    ) async {
      final notifications = _Notifications(_lists([_alice(at: 100, text: '分享帖子')]));
      await pumpPage(tester, notifications: notifications);
      final retry = find.widgetWithText(SnackBarAction, t.general.retry);

      // A thread linked in the conversation is open above it, telling something of its own.
      unawaited(
        Navigator.of(tester.element(find.byType(ChatHistoryPage))).push(
          MaterialPageRoute<void>(builder: (_) => const Scaffold(body: Text('thread'))),
        ),
      );
      await tester.pumpAndSettle();
      ScaffoldMessenger.of(tester.element(find.text('thread'))).showSnackBar(const SnackBar(content: Text('回覆可能已送出')));
      await tester.pumpAndSettle();

      forum.failNext = true;
      notifications.store(_lists([_alice(at: 160, text: '在別頁時收到')]));
      await tester.pumpAndSettle();
      expect(forum.views, hasLength(2), reason: 'the latest page was asked, and failed');
      expect(retry, findsNothing, reason: 'the conversation is not what the member looks at');
      expect(find.text('回覆可能已送出'), findsOneWidget, reason: 'what the page on top told stays');

      // Back on the conversation, the next one that fails is told with a retry.
      Navigator.of(tester.element(find.text('thread'))).pop();
      await tester.pumpAndSettle();
      forum.failNext = true;
      notifications.store(_lists([_alice(at: 220, text: '回來後收到')]));
      await tester.pumpAndSettle();
      expect(forum.views, hasLength(3));
      expect(retry, findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('failed to open: the refresh button marks the failure view reloaded, as its retry and F5 do', (
      tester,
    ) async {
      forum.failNext = true;
      await pumpPage(tester);
      expect(find.byType(FailureView), findsOneWidget, reason: 'the first load failed');
      // What the view listens to: each reload heard marks it, so a reload failing at once, before a frame showed the
      // page loading (offline), is told by the view as that reload's, fading back in (test_1549).
      final reloads = KeyboardPageActions.reloadsOf(tester.element(find.byType(FailureView)))!;
      var heard = 0;
      void hear() => heard++;
      reloads.addListener(hear);
      addTearDown(() => reloads.removeListener(hear));

      forum.failNext = true;
      await tester.tap(find.byTooltip(t.chatPage.refresh));
      expect(heard, 1, reason: 'heard before the reload runs');
      await tester.pumpAndSettle();
      expect(forum.views, hasLength(2), reason: 'the latest page was asked again');
      expect(find.byType(FailureView), findsOneWidget, reason: 'and failed again');
      expect(tester.takeException(), isNull);
    });

    testWidgets('the page before, loaded by the list itself, does not stop it; reading earlier messages does', (
      tester,
    ) async {
      // A phone: ten one-line messages leave the top of the list near enough that it asks the page before at once.
      tester.view
        ..physicalSize = const Size(393, 852)
        ..devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      List<String?> pagesAsked() => [for (final view in forum.views) view.queryParameters['page']];
      final latest = [for (var i = 1; i <= 10; i++) '最新頁 #$i'];
      final before = _page([for (var i = 1; i <= 10; i++) '前一頁 #$i']);
      forum.pages.addAll([_page(latest, earlier: 2), before]);
      final notifications = _Notifications(_lists([_alice(at: 100, text: '最新頁 #10')]));
      await pumpPage(tester, notifications: notifications);
      expect(pagesAsked(), [null, '2'], reason: 'the page before is asked without a scroll');
      expect(notifications.marks, [_read]);

      forum.pages.addAll([
        _page([...latest.skip(1), '剛到 #11'], earlier: 2),
        before,
      ]);
      notifications.store(_lists([_alice(at: 160, text: '剛到 #11')]));
      await tester.pumpAndSettle();
      expect(pagesAsked(), [null, '2', null, '2'], reason: 'the latest page again, then the list asks the page before');
      expect(_text('剛到 #11'), findsOneWidget);
      expect(notifications.marks, [_read, _read], reason: 'shown at the newest messages: read');

      // The member scrolls up to the earlier messages: the latest page would replace them while they are read.
      await tester.drag(find.byType(ListView), const Offset(0, 400));
      await tester.pumpAndSettle();
      notifications.store(_lists([_alice(at: 220, text: '讀舊訊息時收到')]));
      await tester.pumpAndSettle();
      expect(pagesAsked(), hasLength(4), reason: 'the earlier messages being read stay');
      expect(notifications.marks, [_read, _read]);

      // Back at the newest messages, the next one shows again.
      await tester.drag(find.byType(ListView), const Offset(0, -2000));
      await tester.pumpAndSettle();
      forum.pages.add(_page([...latest.skip(3), '剛到 #11', '讀舊訊息時收到', '回到最新時收到'], earlier: 2));
      notifications.store(_lists([_alice(at: 280, text: '回到最新時收到')]));
      await tester.pumpAndSettle();
      expect(pagesAsked().skip(4).take(1), [null], reason: 'the latest page again');
      expect(_text('回到最新時收到'), findsOneWidget);
      expect(notifications.marks, [_read, _read, _read]);
      expect(tester.takeException(), isNull);
    });
  });

  group('a tap on the notification of a private message', () {
    testWidgets('with the conversation on top, that page loads again and is read; back leaves it', (tester) async {
      final notifications = _Notifications(const NotificationState());
      late BuildContext home;
      final router = GoRouter(
        routes: [
          GoRoute(
            path: '/',
            builder: (_, _) => Builder(
              builder: (context) {
                home = context;
                return const Scaffold(body: Text('home'));
              },
            ),
          ),
          GoRoute(
            path: ScreenPaths.chatHistory,
            name: ScreenPaths.chatHistory,
            builder: (_, state) => ChatHistoryPage(uid: state.pathParameters['uid']!),
          ),
        ],
      );
      addTearDown(router.dispose);
      await tester.pumpWidget(providers(MaterialApp.router(routerConfig: router), notifications: notifications));
      await tester.pumpAndSettle();

      expect(openLocalNoticeTarget(home, const LocalNoticeTarget(peerUid: 1000)), isTrue);
      await tester.pumpAndSettle();
      expect(routerTopLocation(router), '/chat/history/1000');
      expect(forum.views, hasLength(1));

      // Alice answers; her notification is tapped while her conversation is on top.
      forum.pages.add(_withAnswer('回覆 #n3 剛到'));
      expect(openLocalNoticeTarget(home, const LocalNoticeTarget(peerUid: 1000)), isTrue);
      await tester.pumpAndSettle();
      expect(find.byType(ChatHistoryPage, skipOffstage: false), findsOneWidget, reason: 'no second copy above it');
      expect(forum.views, hasLength(2), reason: 'the page on top asks its latest page again');
      expect(_text('回覆 #n3'), findsOneWidget);
      // The tap, the page opening, the second tap.
      expect(notifications.marks, [_read, _read, _read]);

      router.pop();
      await tester.pumpAndSettle();
      expect(find.text('home'), findsOneWidget, reason: 'no stale copy under it');

      // Another member's conversation on top is not Alice's: hers is opened above it.
      expect(openLocalNoticeTarget(home, const LocalNoticeTarget(peerUid: 1002)), isTrue);
      await tester.pumpAndSettle();
      expect(openLocalNoticeTarget(home, const LocalNoticeTarget(peerUid: 1000)), isTrue);
      await tester.pumpAndSettle();
      expect(find.byType(ChatHistoryPage, skipOffstage: false), findsNWidgets(2));
      expect(routerTopLocation(router), '/chat/history/1000');
      expect(tester.takeException(), isNull);
    });

    testWidgets('a reply not sent from the notification still opens a page that offers its text', (tester) async {
      final notifications = _Notifications(const NotificationState());
      late BuildContext page;
      final router = GoRouter(
        initialLocation: '/chat/history/1000',
        routes: [
          GoRoute(
            path: ScreenPaths.chatHistory,
            name: ScreenPaths.chatHistory,
            builder: (_, state) => Builder(
              builder: (context) {
                page = context;
                return ChatHistoryPage(uid: state.pathParameters['uid']!);
              },
            ),
          ),
        ],
      );
      addTearDown(router.dispose);
      await tester.pumpWidget(providers(MaterialApp.router(routerConfig: router), notifications: notifications));
      await tester.pumpAndSettle();
      expect(routerTopLocation(router), '/chat/history/1000');

      expect(openLocalNoticeTarget(page, const LocalNoticeTarget(peerUid: 1000, draft: '沒送出的回覆')), isTrue);
      await tester.pumpAndSettle();
      expect(
        find.byType(ChatHistoryPage, skipOffstage: false),
        findsNWidgets(2),
        reason: 'the bar of the page on top would not offer the text kept as the draft',
      );
      expect(tester.takeException(), isNull);
    });
  });
}
