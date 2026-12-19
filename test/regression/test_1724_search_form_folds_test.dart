/// On a phone the search form folds away once a search found threads: the first results are on the first screen
/// instead of under the form. The result row then says what was searched (keyword, author, forums) and a tap on it
/// opens the form again; it folds again after the next search or page turn. The form folds by the window's width,
/// not by the list pane's of a two-pane window. Before any search the form folded with the app bar's toggle leaves a
/// plain result row. A wider window, a failure and nothing found keep the form open.
library;

import 'dart:async';

import 'package:dio/dio.dart';
import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter/semantics.dart';
import 'package:flutter/services.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fpdart/fpdart.dart' hide State;
import 'package:go_router/go_router.dart';
import 'package:talker_flutter/talker_flutter.dart';
import 'package:tsdm_client/constants/url.dart';
import 'package:tsdm_client/exceptions/exceptions.dart';
import 'package:tsdm_client/features/authentication/repository/authentication_repository.dart';
import 'package:tsdm_client/features/search/models/models.dart';
import 'package:tsdm_client/features/search/repository/search_repository.dart';
import 'package:tsdm_client/features/search/view/search_page.dart';
import 'package:tsdm_client/features/settings/bloc/settings_bloc.dart';
import 'package:tsdm_client/features/settings/repositories/settings_repository.dart';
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
import 'package:tsdm_client/widgets/debounce_buttons.dart';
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
  bool empty = false;

  /// How many pages each search has.
  int pages = 1;

  /// How many threads each page holds: enough of them keep the end of the list, which loads the next page when it
  /// is built, off the screen.
  int perPage = 2;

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
    // A new search asks for page 0: the forum answers with its first page.
    final page = pageNumber < 1 ? 1 : pageNumber;
    return right(
      SearchResult(
        currentPage: page,
        totalPages: pages,
        count: 2,
        data: [
          if (!empty)
            for (var tid = (page - 1) * perPage + 1; tid <= page * perPage; tid++)
              SearchedThread(
                tid: tid,
                title: 'found $tid on $page',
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
  Future<void> pumpApp(WidgetTester tester, Widget materialApp, {Size size = const Size(400, 800)}) async {
    tester.view
      ..physicalSize = size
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

  final form = find.byType(Form);
  final edit = find.byKey(const ValueKey('search-result-edit'));
  final searched = find.byKey(const ValueKey('search-result-searched'));

  Future<void> searchFromForm(WidgetTester tester, String keyword) async {
    await tester.enterText(find.byType(TextFormField).first, keyword);
    await tester.tap(find.widgetWithText(DebounceFilledButton, t.searchPage.form.search));
    await settle(tester);
  }

  testWidgets('a phone: the form folds once threads are found, the row says what was searched', (tester) async {
    final searches = _Searches();
    await pumpApp(
      tester,
      MaterialApp(
        home: SearchPage(repository: searches, fid: '8'),
      ),
    );
    await settle(tester);
    expect(form, findsOneWidget);
    expect(edit, findsNothing);
    await searchFromForm(tester, 'abc');
    expect(searches.asked, hasLength(1));
    expect(form, findsNothing);
    expect(find.text('found 1 on 1'), findsOneWidget);
    expect(
      tester.widget<Text>(searched).data,
      t.searchPage.result.searched(what: 'abc · ${t.searchPage.result.inForums(count: 1)}'),
    );
    // The first result high on the screen, right under the result row.
    expect(tester.getTopLeft(find.text('found 1 on 1')).dy, lessThan(400));
  });

  testWidgets('a tap on the row opens the form again, as it was', (tester) async {
    await pumpApp(tester, MaterialApp(home: SearchPage(repository: _Searches())));
    await settle(tester);
    await searchFromForm(tester, 'abc');
    expect(form, findsNothing);
    final handle = tester.ensureSemantics();
    // Told to a screen reader as what it does.
    final node = tester.getSemantics(edit).getSemanticsData();
    expect(node.hint, t.searchPage.result.editSearch);
    expect(node.hasAction(SemanticsAction.tap), isTrue);
    handle.dispose();
    await tester.tap(edit);
    await settle(tester);
    expect(form, findsOneWidget);
    expect(find.widgetWithText(TextFormField, 'abc'), findsOneWidget);
    expect(searched, findsNothing);
  });

  testWidgets('the author searched is named', (tester) async {
    await pumpApp(
      tester,
      MaterialApp(
        home: SearchPage(repository: _Searches(), authorName: 'Bob'),
      ),
    );
    await settle(tester);
    expect(form, findsNothing);
    expect(
      tester.widget<Text>(searched).data,
      t.searchPage.result.searched(what: t.searchPage.result.byAuthor(name: 'Bob')),
    );
  });

  testWidgets('a wide window keeps the form', (tester) async {
    await pumpApp(
      tester,
      MaterialApp(home: SearchPage(repository: _Searches())),
      size: const Size(800, 1400),
    );
    await settle(tester);
    await searchFromForm(tester, 'abc');
    expect(find.text('found 1 on 1'), findsOneWidget);
    expect(form, findsOneWidget);
    expect(edit, findsNothing);
  });

  testWidgets('a wide window with two panes: the form stays, the window is what counts, not the list pane', (
    tester,
  ) async {
    // The page in the list pane of its two-pane layout, which needs a router; the pane is narrower than a phone.
    final router = GoRouter(
      routes: [
        GoRoute(
          path: '/',
          builder: (_, _) => SearchPage(repository: _Searches()),
        ),
      ],
    );
    addTearDown(router.dispose);
    await pumpApp(tester, MaterialApp.router(routerConfig: router), size: const Size(1200, 800));
    await settle(tester);
    expect(tester.getSize(form).width, lessThan(600));
    await searchFromForm(tester, 'abc');
    expect(find.text('found 1 on 1'), findsOneWidget);
    expect(form, findsOneWidget);
    expect(edit, findsNothing);
  });

  testWidgets('a phone: the form opened again folds again after the next search', (tester) async {
    final searches = _Searches();
    await pumpApp(tester, MaterialApp(home: SearchPage(repository: searches)));
    await settle(tester);
    await searchFromForm(tester, 'abc');
    await tester.tap(edit);
    await settle(tester);
    expect(form, findsOneWidget);
    await searchFromForm(tester, 'def');
    expect(searches.asked.map((e) => e.keyword), ['abc', 'def']);
    expect(form, findsNothing);
    expect(tester.widget<Text>(searched).data, t.searchPage.result.searched(what: 'def'));
  });

  testWidgets('a phone: the form opened again folds again after a page turn', (tester) async {
    final searches = _Searches()
      ..pages = 3
      ..perPage = 20;
    await pumpApp(tester, MaterialApp(home: SearchPage(repository: searches)));
    await settle(tester);
    await searchFromForm(tester, 'abc');
    await tester.tap(edit);
    await settle(tester);
    expect(form, findsOneWidget);
    final next = find.byTooltip(
      MaterialLocalizations.of(tester.element(find.byType(SearchPage))).nextPageTooltip,
    );
    await tester.tap(next.first);
    await settle(tester);
    expect(searches.asked.map((e) => e.page), [0, 2]);
    expect(find.text('found 21 on 2'), findsOneWidget);
    expect(form, findsNothing);
    expect(edit, findsOneWidget);
  });

  testWidgets('a phone, nothing searched yet: the form folded by the app bar leaves a plain result row', (
    tester,
  ) async {
    await pumpApp(tester, MaterialApp(home: SearchPage(repository: _Searches())));
    await settle(tester);
    await tester.tap(
      find.byTooltip(MaterialLocalizations.of(tester.element(find.byType(SearchPage))).expandedIconTapHint),
    );
    await settle(tester);
    expect(form, findsNothing);
    expect(searched, findsNothing);
    expect(edit, findsNothing);
  });

  testWidgets('a phone, a refused search: the form stays', (tester) async {
    final searches = _Searches()..tooSoon = true;
    await pumpApp(tester, MaterialApp(home: SearchPage(repository: searches)));
    await settle(tester);
    await searchFromForm(tester, 'abc');
    expect(find.byType(FailureView), findsOneWidget);
    expect(form, findsOneWidget);
  });

  testWidgets('a phone, nothing found: the form stays', (tester) async {
    final searches = _Searches()..empty = true;
    await pumpApp(tester, MaterialApp(home: SearchPage(repository: searches)));
    await settle(tester);
    await searchFromForm(tester, 'abc');
    expect(find.text(t.searchPage.result.noData), findsOneWidget);
    expect(form, findsOneWidget);
  });
}
