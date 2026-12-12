// The last line of the quick open box, "Search: <text>", opens the search page with <text> as its keyword: the page
// searches it at once, as "search this member's posts" of a profile does, instead of showing the filled form for
// another press. That search is the one of the search button: one request, the keyword goes in the history, the
// keyword field gives the focus up (the keyboard leaves the results), a keyword the form refuses is told and not
// searched, a forum link is opened, and the forum's refusal within its search interval shows as it does for a search
// asked by the button. Opened without a keyword (the homepage, a forum) the page still waits for the button.
import 'dart:async';

import 'package:dio/dio.dart';
import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fpdart/fpdart.dart' hide State;
import 'package:go_router/go_router.dart';
import 'package:talker_flutter/talker_flutter.dart';
import 'package:tsdm_client/constants/url.dart';
import 'package:tsdm_client/exceptions/exceptions.dart';
import 'package:tsdm_client/features/authentication/repository/authentication_repository.dart';
import 'package:tsdm_client/features/quick_open/models/quick_open_candidate.dart';
import 'package:tsdm_client/features/quick_open/view/quick_open_dialog.dart';
import 'package:tsdm_client/features/search/models/models.dart';
import 'package:tsdm_client/features/search/repository/search_history_store.dart';
import 'package:tsdm_client/features/search/repository/search_repository.dart';
import 'package:tsdm_client/features/search/view/search_page.dart';
import 'package:tsdm_client/features/settings/bloc/settings_bloc.dart';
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
import 'package:tsdm_client/shared/repositories/fragments_repository/fragments_repository.dart';
import 'package:tsdm_client/widgets/card/thread_card/thread_card.dart';
import 'package:tsdm_client/widgets/failure_view.dart';

const _alice = UserLoginInfo(username: 'Alice', uid: 1000);

/// The forum's refusal of a search within its interval (10 seconds on the test forum), as its page words it.
const _tooSoon = '抱歉，您在 10 秒内只能进行一次搜索';

/// A search asked of [_Searches].
typedef _Asked = ({String keyword, String fid, String uid, String authorName, int page});

/// The forum's search: records every search asked and finds two threads, or refuses the search as one within the
/// forum's interval while [tooSoon] is set.
final class _Searches extends SearchRepository {
  final asked = <_Asked>[];
  bool tooSoon = false;

  @override
  AsyncEither<SearchResult> searchWithParameters({
    required String keyword,
    required String fid,
    required String uid,
    required int pageNumber,
    String authorName = '',
    SearchFilter filter = const SearchFilter(),
  }) => AsyncEither(() async {
    asked.add((keyword: keyword, fid: fid, uid: uid, authorName: authorName, page: pageNumber));
    if (tooSoon) {
      return left(ServerRespondedErrorException(_tooSoon));
    }
    return right(
      SearchResult(
        currentPage: 1,
        totalPages: 1,
        count: 2,
        data: [
          for (final tid in [1, 2])
            SearchedThread(
              tid: tid,
              title: 'found $tid',
              url: '$baseUrl/forum.php?mod=viewthread&tid=$tid',
              author: const User(name: 'Bob', uid: '1001', url: ''),
              publishTime: DateTime(2026, 10),
              forumName: 'Board',
              forumUrl: '$baseUrl/forum.php?mod=forumdisplay&fid=8',
            ),
        ],
      ),
    );
  });
}

/// No request reaches a network: the search goes to [_Searches], the avatars fail offline.
final class _OfflineAdapter implements HttpClientAdapter {
  @override
  Future<ResponseBody> fetch(RequestOptions options, Stream<Uint8List>? requestStream, Future<void>? cancelFuture) =>
      throw DioException.connectionError(requestOptions: options, reason: 'offline');

  @override
  void close({bool force = false}) {}
}

/// Whether the keyword field has the focus: on a phone the keyboard is up for it, over the results.
bool _keywordFocused(WidgetTester tester) =>
    tester.widget<EditableText>(find.byType(EditableText).first).focusNode.hasFocus;

/// The forum's refusal within its search interval as the page shows it: what happened and when to try again, the
/// forum's own words, and a retry that waits for the end of the interval.
void _expectTooSoonShown(WidgetTester tester) {
  final view = find.byType(FailureView);
  expect(view, findsOneWidget);
  final tr = t.loadState;
  expect(find.descendant(of: view, matching: find.text(tr.failure.rateLimited.title)), findsOneWidget);
  expect(
    find.descendant(of: view, matching: find.text(tr.failure.rateLimited.hintSeconds(seconds: 10))),
    findsOneWidget,
  );
  expect(find.descendant(of: view, matching: find.text(_tooSoon)), findsOneWidget);
  final retry = find.byKey(failureRetryKey);
  expect(tester.widget<ButtonStyleButton>(retry).onPressed, isNull, reason: 'the retry waits for the interval');
  final label = tester.widget<Text>(find.descendant(of: retry, matching: find.byType(Text))).data;
  expect(label, isIn([for (var s = 1; s <= 10; s++) tr.retryIn(seconds: s)]), reason: 'the seconds left are counted');
}

void main() {
  late AppDatabase db;
  late StorageProvider storage;
  late SettingsRepository settings;
  late SettingsBloc settingsBloc;

  setUpAll(() {
    talker = TalkerFlutter.init(settings: TalkerSettings(enabled: false));
  });

  setUp(() async {
    await LocaleSettings.setLocale(AppLocale.en);
    db = AppDatabase(NativeDatabase.memory());
    storage = StorageProvider(db, {}, {});
    settings = SettingsRepository(storage);
    getIt
      ..allowReassignment = true
      ..registerSingleton<NetErrorSaver>(NetErrorSaver())
      ..registerSingleton<CookieProvider>(CookieProvider.buildEmpty())
      ..registerFactory<CookieProvider>(CookieProvider.buildEmpty, instanceName: ServiceKeys.empty)
      ..registerFactory<NetClientProvider>(
        () => NetClientProvider.buildNoCookie(
          dio: Dio(BaseOptions(baseUrl: baseUrl))..httpClientAdapter = _OfflineAdapter(),
        ),
      )
      ..registerSingleton<ImageCacheProvider>(
        ImageCacheProvider(NetClientProvider.buildNoCookie(dio: Dio()..httpClientAdapter = _OfflineAdapter())),
      )
      ..registerSingleton<StorageProvider>(storage)
      ..registerSingleton<SettingsRepository>(settings);
    await settings.init();
    settingsBloc = SettingsBloc(settingsRepository: settings, fragmentsRepository: FragmentsRepository());
  });

  tearDown(() async {
    await settingsBloc.close();
    await getIt.get<ImageCacheProvider>().dispose();
    await getIt.reset();
    getIt.allowReassignment = false;
    await settings.dispose();
    await db.close();
  });

  /// [materialApp] under the providers of the app, in a window with room for the results under the form.
  Future<void> pumpApp(WidgetTester tester, Widget materialApp) async {
    tester.view
      ..physicalSize = const Size(800, 1400)
      ..devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      TranslationProvider(
        child: RepositoryProvider<AuthenticationRepository>.value(
          value: AuthenticationRepository(user: _alice),
          child: BlocProvider<SettingsBloc>.value(value: settingsBloc, child: materialApp),
        ),
      ),
    );
  }

  /// Lets the history storage answer (outside of the fake clock) and the page settle on what came.
  Future<void> settle(WidgetTester tester) async {
    for (var i = 0; i < 5; i++) {
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
      await tester.pump(const Duration(milliseconds: 100));
    }
  }

  /// The timers of the page (the countdown of a refusal) end with it.
  Future<void> leave(WidgetTester tester) async {
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 30));
  }

  Future<List<String>> savedHistory(WidgetTester tester) async =>
      (await tester.runAsync(() => SearchHistoryStore(storage).load(_alice.uid!)))!;

  group('the page opened with a keyword', () {
    testWidgets('searches it once after the first frame: the results, the history, the keyboard gone', (tester) async {
      await tester.runAsync(() => SearchHistoryStore(storage).add(_alice.uid!, 'older'));
      final searches = _Searches();
      await pumpApp(
        tester,
        MaterialApp(
          home: SearchPage(keyword: 'abc', repository: searches),
        ),
      );
      // Asked right after the first frame, once the form that validates the keyword is built.
      expect(searches.asked, hasLength(1));
      await settle(tester);

      expect(searches.asked, [(keyword: 'abc', fid: '0', uid: '0', authorName: '', page: 0)]);
      expect(find.byType(SearchedThreadCard), findsNWidgets(2));
      expect(find.text(t.searchPage.result.hint), findsNothing);
      expect(tester.widget<EditableText>(find.byType(EditableText).first).controller.text, 'abc');
      expect(
        _keywordFocused(tester),
        isFalse,
        reason: 'as after the search button: the results are not under a keyboard',
      );
      expect(await savedHistory(tester), ['abc', 'older']);

      // The history the page shows has it too: emptied, the keyword field lists every keyword searched.
      await tester.enterText(find.byType(TextFormField).first, '');
      await tester.pump();
      expect(find.byKey(const ValueKey('search-history-abc')), findsOneWidget);
      expect(find.byKey(const ValueKey('search-history-older')), findsOneWidget);

      // Built again (the field typed in, the history shown), the page does not search again by itself.
      await settle(tester);
      expect(searches.asked, hasLength(1));
      await leave(tester);
    });

    testWidgets("refused within the forum's interval, says so as a search asked by the button does", (tester) async {
      // Today's way: the keyword typed and the button pressed.
      final byButton = _Searches()..tooSoon = true;
      await pumpApp(tester, MaterialApp(home: SearchPage(repository: byButton)));
      await settle(tester);
      await tester.enterText(find.byType(TextFormField).first, 'abc');
      await tester.tap(find.byIcon(Icons.search_outlined));
      await settle(tester);
      expect(byButton.asked.single.keyword, 'abc');
      _expectTooSoonShown(tester);
      await leave(tester);

      // Opened with the keyword: the same words, the same wait.
      final searches = _Searches()..tooSoon = true;
      await pumpApp(
        tester,
        MaterialApp(
          home: SearchPage(keyword: 'abc', repository: searches),
        ),
      );
      await settle(tester);
      expect(searches.asked.single.keyword, 'abc');
      _expectTooSoonShown(tester);

      // Once the interval is over the retry asks the same search, and its results replace the words.
      await tester.pump(const Duration(seconds: 11));
      searches.tooSoon = false;
      await tester.tap(find.byKey(failureRetryKey));
      await settle(tester);
      expect(searches.asked.map((e) => e.keyword), ['abc', 'abc']);
      expect(find.byType(FailureView), findsNothing);
      expect(find.byType(SearchedThreadCard), findsNWidgets(2));
      await leave(tester);
    });

    testWidgets('a keyword the form refuses is told, not searched', (tester) async {
      final searches = _Searches();
      await pumpApp(
        tester,
        MaterialApp(
          home: SearchPage(keyword: '50%', repository: searches),
        ),
      );
      await settle(tester);
      expect(searches.asked, isEmpty);
      expect(find.text(t.searchPage.form.keywordInvalid), findsOneWidget);
      expect(await savedHistory(tester), isEmpty);
      await leave(tester);
    });
  });

  group('opened without a keyword the page waits for the button', () {
    for (final (name, page) in [
      ('the homepage, the shortcut', (_Searches s) => SearchPage(repository: s)),
      ('an empty keyword', (_Searches s) => SearchPage(keyword: '', repository: s)),
      ('the search of a forum', (_Searches s) => SearchPage(fid: '6', repository: s)),
    ]) {
      testWidgets(name, (tester) async {
        final searches = _Searches();
        await pumpApp(tester, MaterialApp(home: page(searches)));
        await settle(tester);
        expect(searches.asked, isEmpty);
        expect(find.text(t.searchPage.result.hint), findsOneWidget);
        expect(_keywordFocused(tester), isTrue, reason: 'the form is what the page was opened for');
        await leave(tester);
      });
    }
  });

  group('from the quick open box', () {
    late List<String> opened;
    late _Searches searches;
    late GoRouter router;

    setUp(() {
      opened = [];
      searches = _Searches();
      router = GoRouter(
        routes: [
          GoRoute(
            path: '/',
            builder: (_, _) => Scaffold(
              body: Builder(
                builder: (context) => TextButton(
                  onPressed: () async => showDialog<void>(
                    context: context,
                    builder: (_) => const QuickOpenDialog(sources: QuickOpenSources()),
                  ),
                  child: const Text('open'),
                ),
              ),
            ),
          ),
          // As the app's route builds the page (lib/routes/app_routes.dart), the search going to the fake forum.
          GoRoute(
            path: ScreenPaths.search,
            name: ScreenPaths.search,
            builder: (_, state) => SearchPage(keyword: state.uri.queryParameters['keyword'], repository: searches),
          ),
          GoRoute(
            path: ScreenPaths.threadV1,
            name: ScreenPaths.threadV1,
            builder: (_, state) {
              opened.add('${ScreenPaths.threadV1} ${state.uri.queryParameters}');
              return const Scaffold(body: Text('thread'));
            },
          ),
        ],
      );
    });

    tearDown(() => router.dispose());

    testWidgets('"Search: <text>" shows the results without another press', (tester) async {
      await pumpApp(tester, MaterialApp.router(routerConfig: router));
      await settle(tester);
      await tester.tap(find.text('open'));
      await settle(tester);
      await tester.enterText(find.byKey(const Key('quickOpenField')), 'abc');
      await tester.pump();
      // Nothing else matches: the search is the only line, and Enter opens it.
      expect(find.text(t.quickOpen.search(text: 'abc')), findsOneWidget);
      await tester.testTextInput.receiveAction(TextInputAction.go);
      await settle(tester);

      expect(find.byType(QuickOpenDialog), findsNothing);
      expect(searches.asked, [(keyword: 'abc', fid: '0', uid: '0', authorName: '', page: 0)]);
      expect(find.byType(SearchedThreadCard), findsNWidgets(2));
      expect(_keywordFocused(tester), isFalse);
      expect(await savedHistory(tester), ['abc']);
      await leave(tester);
    });

    testWidgets('a forum link as the keyword is opened, not searched', (tester) async {
      await pumpApp(tester, MaterialApp.router(routerConfig: router));
      await settle(tester);
      unawaited(
        router.pushNamed(ScreenPaths.search, queryParameters: {'keyword': '$baseUrl/forum.php?mod=viewthread&tid=456'}),
      );
      await settle(tester);
      expect(searches.asked, isEmpty);
      expect(opened, hasLength(1));
      expect(opened.single, allOf(contains(ScreenPaths.threadV1), contains('tid: 456')));
      await leave(tester);
    });
  });
}
