/// Taking back the notification of the auto sync about an account once its items were read in the app ("mark all
/// read", the notice page shown for that account), as the notification of a followed thread is taken back once the
/// thread is read: left alone, it would stay in the shade, keeping the launcher's dot, until tapped, swiped away or
/// replaced by a newer result.
library;

import 'dart:convert';

import 'package:flutter/widgets.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:tsdm_client/features/local_notice/direct_reply.dart';
import 'package:tsdm_client/features/local_notice/keys.dart';
import 'package:tsdm_client/features/local_notice/show.dart';
import 'package:tsdm_client/i18n/strings.g.dart';
import 'package:tsdm_client/instance.dart';
import 'package:tsdm_client/shared/providers/storage_provider/storage_provider.dart';
import 'package:tsdm_client/utils/platform.dart';

/// Record that the notification of the auto sync without a tag under [id] ([localNoticeId], [localNoticeIdOf]) is
/// posted now (or [at]) about account [uid] (null when it names none), in [storage] (the one of `getIt` by default):
/// `{"uid": <uid>, "at": <ms>}` under [StorageProvider.localNoticePostedKey], the account it announces (0 for none) and
/// when it was posted. Written right before it is posted, so a take back reading it after the post knows the post came
/// after the read. A failure is logged, the notification is posted all the same.
///
/// The app and the Android background message service both post under these ids ([showLocalNotificationWith]), so
/// what was posted is kept in the shared database: the shared [localNoticeId] announces whichever account was in use
/// when it was posted, and a result posted after the items were read must stay. One setting per id: the two isolates
/// never write over each other's record of another id.
Future<void> recordLocalNoticePost(StorageProvider? storage, {required int id, required int? uid, DateTime? at}) async {
  final store = storage ?? (getIt.isRegistered<StorageProvider>() ? getIt.get<StorageProvider>() : null);
  if (store == null) {
    return;
  }
  try {
    await store.saveString(
      StorageProvider.localNoticePostedKey(id),
      jsonEncode({'uid': uid ?? 0, 'at': (at ?? DateTime.now()).millisecondsSinceEpoch}),
    );
  } on Object catch (e) {
    // The text of a database error holds the statement's values: the id of an account's notification and the uid.
    talker.warning(
      'local notice: what the ${localNoticeIdKind(id)} notification announces was not recorded: '
      '${e.runtimeType}',
    );
  }
}

/// What [recordLocalNoticePost] recorded for [id], null when nothing (posted by an older version, or never) or
/// something unreadable.
Future<({int uid, int at})?> _postOf(StorageProvider storage, int id) async {
  // Quietly: [StorageProvider.getString] logs a missing record by its name, which holds the id of an account's own
  // notification, its uid in it ([localNoticeIdOf]).
  final raw = await storage.getStringQuietly(StorageProvider.localNoticePostedKey(id));
  if (raw == null || raw.isEmpty) {
    return null;
  }
  try {
    return switch (jsonDecode(raw)) {
      {'uid': final int uid, 'at': final int at} => (uid: uid, at: at),
      _ => null,
    };
  } on FormatException {
    return null;
  }
}

/// Whether the notification without a tag under [id] was posted about account [uid] at [before] (milliseconds) or
/// earlier.
///
/// Recorded ([recordLocalNoticePost]): its account and its time say it. Not recorded, it was posted by an older
/// version, before this one ran: the account's own id ([localNoticeIdOf]) names its account; the shared
/// [localNoticeId] does not, and counts only while [uid] is the one account saved on this device.
Future<bool> _postedBefore(StorageProvider storage, int id, {required int uid, required int before}) async {
  final post = await _postOf(storage, id);
  if (post != null) {
    return post.uid == uid && post.at <= before;
  }
  if (id != localNoticeId) {
    return true;
  }
  final users = await storage.getAllUsers();
  return users.length == 1 && users.single.uid == uid;
}

/// Take back, through [plugin], the notifications of the auto sync about account [uid] that were posted before the
/// member read its items in the app at [readAt], then the summaries left alone ([syncLocalNoticeGroupSummaries]).
/// Nothing while [resumed] says the app is not in front: asked again before each one. Never throws.
///
/// * The account's own notification ([localNoticeIdOf]), and the shared [localNoticeId] only when it was last posted
///   about [uid] ([_postedBefore]).
/// * Android: the notifications of the account offering the direct reply ([directReplyTag] names the account), found
///   in the shade. They are closed the way the isolate of a reply closes the one the reply was typed in
///   ([RepliedNotice]): posted again without the action, then taken back once the system showed that ([sealedFor]). A
///   notification its app cancels while a reply typed in it is being sent stays in the shade with the text under it,
///   offering the action again, until it is swiped away; the isolate of that reply closes it the same way meanwhile,
///   either order ends with it gone. A newer item of the same target posted meanwhile has other texts and stays.
///
/// What was posted after [readAt] (a sync of the app or of the background message service announcing what came after
/// the read) is never taken back: the time each notification was posted is in the shared database
/// ([recordLocalNoticePost], [DirectReplyPins.claimedAt]). Read right before each one is taken back; a result posted
/// in the moment between that read and the cancel is the one left uncovered. The notifications of followed threads,
/// watched forums, the outcomes of direct replies and the background message service are never touched.
///
/// [storage] is the one of `getIt` by default; [android] (the platform by default) says whether the shade is read.
Future<void> takeBackSyncNotifications({
  required FlutterLocalNotificationsPlugin plugin,
  required Translations translations,
  required int uid,
  required DateTime readAt,
  required bool Function() resumed,
  StorageProvider? storage,
  @visibleForTesting bool? android,
  @visibleForTesting Duration sealedFor = directReplySealedFor,
}) async {
  final store = storage ?? (getIt.isRegistered<StorageProvider>() ? getIt.get<StorageProvider>() : null);
  if (store == null || uid <= 0 || !resumed()) {
    return;
  }
  final before = readAt.millisecondsSinceEpoch;
  try {
    var cancelled = 0;
    for (final id in [localNoticeIdOf(uid), localNoticeId]) {
      if (await _postedBefore(store, id, uid: uid, before: before) && resumed()) {
        await plugin.cancel(id: id);
        cancelled++;
      }
    }
    if (!(android ?? isAndroid)) {
      talker.debug('local notice: read in the app, $cancelled taken back');
      return;
    }
    final pins = DirectReplyPins(store);
    final closing = <RepliedNotice>[];
    final seen = <int>{};
    for (final n in await plugin.getActiveNotifications()) {
      final id = n.id;
      if (id == null || !isDirectReplyNoticeId(id) || directReplyAccountOfTag(n.tag) != uid || !seen.add(id)) {
        continue;
      }
      final claimedAt = await pins.claimedAt(id);
      // No pin left: posted more than [DirectReplyPins.keepFor] ago.
      if ((claimedAt != null && claimedAt.millisecondsSinceEpoch > before) || !resumed()) {
        continue;
      }
      final notice = await RepliedNotice.of(plugin, id);
      if (notice != null) {
        await notice.seal(translations, payload: LocalNoticeKeys.openNotificationOf(uid));
        closing.add(notice);
      }
    }
    for (final notice in closing) {
      await notice.remove(shownFor: sealedFor);
    }
    talker.debug('local notice: read in the app, $cancelled taken back, ${closing.length} closed');
    await syncLocalNoticeGroupSummaries(plugin, translations: translations);
  } on Object catch (e) {
    // Only its type: the text of a database error holds the statement's values.
    talker.warning('local notice: taking back the notifications of the auto sync failed: ${e.runtimeType}');
  }
}

/// [takeBackSyncNotifications] with the app's plugin, texts and storage: only while the auto sync posts notifications
/// ([autoSyncPostsNotifications]) and the app is resumed, as the notifications of followed threads are taken back on
/// read.
Future<void> takeBackSyncNotificationsInApp(int uid, {required DateTime readAt}) async {
  bool resumed() => WidgetsBinding.instance.lifecycleState == AppLifecycleState.resumed;
  if (!autoSyncPostsNotifications || !resumed()) {
    return;
  }
  try {
    await takeBackSyncNotifications(plugin: flnp, translations: t, uid: uid, readAt: readAt, resumed: resumed);
  } on Object catch (e) {
    talker.warning('local notice: taking back the notifications of the auto sync failed: ${e.runtimeType}');
  }
}
