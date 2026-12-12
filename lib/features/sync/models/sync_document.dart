import 'dart:convert';

import 'package:flutter/foundation.dart';

/// The schema of the documents this version writes.
const syncSchema = 1;

/// Most bytes a document may take: the plugin's limit (`max_bytes` of its `sync` answers, 64 KB), with room for the
/// form encoding.
const syncDocumentMaxBytes = 60000;

/// Most live visit records a document carries: the latest ones, by their time.
const syncVisitsMax = 400;

/// Most records of deleted visits a document carries, the latest first.
const syncVisitTombstonesMax = 400;

/// How long a record of a deletion (a visit removed, a user unblocked) is kept in the document before it is dropped.
const syncTombstoneKeptFor = Duration(days: 180);

/// Most quick phrases (the editor's own limit).
const syncPhrasesMax = 100;

/// Most fast rate templates a document carries.
const syncRateTemplatesMax = 100;

/// Most live local drafts a document carries: the latest ones, by their time.
const syncDraftsMax = 30;

/// Most records of deleted local drafts a document carries, the latest first.
const syncDraftTombstonesMax = 200;

/// Most bytes one draft item may take; a larger one goes without its editor document (`delta`), and stays on its
/// device when that is not enough: the other devices never hold it, and it is kept aside there before what one of
/// them wrote or deleted for its target takes its place (`SyncRepository`).
const int syncDraftMaxBytes = 8 * 1024;

/// Most bytes the drafts of a document take together, so the reading progress keeps the rest of the room.
const int syncDraftsMaxBytes = 16 * 1024;

/// Most live floor bookmarks a document carries: the latest ones, by their time.
const syncBookmarksMax = 100;

/// Most records of removed floor bookmarks a document carries, the latest first.
const syncBookmarkTombstonesMax = 100;

/// Most bytes the floor bookmarks of a document take together (two fifths of it at most): with the drafts, the
/// reading progress keeps a third of the room. A bookmark with a Chinese excerpt and title takes about 400 bytes, 700
/// with a long note: some 35 to 60 of the latest go with the sync, the older ones stay on their device.
const int syncBookmarksMaxBytes = 24 * 1024;

/// Most bytes the pinned forums of a document take, the records of the unpinned ones with them: the 30 a device pins
/// and 30 records take about 4 KB.
const int syncPinnedForumsMaxBytes = 6 * 1024;

/// Most bytes the forums watched for new threads take in a document, the records of the unwatched ones with them
/// (about 2 KB for the 10 a device watches and 30 records).
const int syncWatchForumsMaxBytes = 3 * 1024;

/// Most bytes the alert keywords take in a document, the records of the removed ones with them: 50 keywords of a few
/// characters and 50 records take about 6 KB; of keywords as long as they may be (50 characters), the latest 25 or so
/// go with the sync and the older ones stay on their device.
const int syncWatchKeywordsMaxBytes = 8 * 1024;

/// Most fast reply templates a document carries.
const syncReplyTemplatesMax = 50;

/// Most bytes the fast reply templates take in a document: a device whose templates take more (long texts), or that
/// has more than [syncReplyTemplatesMax], keeps them out of the sync, neither written nor replaced by another device's
/// (a part of them would read as the others deleted on the other devices; another device's list would take away the
/// ones that never reached the forum).
const int syncReplyTemplatesMaxBytes = 6 * 1024;

/// Most threads of the read later list a document carries: the latest put aside.
const syncReadLaterMax = 200;

/// Most bytes the read later list takes in a document, the records of the threads taken off with it: a thread with a
/// Chinese title, its author and forum takes about 160 bytes, so the latest 50 or so go with the sync and the older
/// ones stay on their device.
const int syncReadLaterMaxBytes = 8 * 1024;

/// Most followed threads a document carries: the latest followed.
const syncFollowedThreadsMax = 200;

/// Most bytes the followed threads take in a document, the records of the unfollowed ones with them: a thread with a
/// Chinese title takes about 120 bytes, so the latest 50 or so go with the sync and the older ones stay on their
/// device.
const int syncFollowedThreadsMaxBytes = 6 * 1024;

/// Most saved images ("my images") a document carries: the latest saved or renamed.
const syncCustomImagesMax = 100;

/// Most bytes the saved images take in a document, the records of the deleted ones with them: an image hosted on the
/// forum with a short Chinese name takes about 130 bytes, so the 100 of [syncCustomImagesMax] go with the sync when
/// their addresses are usual ones (some 13 KB); of long addresses the latest fit and the older ones stay on their
/// device.
const int syncCustomImagesMaxBytes = 14 * 1024;

/// Room the saved images past `custom_images` leave free in a document ([syncDocumentMaxBytes] less this at most): a
/// version that does not read them, writing a little more, then fits without dropping what it reads (the visits).
const int syncCustomImagesMoreRoom = 2 * 1024;

/// Most bytes of the saved images in `custom_images` itself, the part a version before `custom_images_more` reads (its
/// whole budget then): the latest within it, the others in `custom_images_more`, so such a version finds the section
/// as it would write it and leaves the document as it is.
const int syncCustomImagesFirstMaxBytes = 6 * 1024;

/// What one account keeps on the forum for its devices (plugin 3.4.0, `sync`): a JSON object the plugin stores as it
/// is. This version reads and writes `schema` 1:
///
/// ```json
/// {"schema": 1,
///  "visits":  {"<tid>": {"updated": ms, "title": "…", "fid": 7, "forum": "…",
///                        "progress_updated": ms, "page": 3, "pid": 1, "floor": 27, "seen": 9},
///              "<tid>": {"updated": ms, "deleted": true}},
///  "phrases": {"updated": ms, "items": ["…"]},
///  "blocks":  {"<uid>": {"updated": ms, "username": "…"},
///              "<uid>": {"updated": ms, "deleted": true}},
///  "block_keywords": {"<keyword, lower case>": {"updated": ms, "text": "…"},
///                     "<keyword, lower case>": {"updated": ms, "deleted": true}},
///  "block_forums":   {"<fid>": {"updated": ms, "name": "…"},
///                     "<fid>": {"updated": ms, "deleted": true}},
///  "rate_templates": {"updated": ms, "items": [{"name": "…", "ww": 0, "tsb": 0, "xc": 0, "tr": 0, "fh": 0,
///                                               "jl": 0, "special": 0, "special2": 0}]},
///  "settings": {"updated": ms, "values": {"<settings name>": value}},
///  "drafts":  {"<draft key>": {"updated": ms, "body": "…", "delta": "…", "subject": "…", "fid": "…", "tid": "…",
///                              "replyAction": "…", "hint": "…", "quote": false, "title": "…", "typeId": "…",
///                              "maybeSent": true},
///              "<draft key>": {"updated": ms, "deleted": true}},
///  "bookmarks": {"<tid>:<pid>": {"updated": ms, "tid": 1, "pid": 2, "floor": 27, "page": 2, "note": "…",
///                                "excerpt": "…", "title": "…"},
///                "<tid>:<pid>": {"updated": ms, "deleted": true}},
///  "pinned_forums":  {"<fid>": {"updated": ms, "name": "…", "rank": 1048576},
///                     "<fid>": {"updated": ms, "deleted": true}},
///  "watch_forums":   {"<fid>": {"updated": ms, "name": "…"},
///                     "<fid>": {"updated": ms, "deleted": true}},
///  "watch_keywords": {"<keyword, lower case>": {"updated": ms, "text": "…"},
///                     "<keyword, lower case>": {"updated": ms, "deleted": true}},
///  "watch_scope": {"updated": ms, "custom": false, "latest": true, "forums": [{"fid": 1, "name": "…"}]},
///  "reply_templates": {"updated": ms, "items": [{"name": "…", "data": "…"}]},
///  "read_later": {"<tid>": {"updated": ms, "title": "…", "author": "…", "forum": "…"},
///                 "<tid>": {"updated": ms, "deleted": true}},
///  "follows":    {"<tid>": {"updated": ms, "title": "…"},
///                 "<tid>": {"updated": ms, "deleted": true}},
///  "custom_images": {"<url>": {"updated": ms, "name": "…", "named": ms},
///                    "<url>": {"updated": ms, "deleted": true}},
///  "custom_images_more": {"<url>": …}}
/// ```
///
/// `rate_templates` and `settings` are one item each, like `phrases`: the later `updated` wins, whole (the values of
/// settings the later one does not hold are kept from the other). `settings`
/// holds the reading and display settings of `syncedSettings` by their stored name (a theme index, a text scale, a
/// switch), never one tied to the device. `drafts` holds the local drafts of the account by their key
/// (`reply:<tid>`, `floor:<tid>:<pid>`, `thread:<fid>`, `edit:<pid>`, a backup with `~<stamp>`; never a private
/// message, `pm:<uid>`, which stays on its device): the latest [syncDraftsMax] within [syncDraftsMaxBytes], none over
/// [syncDraftMaxBytes]. `bookmarks` holds the floor bookmarks of the account (`FloorBookmark`): the latest
/// [syncBookmarksMax] within [syncBookmarksMaxBytes]. Each of the four can be left out of
/// the sync on a device (its section is then neither read nor written there). `block_keywords` and `block_forums`
/// (the thread list filters, added after the first release of `schema` 1) go with the block list; a version that does
/// not read them carries them through as unknown sections, and a document without them reads as no filter.
///
/// `pinned_forums`, `watch_forums`, `watch_keywords` and `watch_scope` came later still, the same way (a version that
/// does not read them carries them through), each pair on a switch of its own. `pinned_forums` holds the forums the
/// account pinned to the frequent forums bar (`FrequentForum`): `rank` is where one stands among the others (the lower
/// first, ties by forum id), so a forum moved on one device is one changed item and the order is the same everywhere;
/// the forums visited lately stay on their device. `watch_forums` and `watch_keywords` hold the forums watched for new
/// threads and the alert keywords, `watch_scope` (one item, the later wins whole) where the keywords are looked for
/// (`ForumWatchConfig`, `forum_watch_sync.dart`); what a device's check knows (the newest thread seen per source, the
/// threads announced, when it last ran) is never part of the document. Each of the three lists is held to the caps
/// of a device and to a budget ([syncPinnedForumsMaxBytes], [syncWatchForumsMaxBytes], [syncWatchKeywordsMaxBytes]):
/// together with the scope they take 12 KB when every list is full of usual names, about 18 KB at most.
///
/// `reply_templates`, `read_later` and `follows` came after those, the same way again, each on a switch of its own and
/// each within a budget of its own, so a version that does not read them never has to make room for them by dropping
/// what it reads. `reply_templates` is one item like `rate_templates` (the templates of the reply bar, the later
/// change wins whole), within [syncReplyTemplatesMaxBytes]. `read_later` holds the read later list of the account
/// (`read_later_sync.dart`), `follows` the threads it follows (`followed_thread_sync.dart`; what a device's check of
/// them knows never goes with them): item by item the later wins, a thread taken off leaves the record of when, the
/// latest [syncReadLaterMax] and [syncFollowedThreadsMax] within [syncReadLaterMaxBytes] and
/// [syncFollowedThreadsMaxBytes]. `custom_images` came last, the same way: the saved images of the emoji pickers
/// (`custom_image_sync.dart`) by their address, the address and the name only (never the image), item by item the
/// later wins and a deleted one leaves the record of when, the latest [syncCustomImagesMax] within
/// [syncCustomImagesMaxBytes]; like the reply templates they are the device's, so every account synced on it carries
/// them. The name has a time of its own (`named`, left out when it is `updated`): `updated` is when the image was
/// saved, saved again or renamed, `named` when it was given its name, so an image saved again on one device keeps a
/// name given later on another ([mergeCustomImage]). The latest within [syncCustomImagesFirstMaxBytes] are in
/// `custom_images`, the others in `custom_images_more` ([customImageItems] reads them as one). The settings of
/// `settings` grow the same way: a setting added to it later (`syncedSettingsAddedLater`) takes, on a device that
/// synced settings before, the forum's value where the device has the default.
///
/// Every item carries `updated`, the device clock (milliseconds since the epoch) of its last change; a deletion is an
/// item with `deleted: true` and the time of the deletion, so a thread visit removed or a user unblocked on one device
/// is removed on the others too. Two documents merge item by item ([SyncDocument.merge]): the later `updated` wins,
/// whole item (its unknown fields with it). A visit is two halves: the visit (`updated`: title, forum) and the
/// reading progress (`progress_updated`: page, pid, floor, seen), each taken from the side that wrote it later, so
/// opening a thread on a device that has not read as far does not undo the progress of another. Fields and items
/// this version does not know are kept as they are and written back.
@immutable
final class SyncDocument {
  /// Constructor.
  const SyncDocument(this.raw);

  /// An empty document.
  const SyncDocument.empty() : raw = const {'schema': syncSchema};

  /// The document [text] holds, an empty one for null, blank or damaged text, or a JSON value that is not an object.
  /// A `schema` newer than [syncSchema] is kept as it is ([schema]: the caller leaves such a document alone); an
  /// older or missing one reads as this version's.
  factory SyncDocument.parse(String? text) {
    if (text == null || text.trim().isEmpty) {
      return const SyncDocument.empty();
    }
    try {
      final json = jsonDecode(text);
      if (json is Map<String, dynamic>) {
        final schema = json['schema'];
        return SyncDocument({...json, 'schema': schema is num && schema > syncSchema ? schema.toInt() : syncSchema});
      }
    } on FormatException {
      // Damaged: nothing is read from it.
    }
    return const SyncDocument.empty();
  }

  /// Merge [local] with [remote]: the later `updated` wins per item, whole item; ties keep the forum's item ([remote]:
  /// nothing to send back then). Fields neither side knows are kept, the forum's over this device's; sections this
  /// version does not read are taken from the forum when it has them, from this device otherwise.
  factory SyncDocument.merge(SyncDocument local, SyncDocument remote) {
    final result = <String, dynamic>{...local.raw, ...remote.raw, 'schema': syncSchema};
    for (final section in itemSections) {
      final images = section == 'custom_images';
      final mine = images ? local.customImageItems() : local.items(section);
      final theirs = images ? remote.customImageItems() : remote.items(section);
      if (images) {
        // One section in the merge; the caps share them out again.
        result.remove('custom_images_more');
      }
      if (mine.isEmpty && theirs.isEmpty) {
        continue;
      }
      final merged = <String, Map<String, dynamic>>{};
      for (final key in {...theirs.keys, ...mine.keys}) {
        final a = mine[key];
        final b = theirs[key];
        merged[key] = switch ((a, b)) {
          (final a?, null) => a,
          (null, final b?) => b,
          (final a?, final b?) => switch (section) {
            'visits' => mergeVisit(a, b),
            'custom_images' => mergeCustomImage(a, b),
            _ => updatedOf(a) > updatedOf(b) ? a : b,
          },
          _ => const {},
        };
      }
      result[section] = merged;
    }
    for (final section in singleSections) {
      final a = local.single(section);
      final b = remote.single(section);
      final winner = switch ((a, b)) {
        (final a?, null) => a,
        (null, final b?) => b,
        (final a?, final b?) when section == 'settings' => mergeSettings(a, b),
        (final a?, final b?) => updatedOf(a) > updatedOf(b) ? a : b,
        _ => null,
      };
      if (winner != null) {
        result[section] = winner;
      }
    }
    return SyncDocument(result);
  }

  /// The document as read, `schema` included.
  final Map<String, dynamic> raw;

  /// The `schema` of the document ([syncSchema] for this version's).
  int get schema => switch (raw['schema']) {
    final num n => n.toInt(),
    _ => syncSchema,
  };

  /// Whether the document was written by a newer app version than this one reads: it is left alone.
  bool get newerThanKnown => schema > syncSchema;

  /// The item sections this version reads: a map of items keyed by the id of what they describe.
  static const itemSections = [
    'visits',
    'blocks',
    'block_keywords',
    'block_forums',
    'drafts',
    'bookmarks',
    'pinned_forums',
    'watch_forums',
    'watch_keywords',
    'read_later',
    'follows',
    'custom_images',
  ];

  /// The sections this version reads as one item each.
  static const singleSections = ['phrases', 'rate_templates', 'settings', 'watch_scope', 'reply_templates'];

  /// The items of section [name] (one of [itemSections]) by key, empty when the section is missing or not an object.
  /// Items that are not objects are left out.
  Map<String, Map<String, dynamic>> items(String name) {
    final section = raw[name];
    if (section is! Map) {
      return const {};
    }
    return {
      for (final MapEntry(:key, :value) in section.entries)
        if (key is String && value is Map<String, dynamic>) key: value,
    };
  }

  /// The saved images of `custom_images` and `custom_images_more` together, by address; an address in both reads as
  /// the merge of the two ([mergeCustomImage]).
  Map<String, Map<String, dynamic>> customImageItems() {
    final first = items('custom_images');
    final more = items('custom_images_more');
    if (more.isEmpty) {
      return first;
    }
    return {
      ...more,
      for (final MapEntry(:key, :value) in first.entries)
        key: switch (more[key]) {
          final other? => mergeCustomImage(value, other),
          null => value,
        },
    };
  }

  /// The one item of section [name] (one of [singleSections]), null when missing or not an object.
  Map<String, dynamic>? single(String name) {
    final section = raw[name];
    return section is Map<String, dynamic> ? section : null;
  }

  /// The document as the text sent to the forum (keys in a fixed order, so equal documents give equal text).
  String encode() => jsonEncode(_sorted(raw));

  /// The bytes [encode] takes.
  int get encodedLength => utf8.encode(encode()).length;

  /// Whether [other] holds the same content.
  bool sameAs(SyncDocument other) => encode() == other.encode();

  /// This document with section [name] replaced by [items] (removed when empty: a device without any is the same as
  /// a forum without the section).
  SyncDocument withItems(String name, Map<String, Map<String, dynamic>> items) {
    final next = {...raw};
    if (items.isEmpty) {
      next.remove(name);
    } else {
      next[name] = items;
    }
    return SyncDocument(next);
  }

  /// This document with the single section [name] replaced by [item] (removed when null).
  SyncDocument withSingle(String name, Map<String, dynamic>? item) {
    final next = {...raw};
    if (item == null) {
      next.remove(name);
    } else {
      next[name] = item;
    }
    return SyncDocument(next);
  }

  /// The `updated` of [item] (milliseconds), 0 when missing or not a number.
  static int updatedOf(Map<String, dynamic> item) => switch (item['updated']) {
    final num n => n.toInt(),
    _ => 0,
  };

  /// The `progress_updated` of a visit [item] (milliseconds), 0 when missing or not a number.
  static int progressUpdatedOf(Map<String, dynamic> item) => switch (item['progress_updated']) {
    final num n => n.toInt(),
    _ => 0,
  };

  /// The fields of a visit item that belong to its reading progress.
  static const progressFields = ['progress_updated', 'page', 'pid', 'floor', 'seen'];

  /// Whether a visit [item] carries a reading progress.
  static bool hasProgress(Map<String, dynamic> item) =>
      item['page'] != null || item['pid'] != null || item['floor'] != null;

  /// Merge two visit items [a] (this device's) and [b] (the forum's) of the same thread: the visit (`updated`) and
  /// the progress (`progress_updated`) each from the side that wrote it later, ties to [b]. A deletion wins when it is
  /// later than both times of the live item, else the live item wins (visited again after the deletion).
  static Map<String, dynamic> mergeVisit(Map<String, dynamic> a, Map<String, dynamic> b) {
    if (isDeleted(a) || isDeleted(b)) {
      if (isDeleted(a) && isDeleted(b)) {
        return updatedOf(a) > updatedOf(b) ? a : b;
      }
      final (stone, live) = isDeleted(a) ? (a, b) : (b, a);
      final liveAt = updatedOf(live) > progressUpdatedOf(live) ? updatedOf(live) : progressUpdatedOf(live);
      final stoneAt = updatedOf(stone);
      // Ties to the forum's item.
      return stoneAt > liveAt || (stoneAt == liveAt && identical(stone, b)) ? stone : live;
    }
    final visit = updatedOf(a) > updatedOf(b) ? a : b;
    // The same progress time on both (0: a progress kept before it was timed, or none): the side that has a
    // progress, the forum's when both have.
    final progress = switch (progressUpdatedOf(a).compareTo(progressUpdatedOf(b))) {
      > 0 => a,
      < 0 => b,
      _ => hasProgress(b) || !hasProgress(a) ? b : a,
    };
    if (identical(visit, progress)) {
      return visit;
    }
    return {
      for (final MapEntry(:key, :value) in visit.entries)
        if (!progressFields.contains(key)) key: value,
      for (final field in progressFields)
        if (progress.containsKey(field)) field: progress[field],
    };
  }

  /// When the name of a saved image [item] was given (milliseconds): its `named`, else (none, or a version before
  /// it) its `updated`; never after `updated`.
  static int namedOf(Map<String, dynamic> item) {
    final updated = updatedOf(item);
    return switch (item['named']) {
      final num n when n.toInt() < updated => n.toInt(),
      _ => updated,
    };
  }

  /// Merge two saved image items [a] (this device's) and [b] (the forum's) of the same address: the item that is
  /// later by `updated`, ties to [b] (a deletion wins when it is later than the image was last saved or renamed),
  /// with the name of the one named later ([namedOf], ties to the item taken), so an image saved again does not take
  /// back the name given since on another device.
  static Map<String, dynamic> mergeCustomImage(Map<String, dynamic> a, Map<String, dynamic> b) {
    final (item, other) = updatedOf(a) > updatedOf(b) ? (a, b) : (b, a);
    if (isDeleted(item) || isDeleted(other) || namedOf(other) <= namedOf(item)) {
      return item;
    }
    final named = namedOf(other);
    return {
      for (final MapEntry(:key, :value) in item.entries)
        if (key != 'named') key: value,
      'name': other['name'] is String ? other['name'] : '',
      if (named != updatedOf(item)) 'named': named,
    };
  }

  /// Merge two `settings` items [a] (this device's) and [b] (the forum's): the later one wins, ties to [b], and the
  /// values of settings it does not hold (a setting the app version that wrote it does not carry) are taken from the
  /// other, so a device of an older version does not drop the settings of a newer one.
  static Map<String, dynamic> mergeSettings(Map<String, dynamic> a, Map<String, dynamic> b) {
    final (winner, loser) = updatedOf(a) > updatedOf(b) ? (a, b) : (b, a);
    Map<String, dynamic> valuesOf(Map<String, dynamic> item) =>
        item['values'] is Map<String, dynamic> ? item['values'] as Map<String, dynamic> : const {};
    final values = {...valuesOf(loser), ...valuesOf(winner)};
    return values.length == valuesOf(winner).length ? winner : {...winner, 'values': values};
  }

  /// Whether [item] records a deletion.
  static bool isDeleted(Map<String, dynamic> item) => item['deleted'] == true || item['deleted'] == 1;

  /// A record of a deletion at [at].
  static Map<String, dynamic> tombstone(int at) => {'updated': at, 'deleted': true};

  @override
  bool operator ==(Object other) => other is SyncDocument && other.sameAs(this);

  @override
  int get hashCode => encode().hashCode;

  @override
  String toString() => 'SyncDocument(${encode()})';
}

/// [value] with the keys of every object sorted, so the text of equal documents is equal.
Object? _sorted(Object? value) => switch (value) {
  final Map<dynamic, dynamic> map => {
    for (final e in map.entries.toList()..sort((a, b) => '${a.key}'.compareTo('${b.key}')))
      '${e.key}': _sorted(e.value),
  },
  final List<dynamic> list => list.map(_sorted).toList(),
  _ => value,
};
