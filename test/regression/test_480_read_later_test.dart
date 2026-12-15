/// Read later (「稍後閱讀」): a local list of threads per account, apart from the forum's favorites.
///
/// Kept in the `read_later` table (schema 19), one row per account and thread, the latest put aside first; removed
/// with the account. The cubit follows the account in use. A thread is taken off by hand or once read to its last
/// floor, see [hasReadToEnd]. No network, no real account.
library;

import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:talker_flutter/talker_flutter.dart';
import 'package:tsdm_client/features/read_later/cubit/read_later_cubit.dart';
import 'package:tsdm_client/features/read_later/utils/read_to_end.dart';
import 'package:tsdm_client/instance.dart';
import 'package:tsdm_client/shared/providers/storage_provider/models/database/database.dart';
import 'package:tsdm_client/shared/providers/storage_provider/storage_provider.dart';

/// Storage whose removals fail.
final class _FailingStorage extends StorageProvider {
  _FailingStorage(AppDatabase db) : super(db, {}, {});

  @override
  Future<void> removeReadLater(int uid, int tid) async => throw StateError('disk full');

  @override
  Future<void> clearReadLater(int uid) async => throw StateError('disk full');
}

void main() {
  late AppDatabase db;
  late StorageProvider storage;

  setUpAll(() {
    talker = TalkerFlutter.init(settings: TalkerSettings(enabled: false));
  });

  setUp(() {
    db = AppDatabase(NativeDatabase.memory());
    storage = StorageProvider(db, {}, {});
  });

  tearDown(() async => db.close());

  group('the stored list', () {
    test('the latest put aside comes first, and putting a thread aside again moves it up', () async {
      await storage.addReadLater(uid: 1031, tid: 1, title: 'one', time: DateTime(2026));
      await storage.addReadLater(
        uid: 1031,
        tid: 2,
        title: 'two',
        author: 'Bob',
        forumName: 'forum',
        time: DateTime(2026, 1, 2),
      );
      expect((await storage.fetchReadLater(1031)).map((e) => e.tid), [2, 1]);
      final two = (await storage.fetchReadLater(1031)).first;
      expect((two.threadTitle, two.author, two.forumName), ('two', 'Bob', 'forum'));

      await storage.addReadLater(uid: 1031, tid: 1, title: 'one again', time: DateTime(2026, 1, 3));
      final rows = await storage.fetchReadLater(1031);
      expect(rows.map((e) => e.tid), [1, 2]);
      expect(rows.first.threadTitle, 'one again');
    });

    test('every account has its own list', () async {
      await storage.addReadLater(uid: 1031, tid: 1, title: 'one');
      await storage.addReadLater(uid: 1032, tid: 1, title: 'one');
      await storage.removeReadLater(1031, 1);
      expect(await storage.fetchReadLater(1031), isEmpty);
      expect((await storage.fetchReadLater(1032)).single.tid, 1);
      await storage.clearReadLater(1032);
      expect(await storage.fetchReadLater(1032), isEmpty);
    });

    test('clear empties only the list of the account', () async {
      await storage.addReadLater(uid: 1031, tid: 1, title: 'one');
      await storage.addReadLater(uid: 1031, tid: 2, title: 'two');
      await storage.addReadLater(uid: 1032, tid: 3, title: 'three');
      await storage.clearReadLater(1031);
      expect(await storage.fetchReadLater(1031), isEmpty);
      expect((await storage.fetchReadLater(1032)).single.tid, 3);
    });
  });

  group('the cubit', () {
    /// Let the stream of the stored list deliver (a real wait).
    Future<void> settle() async {
      for (var i = 0; i < 10; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 20));
      }
    }

    test('follows the list of its account', () async {
      await storage.addReadLater(uid: 1031, tid: 1, title: 'one', time: DateTime(2000));
      final cubit = ReadLaterCubit(storageProvider: storage, uid: 1031);
      addTearDown(cubit.close);
      await settle();
      expect(cubit.state.loaded, isTrue);
      expect(cubit.state.contains(1), isTrue);
      expect(cubit.state.contains(2), isFalse);

      expect(await cubit.add(tid: 2, title: 'two', author: 'Bob', forumName: 'forum'), isTrue);
      await settle();
      expect(cubit.state.items.map((e) => e.tid), [2, 1]);
      expect(cubit.state.items.first.author, 'Bob');

      await cubit.remove(2);
      await settle();
      expect(cubit.state.items.map((e) => e.tid), [1]);

      await cubit.clear();
      await settle();
      expect(cubit.state.items, isEmpty);
      expect(cubit.state.loaded, isTrue);
    });

    test('threads put aside within one second keep the later thread id first', () async {
      final at = DateTime(2026, 5, 5, 10);
      await storage.addReadLater(uid: 1031, tid: 3, title: 'three', time: at);
      await storage.addReadLater(uid: 1031, tid: 9, title: 'nine', time: at);
      await storage.addReadLater(uid: 1031, tid: 5, title: 'five', time: at);
      expect((await storage.fetchReadLater(1031)).map((e) => e.tid), [9, 5, 3]);
    });

    test('a removed entry is gone from the state at once', () async {
      await storage.addReadLater(uid: 1031, tid: 1, title: 'one');
      final cubit = ReadLaterCubit(storageProvider: storage, uid: 1031);
      addTearDown(cubit.close);
      await settle();
      final removal = cubit.remove(1);
      expect(cubit.state.contains(1), isFalse);
      await removal;

      await storage.addReadLater(uid: 1031, tid: 2, title: 'two');
      await settle();
      final clearing = cubit.clear();
      expect(cubit.state.items, isEmpty);
      await clearing;
    });

    test('a write that fails puts the list back', () async {
      await storage.addReadLater(uid: 1031, tid: 1, title: 'one');
      final failing = _FailingStorage(db);
      final cubit = ReadLaterCubit(storageProvider: failing, uid: 1031);
      addTearDown(cubit.close);
      await settle();
      expect(cubit.state.contains(1), isTrue);
      await cubit.remove(1);
      expect(cubit.state.contains(1), isTrue);
      await cubit.clear();
      expect(cubit.state.items.map((e) => e.tid), [1]);
    });

    test('without an account nothing is kept', () async {
      final cubit = ReadLaterCubit(storageProvider: storage);
      addTearDown(cubit.close);
      expect(cubit.state.uid, isNull);
      expect(await cubit.add(tid: 1, title: 'one'), isFalse);
      await cubit.remove(1);
      await cubit.clear();
      expect(await storage.fetchReadLater(1031), isEmpty);
    });
  });

  group('read to the end', () {
    bool read({
      bool loaded = true,
      bool offline = false,
      bool onlyOneAuthor = false,
      bool readOnFromStart = true,
      bool newestFirst = false,
      bool canLoadMore = false,
      bool hasFloors = true,
      double extentAfter = 0,
    }) => hasReadToEnd(
      loaded: loaded,
      offline: offline,
      onlyOneAuthor: onlyOneAuthor,
      readOnFromStart: readOnFromStart,
      newestFirst: newestFirst,
      canLoadMore: canLoadMore,
      hasFloors: hasFloors,
      extentAfter: extentAfter,
    );

    test('the last page loaded and the list at its end', () {
      expect(read(), isTrue);
      expect(read(extentAfter: readToEndExtent), isTrue);
      expect(read(extentAfter: readToEndExtent + 1), isFalse);
    });

    test('the tracker: from the first page, or going on from where the reading stopped', () {
      final tracker = ReadOnTracker();
      expect(tracker.readOnFromStart, isFalse);
      // Opened on the first page.
      tracker.floorsShown(generation: 0, firstPage: 1, openedResumed: false);
      expect(tracker.readOnFromStart, isTrue);
      // Dropped the first pages while reading on: the same generation, still reading on.
      tracker.floorsShown(generation: 0, firstPage: 3, openedResumed: false);
      expect(tracker.readOnFromStart, isTrue);
      // A jump to the last page replaces the floors.
      tracker.floorsShown(generation: 1, firstPage: 9, openedResumed: false);
      expect(tracker.readOnFromStart, isFalse);
    });

    test('the tracker: opened where the reading stopped, the jump to it and a refresh keep reading on', () {
      final opened = ReadOnTracker()
        ..floorsShown(generation: 0, firstPage: 4, openedResumed: true)
        ..keepFrom(0)
        ..floorsShown(generation: 1, firstPage: 4, openedResumed: true);
      expect(opened.readOnFromStart, isTrue);

      final jumped = ReadOnTracker()
        ..floorsShown(generation: 0, firstPage: 1, openedResumed: false)
        ..continueFrom(0)
        ..floorsShown(generation: 1, firstPage: 5, openedResumed: false);
      expect(jumped.readOnFromStart, isTrue);

      // A refresh of floors that were a jump to the last page stays no reading.
      final last = ReadOnTracker()
        ..floorsShown(generation: 0, firstPage: 1, openedResumed: false)
        ..floorsShown(generation: 1, firstPage: 9, openedResumed: false)
        ..keepFrom(1)
        ..floorsShown(generation: 2, firstPage: 9, openedResumed: false);
      expect(last.readOnFromStart, isFalse);
    });

    test('the tracker: a load that failed does not make a later jump to the last page a reading', () {
      // "Continue" asked, the load failed (generation 1, never shown as floors); then a jump to the last page.
      final tracker = ReadOnTracker()
        ..floorsShown(generation: 0, firstPage: 1, openedResumed: false)
        ..continueFrom(0)
        ..floorsShown(generation: 2, firstPage: 9, openedResumed: false);
      expect(tracker.readOnFromStart, isFalse);
    });

    test('the tracker: a jump to a bookmarked floor, or a thread opened at a floor, is no reading on', () {
      // The bookmark is on the first page: still no reading from the start.
      final jumped = ReadOnTracker()
        ..floorsShown(generation: 0, firstPage: 1, openedResumed: false)
        ..jumpedFrom(0)
        ..floorsShown(generation: 1, firstPage: 1, openedResumed: false);
      expect(jumped.readOnFromStart, isFalse);
      // The next load (a refresh of the first page) reads on again.
      jumped.floorsShown(generation: 2, firstPage: 1, openedResumed: false);
      expect(jumped.readOnFromStart, isTrue);

      final opened = ReadOnTracker()
        ..floorsShown(generation: 0, firstPage: 1, openedResumed: false, openedAtFloor: true);
      expect(opened.readOnFromStart, isFalse);
    });

    test('not before the last page, nor for what is not the whole thread', () {
      expect(read(canLoadMore: true), isFalse);
      expect(read(loaded: false), isFalse);
      expect(read(hasFloors: false), isFalse);
      expect(read(offline: true), isFalse);
      expect(read(onlyOneAuthor: true), isFalse);
      expect(read(newestFirst: true), isFalse);
      // Jumped to the last page: the floors before it were not read.
      expect(read(readOnFromStart: false), isFalse);
    });
  });
}
