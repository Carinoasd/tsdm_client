/// Offline copies are made, listed and read in the order the thread page reads a thread opened from a list
/// (`ThreadPage.fromQuery`: the setting `threadReverseOrder`, oldest floor first by default, which asks `ordertype=2`).
///
/// The batch download asks that order, so a thread it saved opens without network as the route asks it; "update all"
/// loads the threads saved by reading and deletes the pages they no longer have, adds the pages a copy lacks only into
/// the room the limit of the pages of a thread leaves (a page kept without order takes none), so no page kept is pushed
/// out, and loads the pages kept past the most a copy is completed to again when something changed; the list of the
/// copies names every thread from a saved page of it, whatever the request of that page. A copy kept without
/// `ordertype` (0, the batch of earlier versions) is still read for the oldest-first request and the other way round,
/// never for newest first, an author filter or an exact order, nor when the page came newest first (its author's
/// order). The batch takes such a copy for the thread's when nothing is kept in the reading order: "update all" loads
/// it again in that order, a page without order going only once its page in the reading order is kept (no page kept
/// twice, none lost), and a download leaves a whole one alone. With newest first on, the batch asks `ordertype=1` and
/// the first page lookup of a blocked author reads the page kept so.
///
/// The thread page itself, opened by its route on a copy of the batch, is in test_224 ('thread page'). The answers are
/// the structured fixtures of test_214 served to the test account, and the web page of the same thread for a page kept
/// without the plugin (read offline, named in the list, checked by "update all" alike); no network.
library;

import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fpdart/fpdart.dart' hide State;
import 'package:talker_flutter/talker_flutter.dart';
import 'package:tsdm_client/constants/url.dart';
import 'package:tsdm_client/exceptions/exceptions.dart';
import 'package:tsdm_client/features/offline_thread/batch/offline_batch_cubit.dart';
import 'package:tsdm_client/features/offline_thread/batch/offline_batch_source.dart';
import 'package:tsdm_client/features/offline_thread/repository/offline_thread_repository.dart';
import 'package:tsdm_client/features/offline_thread/view/offline_threads_page.dart';
import 'package:tsdm_client/features/settings/repositories/settings_repository.dart';
import 'package:tsdm_client/features/thread/v1/repository/thread_repository.dart';
import 'package:tsdm_client/features/thread/v1/utils/parse_thread_document.dart';
import 'package:tsdm_client/features/tsdmapp/tsdmapp_api.dart';
import 'package:tsdm_client/i18n/strings.g.dart';
import 'package:tsdm_client/instance.dart';
import 'package:tsdm_client/shared/models/models.dart';
import 'package:tsdm_client/shared/providers/cookie_provider/cookie_provider.dart';
import 'package:tsdm_client/shared/providers/net_client_provider/net_client_provider.dart';
import 'package:tsdm_client/shared/providers/net_client_provider/net_error_saver.dart';
import 'package:tsdm_client/shared/providers/providers.dart';
import 'package:tsdm_client/shared/providers/storage_provider/models/database/database.dart';
import 'package:tsdm_client/shared/providers/storage_provider/storage_provider.dart';

/// The account the copies are of.
const _uid = 1000;

/// The thread of the fixture `thread_v3_plain.json` (one page, eight replies, first floor 1).
const _tid = 9199345;

const _title = '[Rulebot multi fixture 20260930-101846] FID2 版規問答測試';

/// The structured answer of the thread as the forum serves it to [uid], with [change] applied.
String _answer(int uid, {void Function(Map<String, dynamic> json)? change}) {
  final json = jsonDecode(File('test/data/tsdmapp/thread_v3_plain.json').readAsStringSync()) as Map<String, dynamic>;
  json['uid'] = uid;
  change?.call(json);
  return jsonEncode(json);
}

/// Page [page] of the thread when it has [replies] replies on [pages] pages, served to the test account.
String _pageOf(int page, {int replies = 8, int pages = 3}) => _answer(
  _uid,
  change: (json) {
    json['page'] = page;
    json['pages'] = pages;
    (json['thread'] as Map<String, dynamic>)
      ..['replies'] = replies
      ..['allreplies'] = replies;
  },
);

/// The same thread's page 1 as the web page serves it (no plugin): eight replies on one page, its order not told.
String _webPage() => File('test/data/tsdmapp/thread_plain.html').readAsStringSync();

/// The forum: [answer] for every request, or no network at all while [offline].
final class _Forum implements HttpClientAdapter {
  String Function(Map<String, String> query) answer = (_) => _answer(_uid);

  bool offline = false;

  /// The query of every thread page request.
  final requests = <Map<String, String>>[];

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    final query = options.uri.queryParameters;
    if (query['mod'] == 'viewthread') {
      requests.add(query);
    }
    if (offline) {
      throw DioException.connectionError(requestOptions: options, reason: 'offline');
    }
    return ResponseBody.fromString(
      answer(query),
      200,
      headers: {
        Headers.contentTypeHeader: ['application/json; charset=utf-8'],
      },
    );
  }

  @override
  void close({bool force = false}) {}
}

T _right<T>(Either<AppException, T> either) => either.fold((e) => throw e, (v) => v);

/// Frames with real time in between: the database answers on the real event loop.
Future<void> _settle(WidgetTester tester, {int rounds = 8}) async {
  for (var i = 0; i < rounds; i++) {
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 10)));
    await tester.pump(const Duration(milliseconds: 50));
  }
}

void main() {
  late AppDatabase db;
  late StorageProvider storage;
  late SettingsRepository settings;
  late _Forum forum;
  late OfflineThreadRepository copies;

  setUpAll(() async {
    talker = TalkerFlutter.init(settings: TalkerSettings(enabled: false));
    await LocaleSettings.setLocale(AppLocale.en);
  });

  setUp(() async {
    db = AppDatabase(NativeDatabase.memory());
    storage = StorageProvider(db, {}, {});
    settings = SettingsRepository(storage);
    await settings.init();
    await settings.setValue(SettingsKeys.offlineThreads, true);
    // A page is only saved for an account stored on this device.
    await storage.saveCookie(username: 'Alice', uid: _uid, cookie: {'Ystv_2132_auth': 'x'});
    forum = _Forum();
    TsdmAppApi.reset();
    copies = OfflineThreadRepository(storage: storage, settings: settings, currentUid: () => _uid);
    getIt
      ..registerSingleton<StorageProvider>(storage)
      ..registerSingleton<SettingsRepository>(settings)
      ..registerSingleton<OfflineThreadRepository>(copies)
      ..registerSingleton<NetErrorSaver>(NetErrorSaver())
      ..registerFactory<CookieProvider>(CookieProvider.buildEmpty, instanceName: ServiceKeys.empty)
      ..registerFactory<NetClientProvider>(
        () => NetClientProvider.buildNoCookie(dio: Dio(BaseOptions(baseUrl: baseUrl))..httpClientAdapter = forum),
      );
  });

  tearDown(() async {
    await getIt.reset();
    await settings.dispose();
    await db.close();
  });

  Future<List<OfflineThreadEntity>> saved() => storage.fetchAllOfflineThreadPages();

  Future<void> keep({required int orderType, int page = 1, int authorId = 0, String? body, DateTime? at}) =>
      storage.saveOfflineThreadPage(
        uid: _uid,
        tid: _tid,
        page: page,
        orderType: orderType,
        authorId: authorId,
        body: body ?? _answer(_uid),
        savedAt: at ?? DateTime(2026, 12, 1, 8),
      );

  /// Page [page] of the thread asked without network, as the thread page asks it: opened from a list (the route
  /// `ThreadPage.fromQuery`) with the setting off asks oldest floor first, `reverseOrder: false`; a link to a floor asks
  /// no order, `reverseOrder: null`.
  Future<Either<AppException, ThreadPageInfo>> readOffline({
    int page = 1,
    bool? reverseOrder = false,
    int? exactOrder,
    String? author,
  }) {
    forum.offline = true;
    return ThreadRepository(offline: copies)
        .fetchThreadPage(
          tid: '$_tid',
          pageNumber: page,
          reverseOrder: reverseOrder,
          exactOrder: exactOrder,
          onlyVisibleUid: author,
        )
        .run();
  }

  /// The batch in [mode] over the thread, without pauses, once its writes are done.
  Future<OfflineBatchState> runBatch(OfflineBatchMode mode) async {
    final cubit = OfflineBatchCubit(
      mode: mode,
      source: AppOfflineBatchSource(uid: _uid, offline: copies),
      wait: (_) async {},
    );
    addTearDown(cubit.close);
    await cubit.start((_) async => (jobs: [(tid: _tid, title: _title)], failure: null));
    await copies.pendingWrites;
    expect(cubit.state.failures, isEmpty);
    return cubit.state;
  }

  test('a thread the batch saved is read without network as the route of the thread page asks it', () async {
    final facts = await AppOfflineBatchSource(uid: _uid, offline: copies).fetch(_tid, 1);
    expect(facts.title, _title);
    expect(forum.requests.single['ordertype'], '2', reason: 'the order the thread page opened from a list asks');
    expect((await saved()).map((e) => (e.page, e.orderType, e.authorId)), [(1, 2, 0)]);

    final page = _right(await readOffline());
    expect(page.offlineSavedAt, isNotNull);
    expect(page.postList.first.postFloor, 1);
  });

  test('with newest first on, the batch asks and keeps that order, which the route asks then', () async {
    await settings.setValue(SettingsKeys.threadReverseOrder, true);
    await AppOfflineBatchSource(uid: _uid, offline: copies).fetch(_tid, 1);
    expect(forum.requests.single['ordertype'], '1');
    expect((await saved()).single.orderType, 1);

    expect(_right(await readOffline(reverseOrder: true)).offlineSavedAt, isNotNull);
  });

  test('"update all" loads a thread saved by reading, and deletes the pages it no longer has', () async {
    // Read online as the route asks it: kept oldest floor first, three pages; page 3 was loaded the longest ago and
    // tells eight replies on three pages. The author's floors are another request: left alone.
    await keep(orderType: 2, page: 3, body: _pageOf(3), at: DateTime(2026, 12, 1, 8));
    await keep(orderType: 2, page: 2, body: _pageOf(2), at: DateTime(2026, 12, 1, 9));
    await keep(orderType: 2, body: _pageOf(1), at: DateTime(2026, 12, 1, 10));
    await keep(orderType: 2, page: 3, authorId: 1001, body: _pageOf(3), at: DateTime(2026, 12, 1, 10));

    // Replies were deleted since: one page left.
    forum.answer = (_) => _pageOf(1, replies: 2, pages: 1);
    final cubit = OfflineBatchCubit(
      mode: OfflineBatchMode.update,
      source: AppOfflineBatchSource(uid: _uid, offline: copies),
      wait: (_) async {},
    );
    addTearDown(cubit.close);
    await cubit.start((_) async => (jobs: [(tid: _tid, title: _title)], failure: null));
    await copies.pendingWrites;

    expect(forum.requests.map((q) => (q['tid'], q['page'], q['ordertype'])), [('$_tid', '1', '2')]);
    expect((cubit.state.saved, cubit.state.skipped), (1, 0));
    expect(cubit.state.failures, isEmpty);
    expect(
      (await saved()).map((e) => (e.page, e.orderType, e.authorId)).toSet(),
      {(1, 2, 0), (3, 2, 1001)},
      reason: 'pages 2 and 3 of the default request are gone, the author filter is another request',
    );
  });

  group('"update all" of a copy read past the most pages a copy is completed to', () {
    Future<Set<(int, int, int)>> rows() async => {for (final e in await saved()) (e.page, e.orderType, e.authorId)};

    /// Page [page] of a thread of thirty pages with [replies] replies.
    String pageOf(int page, {int replies = 449}) => _pageOf(page, replies: replies, pages: 30);

    // Read from a list: page 1 and the last three pages of the thread, and the floors of Bob on page 1 (another
    // request, which counts in the pages of the thread as well); page 30 was loaded the longest ago.
    Future<void> keepRead() async {
      await keep(orderType: 2, page: 30, body: pageOf(30), at: DateTime(2026, 12, 1, 8));
      await keep(orderType: 2, page: 29, body: pageOf(29), at: DateTime(2026, 12, 1, 9));
      await keep(orderType: 2, page: 28, body: pageOf(28), at: DateTime(2026, 12, 1, 10));
      await keep(orderType: 2, body: pageOf(1), at: DateTime(2026, 12, 1, 11));
      await keep(orderType: 2, authorId: 1001, body: pageOf(1), at: DateTime(2026, 12, 1, 12));
    }

    test('nothing new: the pages it lacks fill the room left only, no page kept is pushed out', () async {
      await keepRead();
      forum.answer = (query) => pageOf(int.parse(query['page'] ?? '1'));

      final state = await runBatch(OfflineBatchMode.update);

      final kept = await rows();
      expect(kept, containsAll(<(int, int, int)>[(28, 2, 0), (29, 2, 0), (30, 2, 0), (1, 2, 1001)]));
      expect(kept, hasLength(20));
      // Twenty pages of a thread at most: five kept, fifteen more.
      expect(forum.requests.map((q) => q['page']), ['1', for (var page = 2; page <= 16; page++) '$page']);
      expect(state.saved, 1);
      for (final page in [28, 29, 30]) {
        expect(_right(await readOffline(page: page)).offlineSavedAt, isNotNull, reason: 'page $page is still read');
      }
    });

    test('a reply since: the pages kept past it are loaded again too', () async {
      await keepRead();
      forum.answer = (query) => pageOf(int.parse(query['page'] ?? '1'), replies: 450);

      await runBatch(OfflineBatchMode.update);

      expect(forum.requests.map((q) => q['page']), [
        '1',
        for (var page = 2; page <= 16; page++) '$page',
        '28',
        '29',
        '30',
      ]);
      expect(await rows(), hasLength(20));
      final page30 = _right(await readOffline(page: 30));
      expect(page30.replyCount, 450, reason: 'loaded again');
    });

    test('pages kept without order are loaded into the copy whatever the room left: they take no more', () async {
      // A copy of the batch of earlier versions whose page 1 was loaded again in the reading order, and seventeen
      // pages of Bob's floors: twenty pages of the thread, no room left.
      await keep(orderType: 0, page: 3, body: _pageOf(3), at: DateTime(2026, 12, 1, 8));
      await keep(orderType: 0, page: 2, body: _pageOf(2), at: DateTime(2026, 12, 1, 9));
      await keep(orderType: 2, body: _pageOf(1), at: DateTime(2026, 12, 1, 10));
      for (var page = 1; page <= 17; page++) {
        await keep(orderType: 2, page: page, authorId: 1001, body: _pageOf(page), at: DateTime(2026, 12, 1, 11));
      }
      forum.answer = (query) => _pageOf(int.parse(query['page'] ?? '1'));

      await runBatch(OfflineBatchMode.update);

      expect(forum.requests.map((q) => q['page']), ['1', '2', '3']);
      expect(await rows(), containsAll(<(int, int, int)>[(1, 2, 0), (2, 2, 0), (3, 2, 0)]));
    });
  });

  testWidgets('the list of the copies names a thread saved by reading, and one kept for an author filter only', (
    tester,
  ) async {
    await tester.runAsync(() async {
      await keep(orderType: 2);
      await storage.saveOfflineThreadPage(
        uid: _uid,
        tid: 1120,
        page: 2,
        orderType: 2,
        authorId: 1001,
        body: _answer(
          _uid,
          change: (json) => (json['thread'] as Map<String, dynamic>)['subject'] = 'The floors of Bob',
        ),
        savedAt: DateTime(2026, 12, 1, 9),
      );
    });
    await tester.pumpWidget(TranslationProvider(child: const MaterialApp(home: OfflineThreadsPage())));
    await _settle(tester, rounds: 12);

    expect(find.byKey(const ValueKey('offline-thread-$_tid')), findsOneWidget);
    expect(find.text(_title), findsOneWidget);
    expect(find.text('The floors of Bob'), findsOneWidget);
    expect(find.text('#$_tid'), findsNothing, reason: 'no thread is named by its id');
    expect(find.text('#1120'), findsNothing);
    await tester.pumpWidget(const SizedBox());
    await _settle(tester, rounds: 2);
  });

  testWidgets('the list of the copies names a thread from a page kept from the web page', (tester) async {
    await tester.runAsync(() => keep(orderType: 2, page: 2, body: _webPage()));
    await tester.pumpWidget(TranslationProvider(child: const MaterialApp(home: OfflineThreadsPage())));
    await _settle(tester, rounds: 12);

    expect(find.text(_title), findsOneWidget, reason: 'read from the web page');
    expect(find.text('#$_tid'), findsNothing);
    await tester.pumpWidget(const SizedBox());
    await _settle(tester, rounds: 2);
  });

  group('a copy kept under the other key of the oldest-first order', () {
    test('kept without order by an earlier batch, it is read for the route asking oldest first', () async {
      await keep(orderType: 0);
      final page = _right(await readOffline());
      expect(page.offlineSavedAt, DateTime(2026, 12, 1, 8));
      expect(page.title, _title);
      await keep(orderType: 0, page: 2, body: _webPage());
      expect(_right(await readOffline(page: 2)).postList.map((e) => e.postID), contains('3954'), reason: 'web page');
    });

    test('kept oldest first by reading, it is read for a link asking no order', () async {
      await keep(orderType: 2);
      expect(_right(await readOffline(reverseOrder: null)).offlineSavedAt, isNotNull);
    });

    test('the copy of the key asked comes first', () async {
      await keep(orderType: 0, at: DateTime(2026, 12, 1, 8));
      await keep(orderType: 2, at: DateTime(2026, 12, 2, 8));
      expect(_right(await readOffline()).offlineSavedAt, DateTime(2026, 12, 2, 8));
      expect(_right(await readOffline(reverseOrder: null)).offlineSavedAt, DateTime(2026, 12, 1, 8));
    });

    test('never for newest first, an author filter or an exact order', () async {
      await keep(orderType: 0);
      await keep(orderType: 2);
      await keep(orderType: 0, authorId: 1001);
      expect((await readOffline(reverseOrder: true)).isLeft(), isTrue, reason: 'newest first is another page');
      expect((await readOffline(author: '1001')).isLeft(), isTrue, reason: 'the author filter, oldest first');
      await storage.deleteOfflineThread(uid: _uid, tid: _tid);
      await keep(orderType: 0);
      expect((await readOffline(exactOrder: 2)).isLeft(), isTrue, reason: 'an exact order asks that key only');
    });

    test("never a page that came newest first, the thread's own order when its author set it", () async {
      // Page 1 read from a list, oldest first; page 2 kept only without order, which the answer tells newest first.
      await keep(orderType: 2, body: _pageOf(1, pages: 2));
      await keep(
        orderType: 0,
        page: 2,
        body: _answer(
          _uid,
          change: (json) {
            json['page'] = 2;
            json['pages'] = 2;
            json['ordertype'] = 1;
          },
        ),
      );

      expect(_right(await readOffline()).newestFirst, isFalse);
      expect((await readOffline(page: 2)).isLeft(), isTrue, reason: 'the floors of one reading come in one order');
      expect(_right(await readOffline(page: 2, reverseOrder: null)).newestFirst, isTrue, reason: 'asked so');
    });
  });

  group('the batch now and a copy its earlier versions kept without order', () {
    Future<Set<(int, int, int)>> rows() async => {for (final e in await saved()) (e.page, e.orderType, e.authorId)};

    test('"update all" loads it again in the reading order, which then keeps it alone', () async {
      await keep(orderType: 0);
      // A reply since.
      forum.answer = (_) => _pageOf(1, replies: 9, pages: 1);

      final state = await runBatch(OfflineBatchMode.update);

      expect(forum.requests.map((q) => (q['page'], q['ordertype'])), [('1', '2')]);
      expect((state.saved, state.skipped), (1, 0));
      expect(await rows(), {(1, 2, 0)}, reason: 'no page kept twice');
    });

    test('nothing new: the pages not loaded again stay without order, still read for the oldest-first route', () async {
      // Page 3 was loaded the longest ago: eight replies on three pages, as the forum still answers.
      await keep(orderType: 0, page: 3, body: _pageOf(3), at: DateTime(2026, 12, 1, 8));
      await keep(orderType: 0, page: 2, body: _pageOf(2), at: DateTime(2026, 12, 1, 9));
      await keep(orderType: 0, body: _pageOf(1), at: DateTime(2026, 12, 1, 10));
      forum.answer = (query) => _pageOf(int.parse(query['page'] ?? '1'));

      final state = await runBatch(OfflineBatchMode.update);

      expect(forum.requests.map((q) => (q['page'], q['ordertype'])), [('1', '2')]);
      expect(state.skipped, 1, reason: 'nothing new');
      expect(
        await rows(),
        {(1, 2, 0), (2, 0, 0), (3, 0, 0)},
        reason: 'page 1 once; a page goes only once it is kept in the reading order',
      );
      expect(_right(await readOffline(page: 3)).offlineSavedAt, DateTime(2026, 12, 1, 8));
    });

    test('kept from the web page: the replies and pages it read tell that nothing is new', () async {
      await keep(orderType: 0, body: _webPage());
      // Unread, the copy would tell no replies, which counts as changed.
      forum.answer = (_) => _pageOf(1, pages: 1);

      final state = await runBatch(OfflineBatchMode.update);

      expect(forum.requests.map((q) => (q['page'], q['ordertype'])), [('1', '2')]);
      expect((state.saved, state.skipped), (0, 1), reason: 'nothing new');
      expect(await rows(), {(1, 2, 0)}, reason: 'page 1 once, in the reading order');
    });

    test('a whole one: the page loaded again pushes no other page of the thread out', () async {
      // Twenty pages, the most a thread keeps, page 20 loaded the longest ago; pages 1 and 2 read since without
      // network from a list (the oldest-first route reads them there), which marks them used last.
      for (var page = 20; page >= 1; page--) {
        await keep(orderType: 0, page: page, body: _pageOf(page, pages: 20), at: DateTime(2026, 12, 1, 8, 20 - page));
      }
      expect(_right(await readOffline()).offlineSavedAt, isNotNull);
      expect(_right(await readOffline(page: 2)).offlineSavedAt, isNotNull);
      forum
        ..offline = false
        ..requests.clear()
        ..answer = (query) => _pageOf(int.parse(query['page'] ?? '1'), pages: 20);

      final state = await runBatch(OfflineBatchMode.update);

      expect(forum.requests.map((q) => (q['page'], q['ordertype'])), [('1', '2')]);
      expect(state.skipped, 1, reason: 'nothing new');
      final kept = await saved();
      expect({for (final e in kept) e.page}, {for (var page = 1; page <= 20; page++) page}, reason: 'no page lost');
      expect(kept, hasLength(20), reason: 'page 1 once');
    });

    test('replies deleted: its pages past the last one go as well', () async {
      await keep(orderType: 0, page: 3, body: _pageOf(3), at: DateTime(2026, 12, 1, 8));
      await keep(orderType: 0, page: 2, body: _pageOf(2), at: DateTime(2026, 12, 1, 9));
      await keep(orderType: 0, body: _pageOf(1), at: DateTime(2026, 12, 1, 10));
      forum.answer = (_) => _pageOf(1, replies: 2, pages: 1);

      final state = await runBatch(OfflineBatchMode.update);

      expect(forum.requests.map((q) => (q['page'], q['ordertype'])), [('1', '2')]);
      expect(state.saved, 1);
      expect(await rows(), {(1, 2, 0)});
    });

    test('downloaded again from the favorites, a whole copy is left alone, not kept twice', () async {
      await keep(orderType: 0);

      final state = await runBatch(OfflineBatchMode.download);

      expect(await rows(), {(1, 0, 0)});
      expect((await copies.copies(_uid)).single.pageCount, 1);
      expect(forum.requests, isEmpty);
      expect(state.skipped, 1);
    });

    test('with newest first on, it is a copy of another order: left alone', () async {
      await settings.setValue(SettingsKeys.threadReverseOrder, true);
      await keep(orderType: 0);

      final state = await runBatch(OfflineBatchMode.update);

      expect(forum.requests, isEmpty);
      expect(state.skipped, 1);
      expect(await rows(), {(1, 0, 0)});
    });
  });

  group('the first page lookup of a blocked author, without network', () {
    test('reads the page the thread page kept newest first, whose first floor is on top', () async {
      await settings.setValue(SettingsKeys.threadReverseOrder, true);
      await keep(orderType: 1);
      forum.offline = true;
      final first = _right(await ThreadRepository(offline: copies).fetchThreadFirstPage(tid: '$_tid').run());
      expect(first.page.postList.first.postFloor, 1);
    });

    test('reads a copy kept without order by an earlier batch', () async {
      await keep(orderType: 0);
      forum.offline = true;
      final first = _right(await ThreadRepository(offline: copies).fetchThreadFirstPage(tid: '$_tid').run());
      expect(first.page.postList.first.postFloor, 1);
    });
  });
}
