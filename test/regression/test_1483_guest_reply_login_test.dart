/// A guest asking to reply goes to the login page.
///
/// The reply bar of a guest reads 需要登录 and sends nothing, but the other ways to the reply opened its editor all the
/// same: the end card's 回复, the reply key R, an exchange's "reply first" (the end card's reply). The guest wrote a
/// reply that could not go out, its send button greyed, and nothing told how to send it; a tap on the locked box itself
/// did nothing. (A guest's floors have no reply: the forum gives them no reply link.) Now each of them takes the guest to the login page, as rating a thread or adding it to a collection does;
/// the thread page loads again for the account once logged in. Asked twice before the page is up (a double tap), one
/// login page. A member's reply opens the editor as before.
///
/// The account in use is such a guest too when its login expired before the app started (no session verified): the
/// login page is then asked with its name, as the other "log in" buttons do (test_1504); a guest gets an empty form.
///
/// The thread page is served the first page of a thread as the web page (a forum without the plugin): a guest is
/// served the quick reply form asking for a login (`fastpostform_guest_x5.html`), which still gives the page its reply.
library;

// Answers of the forum are split into lines at tag boundaries.
// ignore_for_file: missing_whitespace_between_adjacent_strings

import 'dart:async';
import 'dart:convert';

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
import 'package:tsdm_client/features/keyboard/widgets/keyboard_shortcuts_host.dart';
import 'package:tsdm_client/features/notification/bloc/notification_bloc.dart';
import 'package:tsdm_client/features/notification/bloc/notification_state_cubit.dart';
import 'package:tsdm_client/features/notification/repository/notification_info_repository.dart';
import 'package:tsdm_client/features/session_expiry/cubit/session_expiry_cubit.dart';
import 'package:tsdm_client/features/settings/bloc/settings_bloc.dart';
import 'package:tsdm_client/features/settings/repositories/settings_repository.dart';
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

const _alice = UserLoginInfo(username: 'Alice', uid: 1000);

/// The thread on the fake forum and its one floor.
const _tid = '9600001';
const _pid = 9700001;

/// The page the login route shows here.
const _loginPage = 'the login page';

/// What the login page shows of the name it was asked to fill the form with.
String _nameShown(String? name) => 'username: ${name ?? 'none'}';

/// The end card's reply.
final Finder _endReply = find.byKey(const ValueKey('thread-end-reply'));

/// The box of the reply bar, where a tap starts a reply.
final Finder _box = find.byKey(const ValueKey('reply-bar-field'));

/// The first page of the thread as the web page: Bob's floor and the quick reply form; [guest]: the page a guest is
/// served, the form asking for a login in place of its text box.
String _page({required bool guest}) =>
    '<html><head><link rel="canonical" href="forum.php?mod=viewthread&tid=$_tid" /></head><body>'
    '<input type="hidden" name="srhfid" value="2" />'
    '<div id="postlist"><h1 class="ts"><span id="thread_subject">Thread title</span></h1><div class="bm">'
    '<div id="post_$_pid"><table><tbody><tr><td class="pls"></td><td class="plc"><div class="pi"><strong>'
    '<a href="forum.php?mod=redirect&goto=findpost&pid=$_pid"><em>1</em></a></strong>'
    '<div class="authi"><a href="home.php?mod=space&amp;uid=1001" class="xi2">Bob</a></div></div>'
    '<div class="pct"><div class="pcb"><div class="t_fsz"><table cellspacing="0" cellpadding="0"><tr>'
    '<td class="t_f" id="postmessage_$_pid">The first floor.</td></tr></table></div>'
    '</div></div></td></tr></tbody></table></div>'
    '</div></div>'
    '<form method="post" autocomplete="off" id="fastpostform" '
    'action="forum.php?mod=post&amp;action=reply&amp;fid=2&amp;tid=$_tid&amp;extra=&amp;replysubmit=yes'
    '&amp;infloat=yes&amp;handlekey=fastpost">'
    '<div class="area">${guest ? '<div class="pt hm">您需要登录后才可以回帖 '
              '<a href="member.php?mod=logging&amp;action=login">登录</a> | '
              '<a href="member.php?mod=register">立即注册</a></div>' : '<textarea name="message"></textarea>'}'
    '</div>'
    '<input type="hidden" name="formhash" value="XXXXXXXX" />'
    '<input type="hidden" name="posttime" value="1700000000" />'
    '<input type="hidden" name="subject" value="  " />'
    '</form></body></html>';

/// The forum serving the page of the thread to every request; [guest]: the page a guest is served.
final class _Forum implements HttpClientAdapter {
  bool guest = false;

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    await requestStream?.drain<void>();
    return ResponseBody.fromBytes(
      utf8.encode(_page(guest: guest)),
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
    // The reply key reaches the page whatever machine runs the test.
    KeyboardShortcutsHost.enabledOverride = true;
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
    await tester.pumpAndSettle();
  }

  /// The thread page read with Alice's account, or as a guest when [user] is null, under the app's keys. [expired]
  /// the accounts whose login expired; no expiry known at all when null.
  Future<void> pumpThread(WidgetTester tester, {UserLoginInfo? user = _alice, Set<int>? expired}) async {
    final auth = AuthenticationRepository(user: user);
    final blocks = UserBlockRepository(storage);
    final info = NotificationInfoRepository();
    final counts = NotificationStateCubit(info);
    final cubit = UserBlockCubit(repository: blocks, currentUid: () => user?.uid, authStatus: auth.status);
    final history = ThreadVisitHistoryBloc(ThreadVisitHistoryRepo(storage));
    final expiry = SessionExpiryCubit(storageProvider: storage, currentUid: () => auth.effectiveCurrentUid);
    if (expired != null) {
      expiry.emit(SessionExpiryState(expiredUids: expired));
    }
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
        GoRoute(
          path: ScreenPaths.login,
          name: ScreenPaths.login,
          builder: (_, state) => Scaffold(
            body: Column(
              children: [const Text(_loginPage), Text(_nameShown(state.uri.queryParameters['username']))],
            ),
          ),
        ),
      ],
    );
    addTearDown(() async {
      router.dispose();
      await expiry.close();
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
              if (expired != null) BlocProvider<SessionExpiryCubit>.value(value: expiry),
            ],
            child: MaterialApp.router(
              routerConfig: router,
              scaffoldMessengerKey: snackbarKey,
              // The keys of the app (R), as the app has them around its pages.
              builder: (context, child) => KeyboardShortcutsHost(onSearch: () {}, onSettings: () {}, child: child!),
            ),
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

  /// Back from the page on top: the login page, or the editor.
  Future<void> back(WidgetTester tester) async {
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
  }

  /// What a tap or a key asking to reply opened: the login page, the editor of the reply, both or none.
  ({bool login, bool editor}) opened() =>
      (login: find.text(_loginPage).evaluate().isNotEmpty, editor: find.byType(BottomSheet).evaluate().isNotEmpty);

  group('a guest', () {
    testWidgets("the end card's reply goes to the login page, no editor", (tester) async {
      forum.guest = true;
      await pumpThread(tester, user: null);
      // The guest's page has the reply form: the end card offers the reply all the same.
      expect(_endReply, findsOneWidget);
      expect(find.text(t.threadPage.needLogin), findsWidgets, reason: 'the box asks for a login');

      await tester.ensureVisible(_endReply);
      await tester.tap(_endReply);
      await tester.pumpAndSettle();
      expect(opened(), (login: true, editor: false));

      await back(tester);
      expect(opened(), (login: false, editor: false));
      expect(find.byType(PostList), findsOneWidget, reason: 'back on the thread');
      await unpump(tester);
    });

    testWidgets('the reply key goes to the login page, no editor', (tester) async {
      forum.guest = true;
      await pumpThread(tester, user: null);

      await tester.sendKeyEvent(LogicalKeyboardKey.keyR);
      await tester.pumpAndSettle();
      expect(opened(), (login: true, editor: false));

      await back(tester);
      expect(opened(), (login: false, editor: false));
      await unpump(tester);
    });

    testWidgets('a tap on the locked box goes to the login page', (tester) async {
      forum.guest = true;
      await pumpThread(tester, user: null);
      // Locked as before: the field takes nothing, it says why.
      expect(tester.widget<TextField>(_box).enabled, isFalse);
      expect(find.descendant(of: _box, matching: find.byIcon(Icons.lock_outline)), findsOneWidget);
      expect(find.descendant(of: _box, matching: find.text(t.threadPage.needLogin)), findsOneWidget);

      // Where the reader taps: the field itself takes no pointer, what is around it does.
      await tester.tap(_box, warnIfMissed: false);
      await tester.pumpAndSettle();
      expect(opened(), (login: true, editor: false));

      await back(tester);
      expect(opened(), (login: false, editor: false));
      await unpump(tester);
    });

    testWidgets('asked twice before the page is up (a double tap): one login page', (tester) async {
      forum.guest = true;
      await pumpThread(tester, user: null);

      // Both taps before a frame: the second one lands on the thread page as the first did.
      await tester.ensureVisible(_endReply);
      await tester.tap(_endReply);
      await tester.tap(_endReply);
      await tester.pumpAndSettle();
      expect(opened(), (login: true, editor: false));

      await back(tester);
      expect(opened(), (login: false, editor: false), reason: 'no second login page under the first');
      expect(find.byType(PostList), findsOneWidget);
      await unpump(tester);
    });

    testWidgets("another account's login expired: the login page without a name", (tester) async {
      forum.guest = true;
      await pumpThread(tester, user: null, expired: {1001});

      await tester.tap(_box, warnIfMissed: false);
      await tester.pumpAndSettle();
      expect(opened(), (login: true, editor: false));
      expect(find.text(_nameShown(null)), findsOneWidget);

      await back(tester);
      await unpump(tester);
    });
  });

  group('the account in use, its login expired before the app started', () {
    // The forum answered Alice's cookie as a guest: her expiry is recorded and she stays the account in use (the
    // settings name her), but no session was verified, so the page is a guest's and her box asks for a login.
    setUp(() async {
      await settings.setValue(SettingsKeys.loginUid, _alice.uid!);
      await settings.setValue(SettingsKeys.loginUsername, _alice.username!);
    });

    testWidgets("the locked box, the reply key and the end card's reply ask the login page with her name", (
      tester,
    ) async {
      forum.guest = true;
      await pumpThread(tester, user: null, expired: {1000});
      expect(find.descendant(of: _box, matching: find.text(t.threadPage.needLogin)), findsOneWidget);

      await tester.tap(_box, warnIfMissed: false);
      await tester.pumpAndSettle();
      expect(opened(), (login: true, editor: false));
      expect(find.text(_nameShown('Alice')), findsOneWidget);
      await back(tester);

      await tester.sendKeyEvent(LogicalKeyboardKey.keyR);
      await tester.pumpAndSettle();
      expect(opened(), (login: true, editor: false));
      expect(find.text(_nameShown('Alice')), findsOneWidget);
      await back(tester);

      // Asked twice before the page is up: still one login page, the name does not defeat the check.
      await tester.ensureVisible(_endReply);
      await tester.tap(_endReply);
      await tester.tap(_endReply);
      await tester.pumpAndSettle();
      expect(opened(), (login: true, editor: false));
      expect(find.text(_nameShown('Alice')), findsOneWidget);
      await back(tester);
      expect(opened(), (login: false, editor: false), reason: 'no second login page under the first');
      await unpump(tester);
    });
  });

  group('a member', () {
    testWidgets("the end card's reply and the reply key open the editor, as before", (tester) async {
      await pumpThread(tester);
      expect(tester.widget<TextField>(_box).enabled, isTrue, reason: 'the box of a member is the reply itself');

      await tester.ensureVisible(_endReply);
      await tester.tap(_endReply);
      await tester.pumpAndSettle();
      expect(opened(), (login: false, editor: true));

      await back(tester);
      expect(opened(), (login: false, editor: false));

      await tester.sendKeyEvent(LogicalKeyboardKey.keyR);
      await tester.pumpAndSettle();
      expect(opened(), (login: false, editor: true));

      await back(tester);
      await unpump(tester);
    });

    testWidgets('a tap on the box opens the editor, as before', (tester) async {
      await pumpThread(tester);

      await tester.tap(_box);
      await tester.pumpAndSettle();
      expect(opened(), (login: false, editor: true));

      await back(tester);
      await unpump(tester);
    });
  });
}
