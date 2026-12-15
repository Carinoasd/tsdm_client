/// The search results tell the replies and the views of each thread, as the forum's result page prints them under the
/// title ("1272 个回复 - 5534 次查看"), and a thread read before is no longer dimmed for good: the replies posted since
/// the last visit undim its title and show "+N", as on the forum lists (find-5).
///
/// * the web page: the counts of the row `p.xg1`; none (null) for a row without it, as in the old plugin layout;
/// * the forum's app API (`schema: 6`): the row's `replies` and `views`; an older answer without them gives none;
/// * the card: the info row with the counts and "+N"; without counts it looks as before (no info row, a thread read
///   before stays dimmed).
library;

import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:talker_flutter/talker_flutter.dart';
import 'package:tsdm_client/constants/url.dart';
import 'package:tsdm_client/features/blocking/utils/thread_author_cache.dart';
import 'package:tsdm_client/features/reading_progress/cubit/reading_progress_cubit.dart';
import 'package:tsdm_client/features/reading_progress/models/reading_progress.dart';
import 'package:tsdm_client/features/reading_progress/repository/reading_progress_store.dart';
import 'package:tsdm_client/features/search/models/models.dart';
import 'package:tsdm_client/features/search/utils/search_page_api.dart';
import 'package:tsdm_client/features/settings/bloc/settings_bloc.dart';
import 'package:tsdm_client/features/settings/repositories/settings_repository.dart';
import 'package:tsdm_client/i18n/strings.g.dart';
import 'package:tsdm_client/instance.dart';
import 'package:tsdm_client/shared/providers/cookie_provider/cookie_provider.dart';
import 'package:tsdm_client/shared/providers/image_cache_provider/image_cache_provider.dart';
import 'package:tsdm_client/shared/providers/net_client_provider/net_client_provider.dart';
import 'package:tsdm_client/shared/providers/providers.dart';
import 'package:tsdm_client/shared/providers/storage_provider/models/database/database.dart';
import 'package:tsdm_client/shared/providers/storage_provider/storage_provider.dart';
import 'package:tsdm_client/shared/repositories/fragments_repository/fragments_repository.dart';
import 'package:tsdm_client/widgets/card/thread_card/thread_card.dart';
import 'package:universal_html/parsing.dart';

const _uid = 1000;

Map<String, dynamic> _json(String name) =>
    jsonDecode(File('test/data/tsdmapp/$name').readAsStringSync()) as Map<String, dynamic>;

/// One row of the forum's search result page, its statistics row [stats] left out when null.
String _li(int tid, {String? stats = '1272 个回复 - 5534 次查看'}) =>
    '''
<li class="pbw" id="$tid">
<h3 class="xs3"><a href="forum.php?mod=viewthread&amp;tid=$tid&amp;highlight=x" target="_blank">thread $tid</a></h3>
${stats == null ? '' : '<p class="xg1">$stats</p>'}
<p>EXCERPT</p>
<p>
<span>2026-8-31 08:43</span>
-
<span><a href="home.php?mod=space&amp;uid=1000" target="_blank">Alice</a></span>
-
<span><a href="forum.php?mod=forumdisplay&amp;fid=2" target="_blank" class="xi1">Board</a></span>
</p>
</li>''';

SearchedThread _parse(String li) =>
    SearchedThread.fromLiNode(parseHtmlDocument('<ul>$li</ul>').querySelector('li.pbw')!)!;

/// A row of the forum's app API answer (`schema: 6`).
Map<String, dynamic> _apiRow(int tid, {int? replies, int? views}) => {
  'tid': tid,
  'fid': 2,
  'forum': 'Board',
  'subject': 'thread $tid',
  'author': 'Alice',
  'authorid': _uid,
  'anonymous': 0,
  'dateline': 1792293941,
  'moved': 0,
  'replies': ?replies,
  'views': ?views,
};

/// No image is loaded: the avatars fail at once, nothing goes to the network.
final class _NoImages implements HttpClientAdapter {
  @override
  Future<ResponseBody> fetch(RequestOptions options, Stream<Uint8List>? requestStream, Future<void>? cancelFuture) =>
      throw DioException.connectionError(requestOptions: options, reason: 'offline');

  @override
  void close({bool force = false}) {}
}

void main() {
  setUpAll(() {
    talker = TalkerFlutter.init(settings: TalkerSettings(enabled: false));
  });

  group('the web page', () {
    test('the statistics row under the title gives the replies and the views', () {
      final thread = _parse(_li(42));
      expect(thread.replyCount, 1272);
      expect(thread.viewCount, 5534);
    });

    test('a row without it has no counts, the row itself is kept', () {
      final thread = _parse(_li(42, stats: null));
      expect(thread.tid, 42);
      expect(thread.replyCount, isNull);
      expect(thread.viewCount, isNull);
    });

    test('every row of a recorded result page carries its counts', () {
      final result = SearchResult.fromDocument(
        parseHtmlDocument(File('test/data/search_filtered_x5.html').readAsStringSync()),
      );
      expect(result.data, isNotEmpty);
      expect(result.data!.map((e) => e.replyCount), everyElement(0));
      expect(result.data!.first.viewCount, 19);
    });

    test('the old plugin layout prints no counts: none', () {
      final doc = parseHtmlDocument('''
<div id="ct"><div id="ct_shell"><div id="left_s"><div class="ts_se_rs">
<p><a href="$baseUrl/forum.php?mod=viewthread&tid=42">thread 42</a></p>
<p><a href="$baseUrl/home.php?mod=space&uid=1000">Alice</a><span class="dateshow">: 2026-8-31 08:43</span>
<span class="fid"><a class="forum_l" href="$baseUrl/forum.php?mod=forumdisplay&fid=2">Board</a></span></p>
</div></div></div></div>''');
      final thread = SearchResult.fromDocument(doc).data!.single;
      expect(thread.tid, 42);
      expect(thread.replyCount, isNull);
      expect(thread.viewCount, isNull);
    });
  });

  group("the forum's app API", () {
    test('the replies and the views of the row', () {
      final thread = SearchedThread.fromApi(_apiRow(42, replies: 12, views: 345));
      expect(thread.replyCount, 12);
      expect(thread.viewCount, 345);
      // A moved thread is the row of its target, without a count of its own, as on the forum lists.
      expect(SearchedThread.fromApi({..._apiRow(42, replies: 12, views: 345), 'moved': 43}).replyCount, 0);
    });

    test('a recorded answer: every row carries its counts', () {
      final result = searchResultFromApi(_json('search_v6_results.json'));
      expect(result.data, isNotEmpty);
      expect(result.data!.map((e) => e.replyCount), everyElement(isNotNull));
      expect(result.data!.map((e) => e.viewCount), everyElement(isNotNull));
      expect(result.data!.first.viewCount, 1);
    });

    test('an older answer without the counts: none, not 0', () {
      final thread = SearchedThread.fromApi(_apiRow(42));
      expect(thread.tid, 42);
      expect(thread.replyCount, isNull);
      expect(thread.viewCount, isNull);
    });
  });

  group('the card', () {
    late AppDatabase db;
    late StorageProvider storage;
    late SettingsRepository settings;
    late SettingsBloc settingsBloc;
    late MemoryReadingProgressStore store;

    setUpAll(() async {
      await LocaleSettings.setLocale(AppLocale.zhTw);
    });

    setUp(() async {
      db = AppDatabase(NativeDatabase.memory());
      storage = StorageProvider(db, {}, {});
      settings = SettingsRepository(storage);
      getIt
        ..registerSingleton<StorageProvider>(storage)
        ..registerSingleton<SettingsRepository>(settings)
        ..registerSingleton<CookieProvider>(CookieProvider.buildEmpty())
        ..registerFactory<CookieProvider>(CookieProvider.buildEmpty, instanceName: ServiceKeys.empty)
        ..registerSingleton<ImageCacheProvider>(
          ImageCacheProvider(NetClientProvider.buildNoCookie(dio: Dio()..httpClientAdapter = _NoImages())),
        );
      await settings.init();
      settingsBloc = SettingsBloc(settingsRepository: settings, fragmentsRepository: FragmentsRepository());
      store = MemoryReadingProgressStore();
      ThreadAuthorCache.clear();
    });

    tearDown(() async {
      await settingsBloc.close();
      await getIt.get<ImageCacheProvider>().dispose();
      await getIt.reset();
      await settings.dispose();
      await db.close();
    });

    Future<void> pump(WidgetTester tester, List<SearchedThread> threads) async {
      final cubit = await tester.runAsync(() async {
        final cubit = ReadingProgressCubit(store: store, uid: _uid);
        await Future<void>.delayed(const Duration(milliseconds: 10));
        return cubit;
      });
      addTearDown(cubit!.close);
      await tester.pumpWidget(
        TranslationProvider(
          child: BlocProvider<SettingsBloc>.value(
            value: settingsBloc,
            child: BlocProvider<ReadingProgressCubit>.value(
              value: cubit,
              child: MaterialApp(
                home: Scaffold(body: ListView(children: [for (final e in threads) SearchedThreadCard(e)])),
              ),
            ),
          ),
        ),
      );
      // The avatars fail to load (no network): settled, nothing of them is left pending.
      await tester.pumpAndSettle();
    }

    double alphaOf(WidgetTester tester, String title) => tester.widget<Text>(find.text(title)).style!.color!.a;

    testWidgets('read at 10 replies, 12 now: "+2" after the count, the views, and the title not dimmed', (
      tester,
    ) async {
      await tester.runAsync(() async {
        await store.save(_uid, 42, const ReadingProgress(page: 1, floor: 1, seenReplies: 10));
        await store.save(_uid, 43, const ReadingProgress(page: 1, floor: 1, seenReplies: 12));
      });
      await pump(tester, [
        SearchedThread.fromApi(_apiRow(42, replies: 12, views: 345)),
        SearchedThread.fromApi(_apiRow(43, replies: 12, views: 678)),
      ]);
      expect(alphaOf(tester, 'thread 42'), 1);
      expect(find.byKey(const ValueKey('thread-card-new-replies')), findsOneWidget);
      expect(find.textContaining('+2'), findsOneWidget);
      expect(find.text('345'), findsOneWidget);
      // Read with no reply since: dimmed, as on the forum lists.
      expect(alphaOf(tester, 'thread 43'), lessThan(1));
      expect(find.text('678'), findsOneWidget);
    });

    testWidgets('the web page row: the same marks from the counts it prints', (tester) async {
      await tester.runAsync(() => store.save(_uid, 42, const ReadingProgress(page: 1, floor: 1, seenReplies: 1270)));
      await pump(tester, [_parse(_li(42))]);
      expect(alphaOf(tester, 'thread 42'), 1);
      expect(find.textContaining('+2'), findsOneWidget);
      expect(find.text('5534'), findsOneWidget);
    });

    testWidgets('without counts (an older answer): no info row, a thread read before stays dimmed as before', (
      tester,
    ) async {
      await tester.runAsync(() => store.save(_uid, 42, const ReadingProgress(page: 1, floor: 1, seenReplies: 10)));
      await pump(tester, [SearchedThread.fromApi(_apiRow(42)), _parse(_li(44, stats: null))]);
      expect(alphaOf(tester, 'thread 42'), lessThan(1));
      expect(alphaOf(tester, 'thread 44'), 1, reason: 'never read');
      expect(find.byKey(const ValueKey('thread-card-new-replies')), findsNothing);
      expect(find.textContaining('+'), findsNothing);
    });
  });
}
