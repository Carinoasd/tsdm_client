import 'dart:async';

import 'package:tsdm_client/features/reading_progress/models/reading_progress.dart';
import 'package:tsdm_client/features/reading_progress/repository/reading_places.dart';
import 'package:tsdm_client/shared/providers/storage_provider/storage_provider.dart';
import 'package:tsdm_client/utils/logger.dart';

/// Where the reading progress of the accounts is kept: with the visit records of the threads.
abstract interface class ReadingProgressStore {
  /// The threads account [uid] visited (by tid) with where it stopped reading them, again whenever it changes.
  ///
  /// A thread visited before its progress was kept is there with an empty [ReadingProgress].
  Stream<Map<int, ReadingProgress>> watch(int uid);

  /// Keep [progress] as where account [uid] stopped reading thread [tid].
  ///
  /// [placeOnly]: only the place inside the floor ([ReadingProgress.permille]) moved since the progress kept before;
  /// the visit record stays as it is, its time too (the cross-device sync goes by it).
  Future<void> save(int uid, int tid, ReadingProgress progress, {bool placeOnly = false});
}

/// The reading progress kept with the visit records of the database (`ThreadVisitHistory`, schema 17), the place
/// inside the floor beside them in the settings ([readingPlacesOf]).
///
/// A visit is recorded by the thread page when a page of the thread loads; the progress is written on that record
/// afterwards, and is nothing without it (a thread whose visit is not kept: a blocked author, a guest). A place is read
/// back only with the record of its floor (the same pid): a record written by anything else (the cross-device sync, a
/// record removed) leaves no place on another floor.
final class StorageReadingProgressStore with LoggerMixin implements ReadingProgressStore {
  /// Constructor.
  const StorageReadingProgressStore(this._storage);

  final StorageProvider _storage;

  @override
  Stream<Map<int, ReadingProgress>> watch(int uid) => _storage.watchThreadVisitProgress(uid).asyncMap((rows) async {
    // Read again with every change of the records: a place is written before its record (see [save]).
    final places = await readingPlacesOf(_storage, uid);
    return {
      for (final MapEntry(key: tid, value: row) in rows.entries)
        tid: ReadingProgress(
          page: row.page,
          pid: row.pid,
          floor: row.floor,
          seenReplies: row.seenReplies,
          permille: switch (places[tid]) {
            (:final pid, :final permille) when pid == row.pid => permille,
            _ => null,
          },
        ),
    };
  });

  @override
  Future<void> save(int uid, int tid, ReadingProgress progress, {bool placeOnly = false}) async {
    // The place first: the record written next is read back with it ([watch]). A place not kept leaves the floor to be
    // gone on with from its top; the record is written all the same.
    try {
      await saveReadingPlace(_storage, uid, tid, pid: progress.pid, permille: progress.permille);
    } on Object catch (e, st) {
      error('failed to keep the place inside the floor of thread $tid: $e', e, st);
    }
    if (placeOnly) {
      return;
    }
    await _storage.updateThreadVisitProgress(
      uid: uid,
      tid: tid,
      page: progress.page,
      pid: progress.pid,
      floor: progress.floor,
      seenReplies: progress.seenReplies,
      // When the progress was written: the cross-device sync tells the later progress by it.
      progressUpdated: DateTime.now(),
    );
  }
}

/// A [ReadingProgressStore] in memory: nothing outlives the app (tests).
final class MemoryReadingProgressStore implements ReadingProgressStore {
  final _progress = <int, Map<int, ReadingProgress>>{};
  final _changes = StreamController<int>.broadcast();

  Map<int, ReadingProgress> _snapshot(int uid) => Map.unmodifiable(_progress[uid] ?? const <int, ReadingProgress>{});

  @override
  Stream<Map<int, ReadingProgress>> watch(int uid) {
    StreamSubscription<int>? changes;
    late final StreamController<Map<int, ReadingProgress>> controller;
    controller = StreamController(
      onListen: () {
        controller.add(_snapshot(uid));
        changes = _changes.stream.where((e) => e == uid).listen((_) => controller.add(_snapshot(uid)));
      },
      onCancel: () => changes?.cancel(),
    );
    return controller.stream;
  }

  @override
  Future<void> save(int uid, int tid, ReadingProgress progress, {bool placeOnly = false}) async {
    (_progress[uid] ??= {})[tid] = progress;
    _changes.add(uid);
  }

  /// Forget everything (tests).
  void clear() {
    final uids = _progress.keys.toList();
    _progress.clear();
    uids.forEach(_changes.add);
  }
}
