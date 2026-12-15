/// Offline copies: "save all offline" (the download of the favorites) adds pages to a thread only into the room the
/// limit of the pages of a thread leaves, as "update all" does, so it never pushes out a page the thread keeps: the
/// pages read past those a copy is completed to, the author's floors.
///
/// Every page of the thread counts, whatever its request. Page one is loaded in any case (the thread opens there from
/// the favorites, and it tells the pages); a page the copy has without order only (the batch of earlier versions, with
/// the reading order oldest first) is replaced where it is and takes no room, even in a copy with no room left, while
/// one kept in the reading order as well is deleted before the room is counted (kept twice, it took two). A thread with
/// no copy gets pages 1 to 20 as before. A copy with no room left gets page one when it lacks it and nothing else, and
/// once page one is kept a later download asks nothing of it. A copy the room leaves short of its pages up to 20 counts
/// as over the limit, whether some pages were loaded or none; a whole copy is skipped as before. The limit of the copies
/// kept (the batch's room for new threads) is another thing: test_370.
///
/// The batch runs over a fake source that keeps the pages of each thread under every request, least recently used
/// first, and trims them to the limit as the offline repository does (the harness of test_370, which keeps the default
/// pages only); the cases over the real offline storage load from a fake forum as test_1509 does, but one without forum,
/// as test_370's database cases do.
library;

import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fpdart/fpdart.dart';
import 'package:talker_flutter/talker_flutter.dart';
import 'package:tsdm_client/constants/url.dart';
import 'package:tsdm_client/exceptions/exceptions.dart';
import 'package:tsdm_client/features/offline_thread/batch/offline_batch_cubit.dart';
import 'package:tsdm_client/features/offline_thread/batch/offline_batch_source.dart';
import 'package:tsdm_client/features/offline_thread/repository/offline_thread_repository.dart';
import 'package:tsdm_client/features/settings/repositories/settings_repository.dart';
import 'package:tsdm_client/features/thread/v1/repository/thread_repository.dart';
import 'package:tsdm_client/features/tsdmapp/tsdmapp_api.dart';
import 'package:tsdm_client/instance.dart';
import 'package:tsdm_client/shared/models/models.dart';
import 'package:tsdm_client/shared/providers/cookie_provider/cookie_provider.dart';
import 'package:tsdm_client/shared/providers/net_client_provider/net_client_provider.dart';
import 'package:tsdm_client/shared/providers/net_client_provider/net_error_saver.dart';
import 'package:tsdm_client/shared/providers/providers.dart';
import 'package:tsdm_client/shared/providers/storage_provider/models/database/database.dart';
import 'package:tsdm_client/shared/providers/storage_provider/storage_provider.dart';

/// The request a page is kept under.
enum _Request {
  /// The order threads are read in, no author filter: the default request, the one the batch loads.
  reading,

  /// Without order (the batch of earlier versions): the same page loaded in the reading order replaces it.
  unordered,

  /// The floors of one author.
  author,
}

/// A forum with the threads in `forum`, and the pages kept of each thread under every request.
final class _Source implements OfflineBatchSource {
  @override
  int get limit => 50;

  @override
  int get pagesPerThread => 20;

  /// Threads of the fake forum: tid -> (replies, pages).
  final Map<int, ({int replies, int pages})> forum = {};

  /// The pages kept of every thread, least recently used first.
  final Map<int, List<(_Request, int)>> kept = {};

  /// What the page loaded the longest ago of a copy tells; none known when absent.
  final Map<int, OfflineThreadFacts> facts = {};

  /// Every request made, in order.
  final List<(int, int)> requests = [];

  /// Keep [pages] of thread [tid] under [request], used after the pages kept before.
  void keep(int tid, _Request request, Iterable<int> pages) =>
      kept.putIfAbsent(tid, () => []).addAll([for (final page in pages) (request, page)]);

  /// The pages of thread [tid] kept under [request], in order.
  List<int> pagesOf(int tid, _Request request) => [
    for (final (kind, page) in kept[tid] ?? const <(_Request, int)>[])
      if (kind == request) page,
  ]..sort();

  @override
  Future<int> copyCount() async => kept.length;

  @override
  Future<OfflineCopyFacts?> copyOf(int tid) async {
    if (!kept.containsKey(tid)) {
      return null;
    }
    final reading = pagesOf(tid, _Request.reading);
    final unordered = pagesOf(tid, _Request.unordered);
    // As the app's source has it: a thread with pages kept without order only is a copy of that order.
    return (
      facts: facts[tid] ?? (title: null, replyCount: null, totalPages: 0),
      pages: reading.isEmpty ? unordered : reading,
      unordered: reading.isEmpty
          ? const <int>[]
          : [
              for (final page in unordered)
                if (!reading.contains(page)) page,
            ],
      pageCount: kept[tid]!.length,
    );
  }

  @override
  Future<void> dropPagesAfter(int tid, int page) async {}

  @override
  Future<bool> dropPagesKeptTwice(int tid) async {
    final reading = pagesOf(tid, _Request.reading);
    final pages = kept[tid];
    final before = pages?.length ?? 0;
    pages?.removeWhere((row) => row.$1 == _Request.unordered && reading.contains(row.$2));
    return (pages?.length ?? 0) < before;
  }

  @override
  Future<OfflineThreadFacts> fetch(int tid, int page) async {
    requests.add((tid, page));
    final thread = forum[tid]!;
    // Kept in the reading order, in place of the same page kept so or without order, and used last; past the limit
    // the least recently used pages of the thread go.
    final pages = kept.putIfAbsent(tid, () => [])
      ..removeWhere((row) => row.$2 == page && row.$1 != _Request.author)
      ..add((_Request.reading, page));
    if (pages.length > pagesPerThread) {
      pages.removeRange(0, pages.length - pagesPerThread);
    }
    return (title: 't$tid', replyCount: thread.replies, totalPages: thread.pages);
  }
}

/// The batch in [mode] over the threads [tids] of [source], without pauses.
Future<OfflineBatchState> _run(OfflineBatchMode mode, OfflineBatchSource source, List<int> tids) async {
  final cubit = OfflineBatchCubit(mode: mode, source: source, wait: (_) async {});
  await cubit.start((_) async => (jobs: [for (final tid in tids) (tid: tid, title: 't$tid')], failure: null));
  await cubit.close();
  return cubit.state;
}

/// "Save all offline" over the threads [tids] of [source], without pauses.
Future<OfflineBatchState> _download(OfflineBatchSource source, List<int> tids) =>
    _run(OfflineBatchMode.download, source, tids);

List<int> _range(int from, int to) => [for (var page = from; page <= to; page++) page];

/// The account the copies are of.
const _uid = 1000;

/// The batch's source over the real offline storage: the copies as the app reads them, and a page loaded saved as the
/// thread page saves an answer (the reading order, the pages of its thread trimmed after it), without forum.
final class _StoredSource implements OfflineBatchSource {
  _StoredSource(this._offline, {required this.totalPages}) : _app = AppOfflineBatchSource(uid: _uid, offline: _offline);

  final OfflineThreadRepository _offline;
  final AppOfflineBatchSource _app;

  /// The pages of every thread of the forum.
  final int totalPages;

  /// The pages asked, in order.
  final List<int> requests = [];

  @override
  int get limit => _app.limit;

  @override
  int get pagesPerThread => _app.pagesPerThread;

  @override
  Future<int> copyCount() => _app.copyCount();

  @override
  Future<OfflineCopyFacts?> copyOf(int tid) => _app.copyOf(tid);

  @override
  Future<void> dropPagesAfter(int tid, int page) => _app.dropPagesAfter(tid, page);

  @override
  Future<bool> dropPagesKeptTwice(int tid) => _app.dropPagesKeptTwice(tid);

  @override
  Future<OfflineThreadFacts> fetch(int tid, int page) async {
    requests.add(page);
    _offline.save(OfflineThreadKey(uid: _uid, tid: tid, page: page, orderType: 2, authorId: 0), 'page $page');
    await _offline.writesDone;
    return (title: 't$tid', replyCount: totalPages * 20 - 1, totalPages: totalPages);
  }
}

/// The thread of the fixture `thread_v3_plain.json`, which [_Forum] serves page by page.
const _tid = 9199345;

/// Page [page] of the thread as the forum serves it to the test account, on [pages] pages with [replies] replies.
String _pageOf(int page, {required int pages, int? replies}) {
  final json = (jsonDecode(File('test/data/tsdmapp/thread_v3_plain.json').readAsStringSync()) as Map<String, dynamic>)
    ..['uid'] = _uid
    ..['page'] = page
    ..['pages'] = pages;
  (json['thread'] as Map<String, dynamic>)
    ..['replies'] = replies ?? pages * 20 - 1
    ..['allreplies'] = replies ?? pages * 20 - 1;
  return jsonEncode(json);
}

/// The forum: the page asked of a thread of [pages] pages for every request, or no network at all while [offline].
final class _Forum implements HttpClientAdapter {
  int pages = 30;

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
      _pageOf(int.parse(query['page'] ?? '1'), pages: pages),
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

void main() {
  setUpAll(() => talker = TalkerFlutter.init(settings: TalkerSettings(enabled: false)));

  group('download into the room the limit of the pages of a thread leaves', () {
    test('a thread read near its end keeps the pages read: only what fits is added', () async {
      final source = _Source()
        ..forum[1] = (replies: 799, pages: 40)
        ..keep(1, _Request.reading, _range(30, 40))
        ..facts[1] = (title: 't1', replyCount: 799, totalPages: 40);

      final state = await _download(source, [1]);

      // Eleven pages kept: page one and eight more make twenty.
      expect(source.requests, [for (final page in _range(1, 9)) (1, page)]);
      expect(source.pagesOf(1, _Request.reading), [..._range(1, 9), ..._range(30, 40)]);
      expect((state.saved, state.skipped, state.overLimit), (0, 0, 1), reason: 'pages 10 to 20 do not fit');
      expect(state.failures, isEmpty);
    });

    test("a thread read in its author's floors keeps them: the default pages fill the room they leave", () async {
      final source = _Source()
        ..forum[1] = (replies: 599, pages: 30)
        ..keep(1, _Request.author, _range(1, 5));

      final state = await _download(source, [1]);

      expect(source.requests.map((r) => r.$2), _range(1, 15));
      expect(source.pagesOf(1, _Request.author), _range(1, 5));
      expect(source.kept[1], hasLength(20));
      expect((state.saved, state.overLimit), (0, 1), reason: 'pages 16 to 20 do not fit');
    });

    test('a page kept without order is replaced where it is and takes no room', () async {
      // Page one in the reading order, pages 2 and 3 kept by the batch of earlier versions, fifteen pages of the
      // author's floors: eighteen pages of the thread.
      final source = _Source()
        ..forum[1] = (replies: 199, pages: 10)
        ..keep(1, _Request.unordered, [2, 3])
        ..keep(1, _Request.reading, [1])
        ..keep(1, _Request.author, _range(1, 15))
        ..facts[1] = (title: 't1', replyCount: 199, totalPages: 10);

      await _download(source, [1]);

      // Pages 2 and 3 move to the reading order in place; two pages more fit.
      expect(source.requests.map((r) => r.$2), _range(1, 5));
      expect(source.pagesOf(1, _Request.reading), _range(1, 5));
      expect(source.pagesOf(1, _Request.unordered), isEmpty);
      expect(source.pagesOf(1, _Request.author), _range(1, 15));
    });

    test('a thread with no copy gets pages 1 to 20, as before', () async {
      final source = _Source()..forum[1] = (replies: 899, pages: 45);

      final state = await _download(source, [1]);

      expect(source.requests.map((r) => r.$2), _range(1, 20));
      expect(source.kept[1], hasLength(20));
      expect(state.saved, 1);
    });

    test('a copy with no room left gets page one it lacks and nothing else, then is left alone', () async {
      final source = _Source()
        ..forum[1] = (replies: 799, pages: 40)
        ..keep(1, _Request.reading, _range(21, 40))
        ..facts[1] = (title: 't1', replyCount: 799, totalPages: 40);

      final first = await _download(source, [1]);

      expect(source.requests, [(1, 1)]);
      expect((first.saved, first.overLimit), (0, 1), reason: 'page one is new, pages 2 to 20 do not fit');
      // Page one pushed out the page used the longest ago, as it does in "update all".
      expect(source.pagesOf(1, _Request.reading), [1, ..._range(22, 40)]);

      source.requests.clear();
      final second = await _download(source, [1]);

      expect(source.requests, isEmpty, reason: 'nothing more fits: page one is not asked again');
      expect((second.saved, second.skipped, second.overLimit), (0, 0, 1));
      expect(source.pagesOf(1, _Request.reading), [1, ..._range(22, 40)]);
    });

    test("a copy whose room the author's floors use up, page one kept, is left alone with no request", () async {
      final source = _Source()
        ..forum[1] = (replies: 799, pages: 40)
        ..keep(1, _Request.author, _range(1, 10))
        ..keep(1, _Request.reading, [1, ..._range(31, 39)])
        ..facts[1] = (title: 't1', replyCount: 799, totalPages: 40);

      final state = await _download(source, [1]);

      expect(source.requests, isEmpty);
      expect((state.saved, state.skipped, state.overLimit), (0, 0, 1));
      expect(source.kept[1], hasLength(20));
    });

    // Page one kept without order only takes no room either: loading it replaces it where it is.
    group('page one kept without order only', () {
      _Source source() => _Source()
        ..forum[1] = (replies: 599, pages: 30)
        ..keep(1, _Request.unordered, [1])
        ..keep(1, _Request.reading, _range(2, 10))
        ..facts[1] = (title: 't1', replyCount: 599, totalPages: 30);

      test('a download fills the room of the other ten pages', () async {
        final thread = source();

        final state = await _download(thread, [1]);

        expect(thread.requests.map((r) => r.$2), [1, ..._range(11, 20)]);
        expect(thread.pagesOf(1, _Request.reading), _range(1, 20));
        expect(state.saved, 1);
      });

      test('so does an update', () async {
        final thread = source();

        final state = await _run(OfflineBatchMode.update, thread, [1]);

        expect(thread.requests.map((r) => r.$2), [1, ..._range(11, 20)]);
        expect(thread.pagesOf(1, _Request.reading), _range(1, 20));
        expect(state.saved, 1);
      });
    });
  });

  group('over the offline storage', () {
    late AppDatabase db;
    late StorageProvider storage;
    late SettingsRepository settings;
    late OfflineThreadRepository offline;
    late _Forum forum;

    setUp(() async {
      db = AppDatabase(NativeDatabase.memory());
      storage = StorageProvider(db, {}, {});
      settings = SettingsRepository(storage);
      await settings.init();
      await settings.setValue(SettingsKeys.offlineThreads, true);
      // A page is only saved for an account stored on this device.
      await storage.saveCookie(username: 'Alice', uid: _uid, cookie: {'Ystv_2132_auth': 'x'});
      offline = OfflineThreadRepository(storage: storage, settings: settings, currentUid: () => _uid);
      forum = _Forum();
      TsdmAppApi.reset();
      getIt
        ..registerSingleton<StorageProvider>(storage)
        ..registerSingleton<SettingsRepository>(settings)
        ..registerSingleton<OfflineThreadRepository>(offline)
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

    /// Page [page] of the thread of the forum kept under [orderType], loaded long ago (page one the longest ago).
    Future<void> keep(int page, {required int orderType, int pages = 30, int? replies}) =>
        storage.saveOfflineThreadPage(
          uid: _uid,
          tid: _tid,
          page: page,
          orderType: orderType,
          authorId: 0,
          body: _pageOf(page, pages: pages, replies: replies),
          savedAt: DateTime(2020, 1, 1, 8, page),
        );

    Future<Set<(int, int, int)>> rows() async => {
      for (final e in await storage.fetchAllOfflineThreadPages()) (e.page, e.orderType, e.authorId),
    };

    /// The batch in [mode] over the thread of the forum as the app runs it, once its writes are done.
    Future<OfflineBatchState> runBatch(OfflineBatchMode mode) async {
      final state = await _run(mode, AppOfflineBatchSource(uid: _uid, offline: offline), [_tid]);
      await offline.pendingWrites;
      expect(state.failures, isEmpty);
      return state;
    }

    /// The pages asked of the forum, each with its order.
    List<(String?, String?)> asked() => [for (final query in forum.requests) (query['page'], query['ordertype'])];

    test("the pages read near the end and Bob's floors stay; the pages that fit are added", () async {
      // Read online long ago: pages 30 to 40 from a list, and Bob's floors on pages 1 and 2.
      for (final page in _range(30, 40)) {
        await storage.saveOfflineThreadPage(
          uid: _uid,
          tid: 1,
          page: page,
          orderType: 2,
          authorId: 0,
          body: 'read $page',
          savedAt: DateTime(2020, 1, 1, 8, page),
        );
      }
      for (final page in [1, 2]) {
        await storage.saveOfflineThreadPage(
          uid: _uid,
          tid: 1,
          page: page,
          orderType: 2,
          authorId: 1001,
          body: 'Bob $page',
          savedAt: DateTime(2020, 1, 1, 9, page),
        );
      }
      final source = _StoredSource(offline, totalPages: 40);

      final state = await _download(source, [1]);

      // Thirteen pages kept: page one and six more make twenty.
      expect(source.requests, _range(1, 7));
      expect((state.saved, state.overLimit), (0, 1), reason: 'pages 8 to 20 do not fit');
      final rows = {for (final e in await storage.fetchAllOfflineThreadPages()) (e.page, e.authorId)};
      expect(rows, {
        for (final page in [..._range(1, 7), ..._range(30, 40)]) (page, 0),
        (1, 1001),
        (2, 1001),
      });
    });

    group('pages kept in the reading order and without order alike', () {
      // Read from a list: pages 1 to 10 of a thread of thirty pages in the reading order, and the same pages kept
      // without order from before (the batch of earlier versions, a link to a floor), with a reply less: twenty pages
      // of the thread, ten of the copy.
      Future<void> keepTwice() async {
        for (final page in _range(1, 10)) {
          await keep(page, orderType: 2);
          await keep(page, orderType: 0, replies: 598);
        }
      }

      test('a download deletes those without order, then fills the room they took', () async {
        await keepTwice();

        final state = await runBatch(OfflineBatchMode.download);

        expect(asked(), [
          for (final page in [1, ..._range(11, 20)]) ('$page', '2'),
        ]);
        expect(await rows(), {for (final page in _range(1, 20)) (page, 2, 0)});
        expect((state.saved, state.skipped, state.overLimit), (1, 0, 0));
      });

      test('so does an update', () async {
        await keepTwice();

        final state = await runBatch(OfflineBatchMode.update);

        expect(asked(), [
          for (final page in [1, ..._range(11, 20)]) ('$page', '2'),
        ]);
        expect(await rows(), {for (final page in _range(1, 20)) (page, 2, 0)});
        expect(state.saved, 1);
      });

      test('a link to a floor reads such a page from the reading order once the one without order is gone', () async {
        await keepTwice();
        await runBatch(OfflineBatchMode.download);
        forum.offline = true;

        // A link to a floor asks no order (0).
        final page = _right(
          await ThreadRepository(offline: offline).fetchThreadPage(tid: '$_tid', pageNumber: 5).run(),
        );

        expect(await rows(), isNot(contains((5, 0, 0))));
        expect(page.offlineSavedAt, isNotNull);
        expect(page.replyCount, 599, reason: 'the page kept in the reading order');
      });
    });

    test('a full copy moves the pages it has without order only into the reading order where they are', () async {
      // Pages 1 and 4 to 20 in the reading order, pages 2 and 3 kept without order only: twenty pages, no room left.
      for (final page in [1, ..._range(4, 20)]) {
        await keep(page, orderType: 2);
      }
      for (final page in [2, 3]) {
        await keep(page, orderType: 0);
      }

      final state = await runBatch(OfflineBatchMode.download);

      expect(asked(), [('1', '2'), ('2', '2'), ('3', '2')]);
      // None pushed out: pages 2 and 3 were replaced where they were.
      expect(await rows(), {for (final page in _range(1, 20)) (page, 2, 0)});
      expect(state.saved, 1);
    });

    test('a copy kept in the other order with no room left is over the limit, and then asked nothing', () async {
      // All twenty pages kept oldest floor first; the threads are read newest first since.
      forum.pages = 20;
      for (final page in _range(1, 20)) {
        await keep(page, orderType: 2, pages: 20);
      }
      await settings.setValue(SettingsKeys.threadReverseOrder, true);

      final first = await runBatch(OfflineBatchMode.download);

      expect(asked(), [('1', '1')]);
      expect((first.saved, first.skipped, first.overLimit), (0, 0, 1));
      // Page one pushed out the page used the longest ago; no other page of the other order went.
      expect((await rows()).where((row) => row.$2 == 2), hasLength(19));

      forum.requests.clear();
      final second = await runBatch(OfflineBatchMode.download);

      expect(asked(), isEmpty);
      expect((second.saved, second.skipped, second.overLimit), (0, 0, 1));
      expect((await rows()).where((row) => row.$2 == 2), hasLength(19));
    });
  });
}
