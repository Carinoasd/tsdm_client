/// My threads and a member's threads: a tab switched away from and back to opens where it was scrolled to, as the
/// tabs of a forum do (GitHub #458, test_1325). Before, the list switched away from was built again at its top once
/// the switch was over: scrolled down the threads, the replies opened and the threads again, the threads were back at
/// their first row.
///
/// * My threads: the threads kept through the replies tab, the replies through the threads tab, both through the
///   drafts tab (two tabs away). The drafts tab still asks the forum for the drafts each time it shows: a draft saved
///   elsewhere meanwhile shows without a refresh of its own.
/// * A member's threads: the same between their threads and their replies. The lists of this forum only open at their
///   top; all of it again, its lists are where they were.
/// * The tabs are not kept alive: Page Down of a keyboard still scrolls the list shown once both tabs were seen (the
///   primary scroll controller of the route, which the scroll keys use, is for one list at a time).
/// * The info row of a card wider than the window scrolls sideways on its own: a row built once the list was scrolled
///   shows it from its start, and a row scrolled sideways leaves where the list is kept alone.
///
/// Synthetic lists of the forum's app API (schema 9) only: Alice (uid 1000) and Bob (uid 1001), nothing reaches a
/// forum.
library;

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
import 'package:tsdm_client/features/member_thread/cubit/member_thread_cubit.dart';
import 'package:tsdm_client/features/member_thread/view/member_thread_page.dart';
import 'package:tsdm_client/features/my_thread/repository/my_thread_repository.dart';
import 'package:tsdm_client/features/my_thread/view/my_thread_page.dart';
import 'package:tsdm_client/features/settings/bloc/settings_bloc.dart';
import 'package:tsdm_client/features/settings/repositories/settings_repository.dart';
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
import 'package:tsdm_client/widgets/list_skeleton.dart';

const _alice = UserLoginInfo(username: 'Alice', uid: 1000);

/// The forum the member's lists can be limited to.
const _fid = 4;

/// Rows in each list: enough for it to scroll well past [_scrolled].
const _rows = 60;

const _scrolled = 1200.0;

/// The kind of a list the fake forum answers, by its query.
enum _Kind { thread, reply, draft }

/// The forum's app API: every list on one page (no next page), the rows named after their list. Records what it
/// was asked.
final class _Forum implements HttpClientAdapter {
  final asked = <Uri>[];

  /// While set, the answers wait for it: the page shows its loading state meanwhile, as over the network.
  Completer<void>? gate;

  /// The name of the last to reply in every row (shown in the info row of its card).
  String lastPoster = 'Carol';

  int askedFor(_Kind kind) => asked.where((uri) => _kindOf(uri) == kind).length;

  static _Kind _kindOf(Uri uri) => switch (uri.queryParameters) {
    {'filter': 'save'} => _Kind.draft,
    {'type': 'reply'} => _Kind.reply,
    _ => _Kind.thread,
  };

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    final uri = options.uri;
    asked.add(uri);
    await gate?.future;
    final query = uri.queryParameters;
    final kind = _kindOf(uri);
    // A member's lists name the member; the own ones do not.
    final bob = query['uid'] == '1001';
    final forumOnly = query['fid'] == '$_fid';
    final label = [
      if (bob) 'Bob' else 'My',
      if (forumOnly) 'forum',
      switch (kind) {
        _Kind.thread => 'thread',
        _Kind.reply => 'reply',
        _Kind.draft => 'draft',
      },
    ].join(' ');
    final answer = {
      'ok': 1,
      'api': 1,
      'time': 1790000000,
      'uid': _alice.uid,
      'formhash': 'XXXXXXXX',
      'checknewpm': '',
      'type': 'mythread',
      'schema': 9,
      'timeoffset': 8,
      'owner': bob ? {'uid': 1001, 'username': 'Bob'} : {'uid': _alice.uid, 'username': 'Alice'},
      'self': bob ? 0 : 1,
      'view': 'me',
      'kind': kind.name,
      'filter': kind == _Kind.draft ? 'save' : '',
      'fid': forumOnly ? _fid : 0,
      'page': 1,
      'pages': 0,
      'has_next': 0,
      'hidden': 0,
      'threads': [
        for (var i = 0; i < (kind == _Kind.draft ? 3 : _rows); i++)
          {
            'tid': 9700000 + i,
            'pid': kind == _Kind.reply ? 9800000 + i : 0,
            'fid': _fid,
            'forum': 'Test forum',
            'subject': '$label $i',
            'subject_html': '$label $i',
            'author': bob ? 'Bob' : 'Alice',
            'authorid': bob ? 1001 : _alice.uid,
            'anonymous': 0,
            'dateline': 1790000000 - i * 60,
            'lastpost': 1790000000 - i * 60,
            'lastposter': lastPoster,
            'lastposterid': 0,
            'replies': 1,
            'views': 10,
            'digest': 0,
            'displayorder': kind == _Kind.draft ? -4 : 0,
            'closed': 0,
            'moved': 0,
            'grouptid': 0,
            'special': 0,
            'attachment': 0,
            'heats': 0,
            'price': 0,
            'readperm': 0,
            'summary': '',
            'extra': '',
            'style': null,
          },
      ],
    };
    return ResponseBody.fromString(
      jsonEncode(answer),
      200,
      headers: {
        Headers.contentTypeHeader: ['application/json; charset=utf-8'],
      },
    );
  }

  @override
  void close({bool force = false}) {}
}

/// No image is fetched.
final class _OfflineAdapter implements HttpClientAdapter {
  @override
  Future<ResponseBody> fetch(RequestOptions options, Stream<Uint8List>? requestStream, Future<void>? cancelFuture) =>
      throw DioException.connectionError(requestOptions: options, reason: 'offline');

  @override
  void close({bool force = false}) {}
}

/// Let the requests of the page (real futures of the client) finish, then build the frames they caused.
Future<void> _settle(WidgetTester tester) async {
  for (var i = 0; i < 6; i++) {
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
    await tester.pump(const Duration(milliseconds: 50));
  }
  await tester.pumpAndSettle();
}

/// Open tab [label] and wait until the switch is over: the tab switched away from is off screen by then.
Future<void> _openTab(WidgetTester tester, String label) async {
  await tester.tap(find.widgetWithText(Tab, label));
  await _settle(tester);
}

/// Where the list shown is scrolled to.
ScrollPosition _shown(WidgetTester tester) => tester
    .state<ScrollableState>(find.descendant(of: find.byType(ListView), matching: find.byType(Scrollable)).first)
    .position;

/// The info rows of the cards built in the list shown, scrolled sideways when wider than the window (not the tabs,
/// which are sideways too).
final Finder _infoRows = find.descendant(
  of: find.byType(ListView),
  matching: find.byWidgetPredicate((w) => w is Scrollable && w.axisDirection == AxisDirection.right),
);

/// Scroll the list shown to [offset], as a reader's drag ending there does.
Future<void> _scrollTo(WidgetTester tester, double offset) async {
  _shown(tester).jumpTo(offset);
  await tester.pumpAndSettle();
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
    forum = _Forum();
    db = AppDatabase(NativeDatabase.memory());
    storage = StorageProvider(db, {}, {});
    settings = SettingsRepository(storage);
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
    // The list alone, without the detail pane of the wide windows.
    await settings.setValue(SettingsKeys.twoPaneLayout, false);
    settingsBloc = SettingsBloc(settingsRepository: settings, fragmentsRepository: FragmentsRepository());
  });

  tearDown(() async {
    await settingsBloc.close();
    await getIt.get<ImageCacheProvider>().dispose();
    await getIt.reset();
    await settings.dispose();
    await db.close();
  });

  /// [page] in a phone's window, under the providers of the app.
  Future<void> pumpPage(WidgetTester tester, Widget page) async {
    tester.view
      ..physicalSize = const Size(400, 800)
      ..devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final auth = AuthenticationRepository(user: _alice);
    addTearDown(auth.dispose);
    final blocks = UserBlockCubit(
      repository: UserBlockRepository(storage),
      currentUid: () => _alice.uid,
      authStatus: auth.status,
    );
    addTearDown(blocks.close);
    await tester.runAsync(() async {
      for (var i = 0; i < 50 && !blocks.state.isKnown; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 20));
      }
    });
    final router = GoRouter(
      routes: [GoRoute(path: '/', builder: (_, _) => page)],
    );
    addTearDown(router.dispose);
    await tester.pumpWidget(
      TranslationProvider(
        child: RepositoryProvider<AuthenticationRepository>.value(
          value: auth,
          child: MultiBlocProvider(
            providers: [
              BlocProvider<SettingsBloc>.value(value: settingsBloc),
              BlocProvider<UserBlockCubit>.value(value: blocks),
            ],
            child: MaterialApp.router(routerConfig: router),
          ),
        ),
      ),
    );
    await _settle(tester);
  }

  group('my threads', () {
    testWidgets(
      'scrolled down the threads, the replies opened and the threads again: the threads are where they were',
      (
        tester,
      ) async {
        await pumpPage(tester, const MyThreadPage());
        expect(find.text('My thread 0'), findsOneWidget);
        await _scrollTo(tester, _scrolled);
        expect(find.text('My thread 0'), findsNothing, reason: 'scrolled past the first row');

        await _openTab(tester, t.myThreadPage.replyTab.title);
        expect(find.text('My reply 0'), findsOneWidget, reason: 'the replies open at their top');
        await _openTab(tester, t.myThreadPage.threadTab.title);
        expect(_shown(tester).pixels, _scrolled);
        expect(find.text('My thread 0'), findsNothing);
        expect(forum.askedFor(_Kind.thread), 1, reason: 'the rows of the list are those loaded before');
      },
    );

    testWidgets('the replies too, through the threads; both through the drafts, two tabs away', (tester) async {
      await pumpPage(tester, const MyThreadPage());
      await _scrollTo(tester, _scrolled);
      await _openTab(tester, t.myThreadPage.replyTab.title);
      await _scrollTo(tester, 800);

      await _openTab(tester, t.myThreadPage.threadTab.title);
      expect(_shown(tester).pixels, _scrolled);
      await _openTab(tester, t.myThreadPage.replyTab.title);
      expect(_shown(tester).pixels, 800);

      // The drafts, two tabs away from the threads: the switch passes the replies, which stay where they were too.
      await _openTab(tester, t.draftBox.title);
      expect(find.text('My draft 0'), findsOneWidget);
      await _openTab(tester, t.myThreadPage.threadTab.title);
      expect(_shown(tester).pixels, _scrolled);
      await _openTab(tester, t.myThreadPage.replyTab.title);
      expect(_shown(tester).pixels, 800);
    });

    testWidgets('the drafts tab asks the forum for the drafts each time it shows (not kept on purpose)', (
      tester,
    ) async {
      await pumpPage(tester, const MyThreadPage());
      expect(forum.askedFor(_Kind.draft), 0, reason: 'the drafts tab not shown yet');
      await _openTab(tester, t.draftBox.title);
      expect(forum.askedFor(_Kind.draft), 1);
      await _openTab(tester, t.myThreadPage.threadTab.title);
      await _openTab(tester, t.draftBox.title);
      expect(forum.askedFor(_Kind.draft), 2, reason: 'a draft saved elsewhere meanwhile shows');
      expect(find.text('My draft 0'), findsOneWidget);
    });

    testWidgets('both tabs seen, Page Down still scrolls the list shown', (tester) async {
      await pumpPage(tester, const MyThreadPage());
      await _openTab(tester, t.myThreadPage.replyTab.title);
      await _openTab(tester, t.myThreadPage.threadTab.title);
      expect(_shown(tester).pixels, 0);

      await tester.sendKeyEvent(LogicalKeyboardKey.pageDown);
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      expect(_shown(tester).pixels, greaterThan(300), reason: 'about a screen down');
      expect(find.text('My thread 0'), findsNothing);
    });
  });

  group('the info rows of the cards, wider than the window', () {
    setUp(() => forum.lastPoster = 'Carol' * 20);

    testWidgets('scrolled down the list: the rows built there show their info row from its start', (tester) async {
      await pumpPage(tester, const MyThreadPage());
      expect(tester.state<ScrollableState>(_infoRows.first).position.maxScrollExtent, greaterThan(0));
      await _scrollTo(tester, _scrolled);
      expect(find.text('My thread 0'), findsNothing, reason: 'the rows built at the top are gone');
      final rows = tester.stateList<ScrollableState>(_infoRows).toList();
      expect(rows, isNotEmpty);
      expect([for (final row in rows) row.position.pixels], everyElement(0.0));
      expect(_shown(tester).pixels, _scrolled);
    });

    testWidgets('an info row scrolled sideways: the threads still open where they were, through the replies', (
      tester,
    ) async {
      await pumpPage(tester, const MyThreadPage());
      await _scrollTo(tester, _scrolled);
      final row = _infoRows.hitTestable().first;
      await tester.drag(row, const Offset(-60, 0));
      await tester.pumpAndSettle();
      expect(tester.state<ScrollableState>(row).position.pixels, greaterThan(0), reason: 'scrolled sideways');
      expect(_shown(tester).pixels, _scrolled, reason: 'the list did not move');

      await _openTab(tester, t.myThreadPage.replyTab.title);
      await _openTab(tester, t.myThreadPage.threadTab.title);
      expect(_shown(tester).pixels, _scrolled);
    });
  });

  group("a member's threads", () {
    Future<void> pumpMember(WidgetTester tester) async {
      final cubit = MemberThreadCubit(
        repository: MyThreadRepository(),
        uid: '1001',
        fid: _fid,
        session: () => (uid: _alice.uid, generation: 1),
      );
      addTearDown(cubit.close);
      await pumpPage(tester, MemberThreadPage(uid: '1001', fid: _fid, cubit: cubit));
    }

    testWidgets('their threads and their replies: each where it was', (tester) async {
      await pumpMember(tester);
      expect(find.text('Bob thread 0'), findsOneWidget);
      await _scrollTo(tester, _scrolled);

      await _openTab(tester, t.myThreadPage.replyTab.title);
      expect(find.text('Bob reply 0'), findsOneWidget, reason: 'the replies open at their top');
      await _scrollTo(tester, 800);
      await _openTab(tester, t.myThreadPage.threadTab.title);
      expect(_shown(tester).pixels, _scrolled);
      expect(find.text('Bob thread 0'), findsNothing);
      await _openTab(tester, t.myThreadPage.replyTab.title);
      expect(_shown(tester).pixels, 800);
      expect(forum.asked, hasLength(2), reason: 'the rows of the lists are those loaded before');
    });

    testWidgets('this forum only: its lists open at their top; all of it again: where they were', (tester) async {
      await pumpMember(tester);
      await _scrollTo(tester, _scrolled);

      /// Choose the other lists, answered after the page showed it loads them.
      Future<void> toggle() async {
        final gate = forum.gate = Completer();
        await tester.tap(find.byKey(const ValueKey('member-thread-scope')));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 100));
        expect(find.byType(ThreadListSkeleton), findsOneWidget, reason: 'the lists load again');
        forum.gate = null;
        gate.complete();
        await _settle(tester);
      }

      await toggle();
      expect(find.text('Bob forum thread 0'), findsOneWidget, reason: 'the other list, at its top');
      expect(_shown(tester).pixels, 0);

      await toggle();
      expect(find.text('Bob forum thread 0'), findsNothing);
      expect(_shown(tester).pixels, _scrolled);
      expect(find.text('Bob thread 0'), findsNothing);
    });
  });
}
