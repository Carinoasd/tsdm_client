import 'dart:convert';

import 'package:tsdm_client/shared/providers/storage_provider/storage_provider.dart';

/// Most threads of an account whose place inside a floor is kept ([saveReadingPlace]): the ones written last.
const readingPlacesKept = 200;

/// The place inside a floor where the reading of a thread stopped: the floor (`pid`) and how far into it, in
/// thousandths of its height (`ReadingProgress.permille`).
typedef ReadingPlace = ({int pid, int permille});

/// Name of the settings row holding the places inside a floor where account [uid] stopped reading threads.
///
/// One JSON object per account, by tid, the thread written last at the end:
/// `{"<tid>": {"pid": <pid>, "permille": <permille>}}`. Kept beside the visit records (`ThreadVisitHistory`), not in
/// them: the records and the cross-device sync stay as they are, and a place is only read back with the record of its
/// floor (see `ReadingProgressStore`).
String readingPlacesKey(int uid) => '$readingPlacesKeyPrefix$uid';

/// Start of the names of the rows of [readingPlacesKey]: the rows of every account go with the whole visit history.
const readingPlacesKeyPrefix = 'readingPlaces.';

/// The places inside a floor where account [uid] stopped reading, by tid. An unreadable row or entry, or a read that
/// fails, reads as none: the floor is then gone on with from its top.
Future<Map<int, ReadingPlace>> readingPlacesOf(StorageProvider storage, int uid) async {
  try {
    return await _placesOf(storage, uid);
  } on Object catch (_) {
    return {};
  }
}

/// [readingPlacesOf] for a write ([saveReadingPlace]): a read that fails is the caller's, so that the row is not written
/// over with the one place the write knows; an unreadable row reads as none (nothing in it to keep).
Future<Map<int, ReadingPlace>> _placesOf(StorageProvider storage, int uid) async {
  // Quietly: most accounts have no row, and it is read again with every change of the visit records.
  final raw = await storage.getStringQuietly(readingPlacesKey(uid));
  if (raw == null) {
    return {};
  }
  try {
    final json = jsonDecode(raw);
    if (json is! Map<String, dynamic>) {
      return {};
    }
    return {
      for (final MapEntry(:key, :value) in json.entries)
        if ((int.tryParse(key), value) case (final int tid, {'pid': final int pid, 'permille': final int permille}))
          tid: (pid: pid, permille: permille),
    };
  } on FormatException {
    return {};
  }
}

/// Keep [permille] inside floor [pid] as the place where account [uid] stopped reading thread [tid], or forget the
/// place of the thread when either is null. At most [readingPlacesKept] threads stay, the ones written last. No place
/// is kept for a thread whose visit is not recorded ([StorageProvider.hasThreadVisit]), as no progress is: a page
/// still open after its record was deleted from the history does not list the thread again.
///
/// Read and written in one go ([StorageProvider.exclusively]): a place forgotten meanwhile (the sync took a reading
/// position in) does not come back. Nothing to change (the place kept already, no place to forget) takes no lock:
/// the row is read first, and read again under the lock before it is written. A read of the row that fails is thrown,
/// the row left as it is.
Future<void> saveReadingPlace(
  StorageProvider storage,
  int uid,
  int tid, {
  required int? pid,
  required int? permille,
}) async {
  final place = pid == null || permille == null ? null : (pid: pid, permille: permille);
  // Most saves and forgets (a record deleted, a reading position the sync took in) change nothing: the lock they would
  // take is waited for by the other side of the database (the Android background service).
  if ((await _placesOf(storage, uid))[tid] == place) {
    return;
  }
  await storage.exclusively(() async {
    final places = await _placesOf(storage, uid);
    final kept = place != null && await storage.hasThreadVisit(uid: uid, tid: tid) ? place : null;
    if (places[tid] == kept) {
      return;
    }
    // Moved to the end: the thread written last.
    places.remove(tid);
    if (kept != null) {
      places[tid] = kept;
    }
    while (places.length > readingPlacesKept) {
      places.remove(places.keys.first);
    }
    if (places.isEmpty) {
      await storage.deleteKey(readingPlacesKey(uid));
      return;
    }
    await storage.saveString(
      readingPlacesKey(uid),
      jsonEncode({
        for (final MapEntry(:key, :value) in places.entries) '$key': {'pid': value.pid, 'permille': value.permille},
      }),
    );
  });
}

/// Forget the place inside a floor kept for thread [tid] of account [uid]: a reading position the cross-device sync
/// took in carries none, and the place kept was in the position it replaces.
Future<void> forgetReadingPlace(StorageProvider storage, int uid, int tid) =>
    saveReadingPlace(storage, uid, tid, pid: null, permille: null);
