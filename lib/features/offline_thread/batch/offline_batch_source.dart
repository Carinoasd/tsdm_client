import 'package:fpdart/fpdart.dart';
import 'package:tsdm_client/features/offline_thread/repository/offline_thread_repository.dart';
import 'package:tsdm_client/features/thread/v1/repository/thread_repository.dart';
import 'package:tsdm_client/utils/logger.dart';

/// What is known of a thread: title, replies and pages.
typedef OfflineThreadFacts = ({String? title, int? replyCount, int totalPages});

/// What the copy of a thread kept now says: the facts of the page it was read from and the pages of the default request
/// (the order threads are read in, [ThreadRepository.readingOrderType], no author filter; without order for a copy of
/// the batch of earlier versions only, see [AppOfflineBatchSource]) that are saved.
///
/// `unordered` are the pages the copy lacks that the thread keeps without order (the other key of the oldest-first
/// order): loading one replaces that page, so it adds none to the thread. `pageCount` is how many pages of the thread
/// are kept under every request (orders, author filters): what [OfflineBatchSource.pagesPerThread] bounds.
typedef OfflineCopyFacts = ({OfflineThreadFacts facts, List<int> pages, List<int> unordered, int pageCount});

/// A request of the batch failed: the forum could not be reached, refused the thread, or did not answer a thread page.
final class OfflineFetchFailure implements Exception {
  /// Constructor.
  const OfflineFetchFailure(this.reason);

  /// Short text for the report.
  final String reason;

  @override
  String toString() => 'OfflineFetchFailure($reason)';
}

/// The account in use is not the one the batch started as, or the offline setting was turned off: nothing more is
/// loaded.
final class OfflineBatchAborted implements Exception {
  /// Constructor.
  const OfflineBatchAborted();
}

/// Where the batch gets threads from and what it keeps: the forum through the thread repository, the copies through
/// the offline repository. An interface so the batch is tested without either.
abstract interface class OfflineBatchSource {
  /// How many threads are kept at most.
  int get limit;

  /// How many pages of one thread are kept at most.
  int get pagesPerThread;

  /// How many threads are kept now, of every account together: what the limit bounds.
  Future<int> copyCount();

  /// The copy of thread [tid] kept now, null when none. `pages` lists the pages of the default request only: empty
  /// for a thread kept for another request (the author's floors only, another order, say).
  Future<OfflineCopyFacts?> copyOf(int tid);

  /// Delete the pages of thread [tid] after page [page]: the thread has fewer pages now.
  Future<void> dropPagesAfter(int tid, int page);

  /// Delete the pages of thread [tid] kept without order (the batch of earlier versions, a link to a floor) that are
  /// kept in the order threads are read in as well: kept twice, a page takes two of the [pagesPerThread], and the copy
  /// has less room than it seems. True when a page went: the copy ([copyOf]) is to be read again.
  Future<bool> dropPagesKeptTwice(int tid);

  /// Load page [page] of thread [tid] (in the order threads are read in, nobody's posts only) from the forum; the
  /// thread repository saves it as the copy, where the thread page opened from a list reads it back. Throws
  /// [OfflineFetchFailure] or [OfflineBatchAborted].
  Future<OfflineThreadFacts> fetch(int tid, int page);
}

/// [OfflineBatchSource] of the app.
final class AppOfflineBatchSource with LoggerMixin implements OfflineBatchSource {
  /// Constructor.
  ///
  /// [uid] is the account the batch runs as: once another one is in use nothing more is loaded.
  AppOfflineBatchSource({required this.uid, OfflineThreadRepository? offline})
    : _offline = offline ?? appOfflineThreads,
      // A page loaded in the reading order replaces the one kept without order (the batch of earlier versions, a link
      // to a floor), within the write saving it: only once the page of the reading order is there, and before the
      // pages of the thread are counted, or the page kept twice would push another one out.
      _threads = ThreadRepository(offline: offline ?? appOfflineThreads, keepPagesOnce: true);

  /// The account the batch runs as.
  final int uid;

  final OfflineThreadRepository _offline;
  final ThreadRepository _threads;

  @override
  int get limit => _offline.limit;

  @override
  int get pagesPerThread => OfflineThreadRepository.pagesPerThread;

  void _checkAccount() {
    if (!_offline.enabled || _offline.currentUid() != uid) {
      throw const OfflineBatchAborted();
    }
  }

  /// The threads kept, read once (the batch loads each thread once, and what it saves is not asked about again; read
  /// again only once pages kept twice are deleted, [dropPagesKeptTwice]), each with the order its pages of the default
  /// request are kept under: the order threads are read in
  /// ([ThreadRepository.readingOrderType]); for a thread with none kept so but some kept without order by the batch of
  /// earlier versions (the other key of the oldest-first order, [ThreadRepository.otherAscendingOrderType]), that one,
  /// so such a copy is updated too, and the pages loaded again move to the reading order ([fetch]). For a thread kept in
  /// both, the pages kept without order only are `unordered`.
  Map<int, ({OfflineThreadCopy copy, int orderType, List<int> unordered})>? _copies;

  Future<Map<int, ({OfflineThreadCopy copy, int orderType, List<int> unordered})>> _loadCopies() async {
    final loaded = _copies;
    if (loaded != null) {
      return loaded;
    }
    final reading = ThreadRepository.readingOrderType;
    final copies = {
      for (final copy in await _offline.copies(uid, orderType: reading))
        copy.tid: (copy: copy, orderType: reading, unordered: const <int>[]),
    };
    final other = ThreadRepository.otherAscendingOrderType(reading);
    if (other != null) {
      for (final copy in await _offline.copies(uid, orderType: other)) {
        final kept = copies[copy.tid]?.copy;
        if (copy.defaultPages.isEmpty || kept == null) {
          continue;
        }
        copies[copy.tid] = kept.defaultPages.isEmpty
            ? (copy: copy, orderType: other, unordered: const <int>[])
            : (
                copy: kept,
                orderType: reading,
                unordered: [
                  for (final page in copy.defaultPages)
                    if (!kept.defaultPages.contains(page)) page,
                ],
              );
      }
    }
    return _copies = copies;
  }

  @override
  Future<int> copyCount() async => _offline.threadCount();

  @override
  Future<OfflineCopyFacts?> copyOf(int tid) async {
    final kept = (await _loadCopies())[tid];
    if (kept == null) {
      return null;
    }
    final (:copy, :orderType, :unordered) = kept;
    final pages = copy.defaultPages;
    final probe = copy.probePage;
    // The page loaded the longest ago tells the replies and pages the copy was made with: a change since shows in it.
    final saved = probe == null
        ? null
        : await _offline.peek(OfflineThreadKey(uid: uid, tid: tid, page: probe, orderType: orderType, authorId: 0));
    final facts = saved == null ? null : _threads.summaryOfSaved(saved.body, pageNumber: probe!);
    return (
      facts: facts ?? (title: null, replyCount: null, totalPages: 0),
      pages: pages,
      unordered: unordered,
      pageCount: copy.pageCount,
    );
  }

  @override
  Future<void> dropPagesAfter(int tid, int page) async {
    _checkAccount();
    // Past the last page there is none in any order: the pages kept without order by earlier versions go as well.
    final reading = ThreadRepository.readingOrderType;
    for (final orderType in [reading, ?ThreadRepository.otherAscendingOrderType(reading)]) {
      await _offline.removePagesAfter(uid: uid, tid: tid, page: page, orderType: orderType);
    }
  }

  @override
  Future<bool> dropPagesKeptTwice(int tid) async {
    // Only the oldest-first reading order has a key without order for the same pages; newest first has none. Taken for
    // the same page as the thread repository's keepPagesOnce takes it, with its caveat: not the same floors in a thread
    // whose author set newest first.
    final reading = ThreadRepository.readingOrderType;
    if (ThreadRepository.otherAscendingOrderType(reading) != 0) {
      return false;
    }
    _checkAccount();
    final deleted = await _offline.removePagesKeptTwice(uid: uid, tid: tid, orderType: 0, keptOrderType: reading);
    if (deleted == 0) {
      return false;
    }
    // Read again on the next look: the pages counted for the thread are fewer now.
    _copies = null;
    return true;
  }

  @override
  Future<OfflineThreadFacts> fetch(int tid, int page) async {
    _checkAccount();
    final result = await _threads
        .fetchThreadPage(tid: '$tid', pageNumber: page, reverseOrder: ThreadRepository.readingNewestFirst)
        .run();
    // The save is queued by the thread repository: wait for it, so the next request starts on a settled database.
    await _offline.writesDone;
    _checkAccount();
    switch (result) {
      case Left(:final value):
        handle(value);
        throw OfflineFetchFailure(value.message ?? value.runtimeType.toString());
      case Right(value: final thread):
        // The copy of an earlier visit shown for a forum that could not be reached is no new page.
        if (thread.offlineSavedAt != null) {
          throw const OfflineFetchFailure('offline');
        }
        if (!thread.havePermission || thread.needLogin || thread.postList.isEmpty) {
          throw const OfflineFetchFailure('refused');
        }
        return (title: thread.title, replyCount: thread.replyCount, totalPages: thread.totalPages);
    }
  }
}
