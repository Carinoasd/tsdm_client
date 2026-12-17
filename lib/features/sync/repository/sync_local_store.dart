import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:fpdart/fpdart.dart';
import 'package:tsdm_client/features/authentication/repository/authentication_repository.dart';
import 'package:tsdm_client/features/blocking/repository/user_block_repository.dart';
import 'package:tsdm_client/features/editor/repository/recent_emoji_store.dart';
import 'package:tsdm_client/features/editor/utils/custom_image_input.dart';
import 'package:tsdm_client/features/editor/utils/custom_image_sync.dart';
import 'package:tsdm_client/features/editor/utils/quick_phrases.dart';
import 'package:tsdm_client/features/floor_bookmark/models/floor_bookmark.dart';
import 'package:tsdm_client/features/floor_bookmark/repository/floor_bookmark_store.dart';
import 'package:tsdm_client/features/forum/utils/frequent_forums.dart';
import 'package:tsdm_client/features/forum_watch/models/forum_watch_config.dart';
import 'package:tsdm_client/features/forum_watch/models/forum_watch_sync.dart';
import 'package:tsdm_client/features/forum_watch/repository/forum_watch_store.dart';
import 'package:tsdm_client/features/local_draft/models/local_draft.dart';
import 'package:tsdm_client/features/local_draft/repository/local_draft_store.dart';
import 'package:tsdm_client/features/read_later/models/read_later_sync.dart';
import 'package:tsdm_client/features/reading_progress/repository/reading_places.dart';
import 'package:tsdm_client/features/settings/repositories/settings_repository.dart';
import 'package:tsdm_client/features/sync/models/sync_removals.dart';
import 'package:tsdm_client/features/sync/models/sync_settings.dart';
import 'package:tsdm_client/features/thread_follow/models/followed_thread.dart';
import 'package:tsdm_client/features/thread_follow/models/followed_thread_sync.dart';
import 'package:tsdm_client/features/thread_follow/repository/followed_thread_store.dart';
import 'package:tsdm_client/instance.dart';
import 'package:tsdm_client/shared/models/models.dart';
import 'package:tsdm_client/shared/providers/cookie_provider/cookie_provider.dart';
import 'package:tsdm_client/shared/providers/storage_provider/storage_provider.dart';
import 'package:tsdm_client/utils/logger.dart';

/// A visit record of a thread as the sync sees it: the visit and where the reading stopped.
@immutable
final class SyncVisit {
  /// Constructor.
  const SyncVisit({
    required this.tid,
    required this.title,
    required this.fid,
    required this.forumName,
    required this.updated,
    this.progressUpdated = 0,
    this.page,
    this.pid,
    this.floor,
    this.seenReplies,
  });

  /// The visit of the document item [item] of thread [tid], null when the item lacks what a record needs.
  static SyncVisit? fromItem(int tid, Map<String, dynamic> item) {
    final title = item['title'];
    final fid = item['fid'];
    if (title is! String || fid is! num) {
      return null;
    }
    int? intOf(Object? v) => v is num ? v.toInt() : null;
    return SyncVisit(
      tid: tid,
      title: title,
      fid: fid.toInt(),
      forumName: item['forum'] is String ? item['forum'] as String : '',
      updated: intOf(item['updated']) ?? 0,
      progressUpdated: intOf(item['progress_updated']) ?? 0,
      page: intOf(item['page']),
      pid: intOf(item['pid']),
      floor: intOf(item['floor']),
      seenReplies: intOf(item['seen']),
    );
  }

  /// Thread id.
  final int tid;

  /// Thread title.
  final String title;

  /// Forum id.
  final int fid;

  /// Forum name.
  final String forumName;

  /// The visit time (milliseconds since the epoch), the item's `updated`: the time of the title and forum fields.
  final int updated;

  /// When the progress fields were written (milliseconds), the item's `progress_updated`; 0 when not known (a
  /// progress kept before schema 18).
  final int progressUpdated;

  /// Where the reading stopped: the page.
  final int? page;

  /// Where the reading stopped: the post id.
  final int? pid;

  /// Where the reading stopped: the floor.
  final int? floor;

  /// The replies the thread had when read.
  final int? seenReplies;

  /// Whether a reading progress is kept (the same test as `SyncDocument.hasProgress` on the item).
  bool get hasProgress => page != null || pid != null || floor != null;

  /// The document item.
  Map<String, dynamic> toItem() => {
    'updated': updated,
    'title': title,
    'fid': fid,
    'forum': forumName,
    'progress_updated': progressUpdated,
    'page': ?page,
    'pid': ?pid,
    'floor': ?floor,
    'seen': ?seenReplies,
  };

  @override
  bool operator ==(Object other) =>
      other is SyncVisit &&
      other.tid == tid &&
      other.title == title &&
      other.fid == fid &&
      other.forumName == forumName &&
      other.updated == updated &&
      other.progressUpdated == progressUpdated &&
      other.page == page &&
      other.pid == pid &&
      other.floor == floor &&
      other.seenReplies == seenReplies;

  @override
  int get hashCode => Object.hash(tid, title, fid, forumName, updated, progressUpdated, page, pid, floor, seenReplies);
}

/// A blocked user as the sync sees it.
@immutable
final class SyncBlock {
  /// Constructor.
  const SyncBlock({required this.uid, required this.username, required this.updated});

  /// The block of the document item [item] of user [uid].
  factory SyncBlock.fromItem(int uid, Map<String, dynamic> item) => SyncBlock(
    uid: uid,
    username: item['username'] is String ? item['username'] as String : '',
    updated: item['updated'] is num ? (item['updated'] as num).toInt() : 0,
  );

  /// The blocked user.
  final int uid;

  /// The name shown for the user.
  final String username;

  /// When the user was blocked (milliseconds since the epoch), the item's `updated`.
  final int updated;

  /// The document item.
  Map<String, dynamic> toItem() => {'updated': updated, 'username': username};

  @override
  bool operator ==(Object other) =>
      other is SyncBlock && other.uid == uid && other.username == username && other.updated == updated;

  @override
  int get hashCode => Object.hash(uid, username, updated);
}

/// The document item of the fast rate template [template] (an item of the `rate_templates` list).
Map<String, dynamic> rateTemplateToItem(FastRateTemplateModel template) => {
  'name': template.name,
  'ww': template.ww,
  'tsb': template.tsb,
  'xc': template.xc,
  'tr': template.tr,
  'fh': template.fh,
  'jl': template.jl,
  'special': template.special,
  'special2': template.special2,
};

/// The fast rate template of the document item [item], null when it is not one (no name, a value not a number).
FastRateTemplateModel? rateTemplateFromItem(Object? item) {
  if (item is! Map) {
    return null;
  }
  final name = item['name'];
  if (name is! String || name.trim().isEmpty) {
    return null;
  }
  int? intOf(String field) => switch (item[field]) {
    final num n when n.isFinite => n.toInt(),
    null => 0,
    _ => null,
  };
  final values = [
    for (final f in const ['ww', 'tsb', 'xc', 'tr', 'fh', 'jl', 'special', 'special2']) intOf(f),
  ];
  if (values.contains(null)) {
    return null;
  }
  return FastRateTemplateModel(
    name: name,
    ww: values[0]!,
    tsb: values[1]!,
    xc: values[2]!,
    tr: values[3]!,
    fh: values[4]!,
    jl: values[5]!,
    special: values[6]!,
    special2: values[7]!,
  );
}

/// The fields of a draft item this version reads; others are kept as they are. A field read here and missing from a
/// draft of this device is no longer the draft's (a draft written on in the forum's editor has no form): the forum's
/// older value of it must not come back.
const syncDraftFields = {
  'updated',
  'deleted',
  'body',
  'delta',
  'subject',
  'fid',
  'tid',
  'replyAction',
  'hint',
  'quote',
  'title',
  'typeId',
  'maybeSent',
  'threadKind',
  'rewardPrice',
  'hongbao',
  'formPost',
  'perm',
  'price',
};

/// The document item of [draft]: its fields as the draft file has them, the time as `updated`.
Map<String, dynamic> draftToItem(LocalDraft draft) => {
  'updated': draft.updatedAt.millisecondsSinceEpoch,
  for (final MapEntry(:key, :value) in draft.toJson().entries)
    if (key != 'updatedAt') key: value,
};

/// The draft of the document item [item] under [key], null when either is not one this version reads.
LocalDraft? draftFromItem(String key, Map<String, dynamic> item) {
  final draftKey = LocalDraftKey.parse(key);
  if (draftKey == null) {
    return null;
  }
  return LocalDraft.fromJson(draftKey, {...item, 'updatedAt': item['updated']});
}

/// What the sync was last told by the forum about an account: the document the forum holds and its `updated`.
typedef SyncLastSynced = ({String document, int updated});

/// What the sync reads and writes on this device.
abstract interface class SyncLocalStore {
  /// The visit records of account [uid].
  Future<List<SyncVisit>> visits(int uid);

  /// Keep the visit of [visit] (title, forum, time) as a record of account [uid], added or replaced; the progress
  /// columns of a record that exists stay.
  Future<void> saveVisit(int uid, SyncVisit visit);

  /// Keep the progress of [visit] (page, pid, floor, seen replies, when written) on the record of account [uid];
  /// nothing when the visit is not recorded.
  Future<void> saveProgress(int uid, SyncVisit visit);

  /// Remove the visit record of thread [tid] of account [uid].
  Future<void> deleteVisit(int uid, int tid);

  /// The quick phrases (of the device, not of one account).
  Future<List<String>> phrases();

  /// Replace the quick phrases.
  Future<void> savePhrases(List<String> phrases);

  /// When the quick phrases last changed (milliseconds), null when never noted.
  Future<int?> phrasesUpdated();

  /// Note when the quick phrases last changed.
  Future<void> savePhrasesUpdated(int updated);

  /// The users account [uid] blocks.
  Future<List<SyncBlock>> blocks(int uid);

  /// Replace the users account [uid] blocks.
  Future<void> saveBlocks(int uid, List<SyncBlock> blocks);

  /// The keyword and forum filters of thread lists of account [uid], removals included.
  Future<ThreadFilters> threadFilters(int uid);

  /// Take the filter records [keywords] and [forums] of the document for account [uid]: per key the later wins
  /// ([ThreadFilters.mergedWith]); nothing is written when nothing changes.
  Future<void> applyThreadFilters(
    int uid, {
    required List<BlockedKeyword> keywords,
    required List<BlockedForum> forums,
  });

  /// The fast rate templates (of the device, not of one account), in their order.
  Future<List<FastRateTemplateModel>> rateTemplates();

  /// Replace the fast rate templates.
  Future<void> saveRateTemplates(List<FastRateTemplateModel> templates);

  /// When the fast rate templates last changed (milliseconds), null when never noted.
  Future<int?> rateTemplatesUpdated();

  /// Note when the fast rate templates last changed.
  Future<void> saveRateTemplatesUpdated(int updated);

  /// The values of the synced settings (of the device), by stored name ([syncedSettingsValues]).
  Future<Map<String, Object>> settingsValues();

  /// Apply the document's settings [values] ([syncedSettingsChanges]), at once.
  Future<void> applySettingsValues(Map<String, dynamic> values);

  /// When the synced settings last changed (milliseconds), null when never noted.
  Future<int?> settingsUpdated();

  /// Note when the synced settings last changed.
  Future<void> saveSettingsUpdated(int updated);

  /// The local drafts of account [uid], null when they can not be read (they are left alone then). When the drafts of
  /// the account were lost on this device (their file set aside), [draftsSeen] is forgotten first: nothing this device
  /// held reads as deleted.
  Future<List<LocalDraft>?> drafts(int uid);

  /// Keep the drafts [save] and delete those of [delete] of account [uid].
  Future<void> applyDrafts(int uid, {required List<LocalDraft> save, required List<LocalDraftKey> delete});

  /// The keys of the drafts of account [uid] this device held (or knew deleted) after its last sync of them, null
  /// before the first: a key of them this device no longer holds was deleted here.
  Future<Set<String>?> draftsSeen(int uid);

  /// Keep [keys] as the [draftsSeen] of account [uid].
  Future<void> saveDraftsSeen(int uid, Set<String> keys);

  /// The floor bookmarks of account [uid], the records of removed ones included; null when they can not be kept on
  /// this device (left alone then).
  Future<List<FloorBookmark>?> bookmarks(int uid);

  /// Keep [save] (bookmarks and records of removed ones) for account [uid], each where it is later than this device's.
  Future<void> applyBookmarks(int uid, List<FloorBookmark> save);

  /// The items of `pinned_forums` this device holds for account [uid] ([frequentForumsSyncItems]): the forums pinned
  /// and the records of the ones unpinned here.
  Future<Map<String, Map<String, dynamic>>> pinnedForums(int uid);

  /// Take the [items] of `pinned_forums` in for account [uid] ([frequentForumsWithSynced]); nothing is written when
  /// nothing changes.
  Future<void> applyPinnedForums(int uid, Map<String, Map<String, dynamic>> items);

  /// What account [uid] watches for new threads, the records of what it stopped watching included; null when it can
  /// not be kept on this device (left alone then).
  Future<ForumWatchConfig?> forumWatch(int uid);

  /// Take the items of `watch_forums` ([forums]) and `watch_keywords` ([keywords]) and the item of `watch_scope`
  /// ([scope]) in for account [uid] ([forumWatchWithSynced]); nothing is written when nothing changes.
  Future<void> applyForumWatch(
    int uid, {
    required Map<String, Map<String, dynamic>> forums,
    required Map<String, Map<String, dynamic>> keywords,
    required Map<String, dynamic>? scope,
  });

  /// The stored names of the synced settings this device knew at its last sync of them, null before this was kept:
  /// a setting added to the sync since takes the forum's value where this device has the default.
  Future<Set<String>?> settingsKnown();

  /// Keep [names] as the [settingsKnown].
  Future<void> saveSettingsKnown(Set<String> names);

  /// The fast reply templates (of the device, not of one account), in their order.
  Future<List<FastReplyTemplateModel>> replyTemplates();

  /// Replace the fast reply templates.
  Future<void> saveReplyTemplates(List<FastReplyTemplateModel> templates);

  /// When the fast reply templates last changed (milliseconds), null when never noted.
  Future<int?> replyTemplatesUpdated();

  /// Note when the fast reply templates last changed.
  Future<void> saveReplyTemplatesUpdated(int updated);

  /// The read later list of account [uid] and the records of the threads it took off.
  Future<({List<ReadLaterSyncEntry> entries, Map<int, int> removed})> readLater(int uid);

  /// Take the items of `read_later` in for account [uid] ([readLaterSyncChanges]); nothing is written when nothing
  /// changes.
  Future<void> applyReadLater(int uid, Map<String, Map<String, dynamic>> items);

  /// The threads account [uid] follows and the records of the ones it unfollowed; null when they can not be kept on
  /// this device (left alone then).
  Future<({List<FollowedThread> threads, Map<int, int> removed})?> followedThreads(int uid);

  /// Take the items of `follows` in for account [uid] ([followedThreadSyncChanges]); nothing is written when nothing
  /// changes.
  Future<void> applyFollowedThreads(int uid, Map<String, Map<String, dynamic>> items);

  /// The saved images of the emoji pickers (of the device, not of one account) and the records of the ones deleted.
  Future<({List<CustomImageSyncEntry> entries, Map<String, int> removed})> customImages();

  /// Take the items of `custom_images` in ([customImageSyncChanges]); nothing is written when nothing changes.
  Future<void> applyCustomImages(Map<String, Map<String, dynamic>> items);

  /// The document the forum held for account [uid] when it was last read or written, null before the first sync.
  Future<SyncLastSynced?> lastSynced(int uid);

  /// Keep [document] as what the forum holds for account [uid], written at [updated] (forum seconds).
  Future<void> saveLastSynced(int uid, String document, int updated);
}

/// [SyncLocalStore] on the app's storage: the visit records, the settings, the block lists.
final class StorageSyncLocalStore with LoggerMixin implements SyncLocalStore {
  /// Constructor.
  const StorageSyncLocalStore({
    required StorageProvider storage,
    required SettingsRepository settings,
    required UserBlockRepository blocks,
    required AuthenticationRepository authentication,
  }) : _storage = storage,
       _settings = settings,
       _blocks = blocks,
       _authentication = authentication;

  final StorageProvider _storage;
  final SettingsRepository _settings;
  final UserBlockRepository _blocks;
  final AuthenticationRepository _authentication;

  /// The settings row of when the quick phrases last changed.
  static const phrasesUpdatedKey = 'sync.phrasesUpdated';

  /// The settings row of when the fast rate templates last changed.
  static const rateTemplatesUpdatedKey = 'sync.rateTemplatesUpdated';

  /// The settings row of when the synced settings last changed.
  static const settingsUpdatedKey = 'sync.settingsUpdated';

  /// The settings row of when the fast reply templates last changed.
  static const replyTemplatesUpdatedKey = 'sync.replyTemplatesUpdated';

  /// The settings row of the names of the synced settings this device knew at its last sync of them.
  static const settingsKnownKey = 'sync.settingsKnown';

  /// The settings row of the drafts an account held after its last sync of them. Removed with the account.
  static String draftsSeenKeyOf(int uid) => StorageProvider.syncDraftsSeenKey(uid);

  /// The settings row of the document the forum held for an account. Removed with the account.
  static String lastDocumentKeyOf(int uid) => StorageProvider.syncLastDocumentKey(uid);

  /// The settings row of the `updated` of the document the forum held for an account. Removed with the account.
  static String lastUpdatedKeyOf(int uid) => StorageProvider.syncLastUpdatedKey(uid);

  @override
  Future<List<SyncVisit>> visits(int uid) async {
    final rows = await _storage.fetchThreadVisitHistoryByUid(uid).run();
    return switch (rows) {
      Right(:final value) => [
        for (final row in value)
          SyncVisit(
            tid: row.tid,
            title: row.threadTitle,
            fid: row.fid,
            forumName: row.forumName,
            updated: row.visitTime.millisecondsSinceEpoch,
            progressUpdated: row.progressUpdated?.millisecondsSinceEpoch ?? 0,
            page: row.lastPage,
            pid: row.lastPid,
            floor: row.lastFloor,
            seenReplies: row.seenReplies,
          ),
      ],
      Left(:final value) => throw value,
    };
  }

  @override
  Future<void> saveVisit(int uid, SyncVisit visit) async {
    // The record names the account: the one in use when verified, else the one the global cookie names.
    final user = _authentication.currentUser;
    final cookieUser = getIt.get<CookieProvider>().userLoginInfo;
    final username = user?.uid == uid ? user?.username : (cookieUser.uid == uid ? cookieUser.username : null);
    await _storage.updateThreadVisitHistory(
      uid: uid,
      tid: visit.tid,
      fid: visit.fid,
      username: username ?? '',
      threadTitle: visit.title,
      forumName: visit.forumName,
      visitTime: DateTime.fromMillisecondsSinceEpoch(visit.updated),
    );
  }

  @override
  Future<void> saveProgress(int uid, SyncVisit visit) async {
    // The sync carries no place inside the floor: the one kept here was in the reading position replaced. Forgotten
    // first, so the record written next is read back without it.
    await _forgetPlace(uid, visit.tid);
    await _storage.updateThreadVisitProgress(
      uid: uid,
      tid: visit.tid,
      page: visit.page,
      pid: visit.pid,
      floor: visit.floor,
      seenReplies: visit.seenReplies,
      progressUpdated: visit.progressUpdated > 0 ? DateTime.fromMillisecondsSinceEpoch(visit.progressUpdated) : null,
    );
  }

  @override
  Future<void> deleteVisit(int uid, int tid) async {
    await _storage.deleteThreadVisitHistory(uid: uid, tid: tid);
    // The place inside the floor kept for the record goes with it: the places list the threads read.
    await _forgetPlace(uid, tid);
  }

  /// Forget the place inside the floor kept for thread [tid] of account [uid] ([forgetReadingPlace]). A failure (the
  /// database held by the other isolate past the retries) is logged and the sync goes on: a place left behind is read
  /// back only while the record stays on its floor.
  Future<void> _forgetPlace(int uid, int tid) async {
    try {
      await forgetReadingPlace(_storage, uid, tid);
    } on Object catch (e, st) {
      error('failed to forget the place inside the floor of thread $tid: $e', e, st);
    }
  }

  @override
  Future<List<String>> phrases() async => decodeQuickPhrases(_settings.currentSettings.editorQuickPhrases);

  @override
  Future<void> savePhrases(List<String> phrases) =>
      _settings.setValue(SettingsKeys.editorQuickPhrases, phrases.isEmpty ? '' : encodeQuickPhrases(phrases));

  @override
  Future<int?> phrasesUpdated() => _storage.getInt(phrasesUpdatedKey);

  @override
  Future<void> savePhrasesUpdated(int updated) => _storage.saveInt(phrasesUpdatedKey, updated);

  @override
  Future<List<SyncBlock>> blocks(int uid) async => [
    for (final user in (await _blocks.load(uid)).users)
      SyncBlock(uid: user.uid, username: user.username, updated: user.blockedAt.millisecondsSinceEpoch),
  ];

  @override
  Future<void> saveBlocks(int uid, List<SyncBlock> blocks) async {
    await _blocks.replaceAll(
      ownerUid: uid,
      users: [
        for (final b in blocks)
          BlockedUser(uid: b.uid, username: b.username, blockedAt: DateTime.fromMillisecondsSinceEpoch(b.updated)),
      ],
    );
  }

  @override
  Future<ThreadFilters> threadFilters(int uid) async => (await _blocks.load(uid)).filters;

  @override
  Future<void> applyThreadFilters(
    int uid, {
    required List<BlockedKeyword> keywords,
    required List<BlockedForum> forums,
  }) async {
    await _blocks.applySyncedFilters(ownerUid: uid, keywords: keywords, forums: forums);
  }

  @override
  Future<List<FastRateTemplateModel>> rateTemplates() async => switch (await _storage.getAllFastRateTemplate().run()) {
    Right(:final value) => value,
    Left(:final value) => throw value,
  };

  @override
  Future<void> saveRateTemplates(List<FastRateTemplateModel> templates) async {
    if (await _storage.replaceAllFastRateTemplates(templates).run() case Left(:final value)) {
      throw value;
    }
  }

  @override
  Future<int?> rateTemplatesUpdated() => _storage.getInt(rateTemplatesUpdatedKey);

  @override
  Future<void> saveRateTemplatesUpdated(int updated) => _storage.saveInt(rateTemplatesUpdatedKey, updated);

  @override
  Future<Map<String, Object>> settingsValues() async => syncedSettingsValues(_settings.currentSettings);

  @override
  Future<void> applySettingsValues(Map<String, dynamic> values) async {
    final changes = syncedSettingsChanges(values, _settings.currentSettings);
    if (changes.isNotEmpty) {
      await _settings.setMixedValues(changes);
    }
  }

  @override
  Future<int?> settingsUpdated() => _storage.getInt(settingsUpdatedKey);

  @override
  Future<void> saveSettingsUpdated(int updated) => _storage.saveInt(settingsUpdatedKey, updated);

  @override
  Future<List<LocalDraft>?> drafts(int uid) async {
    final store = LocalDraftStore.app;
    if (store == null) {
      return null;
    }
    final drafts = await store.listForSync(uid);
    if (store.takeSetAside(uid)) {
      await _storage.deleteKey(draftsSeenKeyOf(uid));
    }
    return drafts;
  }

  @override
  Future<void> applyDrafts(int uid, {required List<LocalDraft> save, required List<LocalDraftKey> delete}) async =>
      LocalDraftStore.app?.applySynced(uid, save: save, delete: delete);

  @override
  Future<Set<String>?> draftsSeen(int uid) async => (await _storage.getStringList(draftsSeenKeyOf(uid)))?.toSet();

  @override
  Future<void> saveDraftsSeen(int uid, Set<String> keys) =>
      _storage.saveStringList(draftsSeenKeyOf(uid), keys.toList());

  @override
  Future<List<FloorBookmark>?> bookmarks(int uid) async => FloorBookmarkStore.app?.items(uid);

  @override
  Future<void> applyBookmarks(int uid, List<FloorBookmark> save) async =>
      FloorBookmarkStore.app?.applySynced(uid, save);

  @override
  Future<Map<String, Map<String, dynamic>>> pinnedForums(int uid) async =>
      frequentForumsSyncItems(FrequentForumsStore.of(_settings.currentSettings, uid));

  @override
  Future<void> applyPinnedForums(int uid, Map<String, Map<String, dynamic>> items) =>
      FrequentForumsStore(_settings).applySynced(uid, items);

  @override
  Future<ForumWatchConfig?> forumWatch(int uid) async => ForumWatchStore.app?.loadConfig(uid);

  @override
  Future<void> applyForumWatch(
    int uid, {
    required Map<String, Map<String, dynamic>> forums,
    required Map<String, Map<String, dynamic>> keywords,
    required Map<String, dynamic>? scope,
  }) async => ForumWatchStore.app?.applySynced(uid, forums: forums, keywords: keywords, scope: scope);

  @override
  Future<Set<String>?> settingsKnown() async => (await _storage.getStringList(settingsKnownKey))?.toSet();

  @override
  Future<void> saveSettingsKnown(Set<String> names) => _storage.saveStringList(settingsKnownKey, names.toList());

  @override
  Future<List<FastReplyTemplateModel>> replyTemplates() async =>
      switch (await _storage.getAllFastReplyTemplate().run()) {
        Right(:final value) => value,
        Left(:final value) => throw value,
      };

  @override
  Future<void> saveReplyTemplates(List<FastReplyTemplateModel> templates) async {
    if (await _storage.replaceAllFastReplyTemplates(templates).run() case Left(:final value)) {
      throw value;
    }
  }

  @override
  Future<int?> replyTemplatesUpdated() => _storage.getInt(replyTemplatesUpdatedKey);

  @override
  Future<void> saveReplyTemplatesUpdated(int updated) => _storage.saveInt(replyTemplatesUpdatedKey, updated);

  @override
  Future<({List<ReadLaterSyncEntry> entries, Map<int, int> removed})> readLater(int uid) async => (
    entries: [
      for (final e in await _storage.fetchReadLater(uid))
        ReadLaterSyncEntry(
          tid: e.tid,
          title: e.threadTitle,
          addedAt: e.addedAt.millisecondsSinceEpoch,
          author: e.author,
          forum: e.forumName,
        ),
    ],
    removed: await _storage.readLaterRemoved(uid),
  );

  @override
  Future<void> applyReadLater(int uid, Map<String, Map<String, dynamic>> items) async {
    final (:entries, :removed) = await readLater(uid);
    final (:save, :remove) = readLaterSyncChanges(entries, removed, items);
    for (final MapEntry(key: tid, value: at) in remove.entries) {
      await _storage.removeReadLaterAt(uid, tid, DateTime.fromMillisecondsSinceEpoch(at));
    }
    for (final e in save) {
      await _storage.addReadLater(
        uid: uid,
        tid: e.tid,
        title: e.title,
        author: e.author,
        forumName: e.forum,
        time: DateTime.fromMillisecondsSinceEpoch(e.addedAt),
      );
    }
  }

  @override
  Future<({List<FollowedThread> threads, Map<int, int> removed})?> followedThreads(int uid) async {
    final store = FollowedThreadStore.app;
    if (store == null) {
      return null;
    }
    return (threads: await store.load(uid), removed: await store.removed(uid));
  }

  @override
  Future<void> applyFollowedThreads(int uid, Map<String, Map<String, dynamic>> items) async =>
      FollowedThreadStore.app?.applySynced(uid, items);

  @override
  Future<({List<CustomImageSyncEntry> entries, Map<String, int> removed})> customImages() async {
    final named = await _storage.customImagesNamed();
    return (
      entries: [
        for (final e in await _storage.fetchCustomImages())
          CustomImageSyncEntry(
            url: e.url,
            name: e.name,
            updated: e.addedAt.millisecondsSinceEpoch,
            named: named[e.url],
          ),
      ],
      removed: await _storage.customImagesRemoved(),
    );
  }

  @override
  Future<void> applyCustomImages(Map<String, Map<String, dynamic>> items) async {
    final (:entries, :removed) = await customImages();
    final (:save, :remove) = customImageSyncChanges(entries, removed, items);
    if (save.isEmpty && remove.isEmpty) {
      return;
    }
    final deleted = await _storage.applySyncedCustomImages(
      save: [for (final e in save) (url: e.url, name: e.name, updated: e.updated, named: e.named)],
      remove: remove,
    );
    // Gone from the recent ones too, as when deleted here.
    for (final url in deleted) {
      await RecentEmojiStore.app?.remove(customImageBBCode(url));
    }
  }

  @override
  Future<SyncLastSynced?> lastSynced(int uid) async {
    final document = await _storage.getString(lastDocumentKeyOf(uid));
    if (document == null) {
      return null;
    }
    return (document: document, updated: await _storage.getInt(lastUpdatedKeyOf(uid)) ?? 0);
  }

  @override
  Future<void> saveLastSynced(int uid, String document, int updated) async {
    await _storage.saveString(lastDocumentKeyOf(uid), document);
    await _storage.saveInt(lastUpdatedKeyOf(uid), updated);
  }
}

/// A [SyncLocalStore] in memory (tests).
final class MemorySyncLocalStore implements SyncLocalStore {
  /// The visit records by account and thread.
  final visitsByUid = <int, Map<int, SyncVisit>>{};

  /// The quick phrases.
  List<String> phraseList = [];

  /// When the quick phrases last changed.
  int? phrasesUpdatedAt;

  /// The block lists by account.
  final blocksByUid = <int, List<SyncBlock>>{};

  /// The thread filters by account.
  final filtersByUid = <int, ThreadFilters>{};

  /// What the forum held, by account.
  final lastByUid = <int, SyncLastSynced>{};

  /// The fast rate templates.
  List<FastRateTemplateModel> templateList = [];

  /// When the fast rate templates last changed.
  int? templatesUpdatedAt;

  /// The values of the synced settings, by stored name.
  Map<String, Object> settingsMap = syncedSettingsDefaults();

  /// When the synced settings last changed.
  int? settingsUpdatedAt;

  /// The drafts by account and key; an account missing reads as none, [draftsUnreadable] as unreadable.
  final draftsByUid = <int, Map<String, LocalDraft>>{};

  /// Accounts whose drafts can not be read.
  final draftsUnreadable = <int>{};

  /// Accounts whose drafts were lost (their file set aside): read as none, [draftsSeen] forgotten.
  final draftsSetAside = <int>{};

  /// Called after each read of the drafts (the tests change the drafts in the middle of a run).
  void Function(int uid)? afterDraftsRead;

  /// The [draftsSeen] by account.
  final draftsSeenByUid = <int, Set<String>>{};

  /// The floor bookmarks by account and key, the records of removed ones included.
  final bookmarksByUid = <int, Map<String, FloorBookmark>>{};

  /// The pinned forums by account (the forums visited lately are no part of the sync).
  final pinnedByUid = <int, FrequentForumsOfAccount>{};

  /// What each account watches for new threads.
  final watchByUid = <int, ForumWatchConfig>{};

  /// Accounts whose watch can not be kept ([forumWatch] reads null).
  final watchUnavailable = <int>{};

  /// The names of the synced settings this device knew at its last sync of them.
  Set<String>? settingsKnownNames;

  /// The fast reply templates.
  List<FastReplyTemplateModel> replyTemplateList = [];

  /// When the fast reply templates last changed.
  int? replyTemplatesUpdatedAt;

  /// The read later lists by account and thread.
  final readLaterByUid = <int, Map<int, ReadLaterSyncEntry>>{};

  /// The records of the threads taken off the read later lists, by account.
  final readLaterRemovedByUid = <int, Map<int, int>>{};

  /// The threads each account follows, the one followed last first.
  final followedByUid = <int, List<FollowedThread>>{};

  /// The records of the threads each account unfollowed.
  final followedRemovedByUid = <int, Map<int, int>>{};

  /// Accounts whose followed threads can not be kept ([followedThreads] reads null).
  final followedUnavailable = <int>{};

  /// The saved images by address, in their order.
  final customImageList = <String, CustomImageSyncEntry>{};

  /// The records of the saved images deleted.
  Map<String, int> customImagesRemovedAt = {};

  /// The device clock (milliseconds) the pinned forums and the watch are taken in at.
  int Function() clock = () => DateTime.now().millisecondsSinceEpoch;

  /// Every write, in order (`saveVisit 3`, `deleteVisit 3`, `savePhrases`, `saveBlocks`), for the tests.
  final writes = <String>[];

  @override
  Future<List<SyncVisit>> visits(int uid) async => (visitsByUid[uid] ?? const {}).values.toList();

  @override
  Future<void> saveVisit(int uid, SyncVisit visit) async {
    final old = (visitsByUid[uid] ??= {})[visit.tid];
    visitsByUid[uid]![visit.tid] = old == null
        ? SyncVisit(
            tid: visit.tid,
            title: visit.title,
            fid: visit.fid,
            forumName: visit.forumName,
            updated: visit.updated,
          )
        : SyncVisit(
            tid: visit.tid,
            title: visit.title,
            fid: visit.fid,
            forumName: visit.forumName,
            updated: visit.updated,
            progressUpdated: old.progressUpdated,
            page: old.page,
            pid: old.pid,
            floor: old.floor,
            seenReplies: old.seenReplies,
          );
    writes.add('saveVisit ${visit.tid}');
  }

  @override
  Future<void> saveProgress(int uid, SyncVisit visit) async {
    final old = visitsByUid[uid]?[visit.tid];
    if (old == null) {
      return;
    }
    visitsByUid[uid]![visit.tid] = SyncVisit(
      tid: old.tid,
      title: old.title,
      fid: old.fid,
      forumName: old.forumName,
      updated: old.updated,
      progressUpdated: visit.progressUpdated,
      page: visit.page,
      pid: visit.pid,
      floor: visit.floor,
      seenReplies: visit.seenReplies,
    );
    writes.add('saveProgress ${visit.tid}');
  }

  @override
  Future<void> deleteVisit(int uid, int tid) async {
    visitsByUid[uid]?.remove(tid);
    writes.add('deleteVisit $tid');
  }

  @override
  Future<List<String>> phrases() async => List.of(phraseList);

  @override
  Future<void> savePhrases(List<String> phrases) async {
    phraseList = List.of(phrases);
    writes.add('savePhrases');
  }

  @override
  Future<int?> phrasesUpdated() async => phrasesUpdatedAt;

  @override
  Future<void> savePhrasesUpdated(int updated) async => phrasesUpdatedAt = updated;

  @override
  Future<List<SyncBlock>> blocks(int uid) async => List.of(blocksByUid[uid] ?? const []);

  @override
  Future<void> saveBlocks(int uid, List<SyncBlock> blocks) async {
    blocksByUid[uid] = List.of(blocks);
    writes.add('saveBlocks');
  }

  @override
  Future<ThreadFilters> threadFilters(int uid) async => filtersByUid[uid] ?? const ThreadFilters.empty();

  @override
  Future<void> applyThreadFilters(
    int uid, {
    required List<BlockedKeyword> keywords,
    required List<BlockedForum> forums,
  }) async {
    final merged = (filtersByUid[uid] ?? const ThreadFilters.empty()).mergedWith(keywords: keywords, forums: forums);
    if (merged != null) {
      filtersByUid[uid] = merged;
      writes.add('applyThreadFilters');
    }
  }

  @override
  Future<List<FastRateTemplateModel>> rateTemplates() async => List.of(templateList);

  @override
  Future<void> saveRateTemplates(List<FastRateTemplateModel> templates) async {
    templateList = List.of(templates);
    writes.add('saveRateTemplates');
  }

  @override
  Future<int?> rateTemplatesUpdated() async => templatesUpdatedAt;

  @override
  Future<void> saveRateTemplatesUpdated(int updated) async => templatesUpdatedAt = updated;

  @override
  Future<Map<String, Object>> settingsValues() async => Map.of(settingsMap);

  @override
  Future<void> applySettingsValues(Map<String, dynamic> values) async {
    final next = syncedSettingsApplied(settingsMap, values);
    if (!mapEquals(next, settingsMap)) {
      settingsMap = next;
      writes.add('applySettings');
    }
  }

  @override
  Future<int?> settingsUpdated() async => settingsUpdatedAt;

  @override
  Future<void> saveSettingsUpdated(int updated) async => settingsUpdatedAt = updated;

  @override
  Future<List<LocalDraft>?> drafts(int uid) async {
    if (draftsUnreadable.contains(uid)) {
      return null;
    }
    if (draftsSetAside.remove(uid)) {
      draftsByUid.remove(uid);
      draftsSeenByUid.remove(uid);
    }
    final drafts = (draftsByUid[uid] ?? const {}).values.toList();
    afterDraftsRead?.call(uid);
    return drafts;
  }

  @override
  Future<void> applyDrafts(int uid, {required List<LocalDraft> save, required List<LocalDraftKey> delete}) async {
    final drafts = draftsByUid[uid] ??= {};
    for (final key in delete) {
      drafts.remove(key.value);
      writes.add('deleteDraft ${key.value}');
    }
    for (final draft in save) {
      drafts[draft.key.value] = draft;
      writes.add('saveDraft ${draft.key.value}');
    }
  }

  @override
  Future<Set<String>?> draftsSeen(int uid) async => draftsSeenByUid[uid];

  @override
  Future<void> saveDraftsSeen(int uid, Set<String> keys) async => draftsSeenByUid[uid] = Set.of(keys);

  @override
  Future<List<FloorBookmark>?> bookmarks(int uid) async => (bookmarksByUid[uid] ?? const {}).values.toList();

  @override
  Future<void> applyBookmarks(int uid, List<FloorBookmark> save) async {
    final items = bookmarksByUid[uid] ??= {};
    for (final bookmark in save) {
      if ((items[bookmark.key]?.updated ?? -1) < bookmark.updated) {
        items[bookmark.key] = bookmark;
        writes.add('saveBookmark ${bookmark.key}');
      }
    }
  }

  @override
  Future<Map<String, Map<String, dynamic>>> pinnedForums(int uid) async =>
      frequentForumsSyncItems(pinnedByUid[uid] ?? const FrequentForumsOfAccount());

  @override
  Future<void> applyPinnedForums(int uid, Map<String, Map<String, dynamic>> items) async {
    final next = frequentForumsWithSynced(pinnedByUid[uid] ?? const FrequentForumsOfAccount(), items, now: clock());
    if (next != null) {
      pinnedByUid[uid] = next;
      writes.add('applyPinnedForums');
    }
  }

  @override
  Future<ForumWatchConfig?> forumWatch(int uid) async =>
      watchUnavailable.contains(uid) ? null : watchByUid[uid] ?? const ForumWatchConfig();

  @override
  Future<void> applyForumWatch(
    int uid, {
    required Map<String, Map<String, dynamic>> forums,
    required Map<String, Map<String, dynamic>> keywords,
    required Map<String, dynamic>? scope,
  }) async {
    final next = forumWatchWithSynced(
      watchByUid[uid] ?? const ForumWatchConfig(),
      forums: forums,
      keywords: keywords,
      scope: scope,
      now: clock(),
    );
    if (next != null) {
      watchByUid[uid] = next;
      writes.add('applyForumWatch');
    }
  }

  @override
  Future<Set<String>?> settingsKnown() async => settingsKnownNames;

  @override
  Future<void> saveSettingsKnown(Set<String> names) async => settingsKnownNames = Set.of(names);

  @override
  Future<List<FastReplyTemplateModel>> replyTemplates() async => List.of(replyTemplateList);

  @override
  Future<void> saveReplyTemplates(List<FastReplyTemplateModel> templates) async {
    replyTemplateList = List.of(templates);
    writes.add('saveReplyTemplates');
  }

  @override
  Future<int?> replyTemplatesUpdated() async => replyTemplatesUpdatedAt;

  @override
  Future<void> saveReplyTemplatesUpdated(int updated) async => replyTemplatesUpdatedAt = updated;

  @override
  Future<({List<ReadLaterSyncEntry> entries, Map<int, int> removed})> readLater(int uid) async => (
    entries: (readLaterByUid[uid] ?? const {}).values.toList(),
    removed: Map<int, int>.of(readLaterRemovedByUid[uid] ?? const {}),
  );

  /// Put thread [entry] aside for account [uid] as the app does (the time in whole seconds, a record of its removal
  /// dropped).
  void addReadLater(int uid, ReadLaterSyncEntry entry) {
    final seconds = entry.addedAt - entry.addedAt % 1000;
    (readLaterByUid[uid] ??= {})[entry.tid] = ReadLaterSyncEntry(
      tid: entry.tid,
      title: entry.title,
      addedAt: seconds,
      author: entry.author,
      forum: entry.forum,
    );
    readLaterRemovedByUid[uid]?.remove(entry.tid);
  }

  /// Take thread [tid] off the read later list of account [uid] at [at], as the app does.
  void removeReadLater(int uid, int tid, int at) {
    if (readLaterByUid[uid]?.remove(tid) != null) {
      readLaterRemovedByUid[uid] = syncRemovalsOf(
        syncRemovalsWith(readLaterRemovedByUid[uid] ?? const {}, tids: {tid: at}, at: at),
      );
    }
  }

  @override
  Future<void> applyReadLater(int uid, Map<String, Map<String, dynamic>> items) async {
    final (:entries, :removed) = await readLater(uid);
    final (:save, :remove) = readLaterSyncChanges(entries, removed, items);
    for (final MapEntry(key: tid, value: at) in remove.entries) {
      removeReadLater(uid, tid, at);
      writes.add('removeReadLater $tid');
    }
    for (final e in save) {
      addReadLater(uid, e);
      writes.add('addReadLater ${e.tid}');
    }
  }

  @override
  Future<({List<FollowedThread> threads, Map<int, int> removed})?> followedThreads(int uid) async =>
      followedUnavailable.contains(uid)
      ? null
      : (
          threads: List<FollowedThread>.of(followedByUid[uid] ?? const []),
          removed: Map<int, int>.of(followedRemovedByUid[uid] ?? const {}),
        );

  @override
  Future<void> applyFollowedThreads(int uid, Map<String, Map<String, dynamic>> items) async {
    final threads = followedByUid[uid] ?? const [];
    final removed = followedRemovedByUid[uid] ?? const {};
    final (:follow, :unfollow) = followedThreadSyncChanges(threads, removed, items);
    if (follow.isEmpty && unfollow.isEmpty) {
      return;
    }
    followedByUid[uid] = followedThreadsWithSynced(threads, follow, unfollow.keys);
    followedRemovedByUid[uid] = syncRemovalsOf(
      syncRemovalsWith(removed, tids: unfollow, back: [for (final t in follow) t.tid], at: clock()),
    );
    writes.add('applyFollowedThreads');
  }

  /// Save the image of [url] named [name] at [at] (milliseconds) as the app does (the time in whole seconds, a record
  /// of its deletion dropped; no name, or the name it has, keeps the name of an image saved before and its time).
  void saveCustomImage(String url, {required int at, String? name}) {
    final was = customImageList[url];
    final renamed = was == null || (name != null && name != was.name);
    customImageList[url] = CustomImageSyncEntry(
      url: url,
      name: renamed ? name ?? '' : was.name,
      updated: at - at % 1000,
      named: renamed ? null : was.named,
    );
    customImagesRemovedAt = syncKeyRemovalsOf(syncKeyRemovalsWith(customImagesRemovedAt, back: [url], at: at));
  }

  /// Delete the image of [url] at [at], as the app does.
  void deleteCustomImage(String url, int at) {
    if (customImageList.remove(url) != null) {
      customImagesRemovedAt = syncKeyRemovalsOf(syncKeyRemovalsWith(customImagesRemovedAt, keys: {url: at}, at: at));
    }
  }

  @override
  Future<({List<CustomImageSyncEntry> entries, Map<String, int> removed})> customImages() async => (
    entries: customImageList.values.toList(),
    removed: Map<String, int>.of(customImagesRemovedAt),
  );

  @override
  Future<void> applyCustomImages(Map<String, Map<String, dynamic>> items) async {
    final (:entries, :removed) = await customImages();
    final (:save, :remove) = customImageSyncChanges(entries, removed, items);
    for (final MapEntry(key: url, value: at) in remove.entries) {
      deleteCustomImage(url, at);
      writes.add('deleteCustomImage $url');
    }
    for (final e in save) {
      customImageList[e.url] = CustomImageSyncEntry(
        url: e.url,
        name: e.name,
        updated: e.updated - e.updated % 1000,
        named: e.named - e.named % 1000,
      );
      customImagesRemovedAt = syncKeyRemovalsOf(syncKeyRemovalsWith(customImagesRemovedAt, back: [e.url], at: clock()));
      writes.add('saveCustomImage ${e.url}');
    }
  }

  @override
  Future<SyncLastSynced?> lastSynced(int uid) async => lastByUid[uid];

  @override
  Future<void> saveLastSynced(int uid, String document, int updated) async =>
      lastByUid[uid] = (document: document, updated: updated);
}
