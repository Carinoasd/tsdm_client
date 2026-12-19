/// What the poster wall shows of a wall's answer, ported from the plugin's own page (`static/app.js` of bgmindex
/// 1.4.0): one poster per subject, the titles per language, the year label, the tag groups, the filters with their
/// counts, the orders, the seasons of a work and its music.
///
/// Pure functions and plain classes, so that every rule is tested without a widget. The texts shown come from the
/// caller (the i18n files); the Chinese here are values of Bangumi and the plugin that are compared, never shown.
library;

import 'dart:isolate';

import 'package:collection/collection.dart';
import 'package:flutter/foundation.dart' show visibleForTesting;
import 'package:tsdm_client/constants/url.dart';
import 'package:tsdm_client/features/bgmindex/models/bgmindex.dart';
import 'package:tsdm_client/i18n/strings.g.dart';
import 'package:tsdm_client/utils/chinese_display/chinese_converter.dart';
import 'package:tsdm_client/utils/chinese_display/chinese_display.dart';
import 'package:tsdm_client/utils/local_filter.dart';

/// Bangumi's meta tags that are no filter: the format, the region and the rating (app.js `TAG_SKIP`).
const Set<String> bgmIndexTagSkip = {
  'TV',
  'WEB',
  'OVA',
  'OAD',
  '剧场版',
  '动态漫画',
  '其他',
  'R18',
  '日本',
  '中国',
  '欧美',
  '美国',
  '韩国',
  '法国',
  '英国',
  '俄罗斯',
  '苏联',
  '中国香港',
  '中国台湾',
  '捷克',
  '马来西亚',
  '泰国',
  '加拿大',
  '德国',
  '意大利',
  '西班牙',
};

/// The tags telling where a work comes from (app.js `TAG_SOURCE`, the 来源 filter).
const Set<String> bgmIndexTagSource = {'原创', '漫画改', '小说改', '游戏改', '影视改'};

/// The tags telling whom a work is for (app.js `TAG_AUD`, the 受众 filter).
const Set<String> bgmIndexTagAudience = {'BL', 'GL', '子供向', '女性向', '少女向', '少年向', '青年向'};

/// The relations of a music album in the order the plugin's page lists them (app.js `musicStrip`); any other relation
/// comes after them.
const List<String> bgmIndexMusicOrder = ['片头曲', '片尾曲', '插入歌', '主题歌', '原声集', '角色歌', '三次元'];

/// How long after its first air date a work without an end date is still shown as airing (app.js `years`).
const Duration bgmIndexAiringFor = Duration(days: 200);

/// The text [s] as the plugin's search compares it (app.js `norm`): lower case, without blanks, punctuation and
/// symbols, so that `Bocchi the Rock!` is found by `bocchitherock`.
String bgmIndexNorm(String s) => s.toLowerCase().replaceAll(_normRe, '');

final _normRe = RegExp(r'[\s\p{P}\p{S}]+', unicode: true);

/// The title of subject [s] in the app's language [locale], before the user's 简繁 conversion (app.js `name`): the
/// Simplified name first for zh-CN, the Taiwan name first for zh-TW, the English then the romanized name for English;
/// the original name when there is nothing else. The web page converts the other script with OpenCC; the app does it
/// for every forum text with its own setting afterwards (`displayText`).
String bgmIndexTitle(BgmIndexSubject s, AppLocale locale) {
  final candidates = switch (locale) {
    AppLocale.zhCn => [s.cn, s.tw, s.ja],
    AppLocale.zhTw => [s.tw, s.cn, s.ja],
    AppLocale.en => [s.en, s.romaji, s.ja],
  };
  return candidates.firstWhere((e) => e.isNotEmpty, orElse: () => s.cn);
}

/// The other names of subject [s] under its title in [locale] (app.js `altNames`): the original, the English one (the
/// Chinese one in English), the romanized one, each once and none equal to the title.
List<String> bgmIndexAltNames(BgmIndexSubject s, AppLocale locale) {
  final seen = {bgmIndexTitle(s, locale)};
  return [
    for (final n in [s.ja, if (locale == AppLocale.en) s.cn else s.en, s.romaji])
      if (n.isNotEmpty && seen.add(n)) n,
  ];
}

/// The year of a date `YYYY-MM-DD` [d], empty when none.
String bgmIndexYear(String d) => d.length >= 4 ? d.substring(0, 4) : d;

/// The years under a poster (app.js `years`): one year for a film or a work aired within one year; `start - end`
/// otherwise; a work with no end date that started less than [bgmIndexAiringFor] before [now] is `start - [present]`.
/// Empty without a first air date.
String bgmIndexYearLabel(BgmIndexSubject s, {required DateTime now, required String present}) {
  final a = bgmIndexYear(s.date);
  final b = bgmIndexYear(s.dateEnd);
  if (a.isEmpty) {
    return '';
  }
  final movie = s.kind == BgmIndexKind.movie;
  if (movie || b.isEmpty || a == b) {
    // Date.parse of `YYYY-MM-DD` is midnight UTC; a date it cannot read is no reason to say "present".
    final start = DateTime.tryParse(s.date.length >= 10 ? '${s.date.substring(0, 10)}T00:00:00Z' : '');
    if (b.isEmpty && !movie && start != null && now.toUtc().difference(start) < bgmIndexAiringFor) {
      return '$a - $present';
    }
    return a;
  }
  return '$a - $b';
}

/// The tags of a subject split as the plugin's filters use them (app.js `tagsOf`).
final class BgmIndexTags {
  /// Constructor.
  const BgmIndexTags({this.genres = const [], this.source = '', this.audience = ''});

  /// The 题材 tags, in Bangumi's order.
  final List<String> genres;

  /// The first 来源 tag, empty when none.
  final String source;

  /// The first 受众 tag, empty when none.
  final String audience;

  /// Every tag a work page shows: the genres, then the source and the audience.
  List<String> get all => [...genres, if (source.isNotEmpty) source, if (audience.isNotEmpty) audience];
}

/// The tag groups of [tags] (a subject's `gn`): the format and region tags dropped, the first source and the first
/// audience tag taken, every other tag a genre.
BgmIndexTags bgmIndexTagsOf(List<String> tags) {
  final genres = <String>[];
  var source = '';
  var audience = '';
  for (final tag in tags) {
    if (bgmIndexTagSkip.contains(tag)) {
      continue;
    }
    if (bgmIndexTagSource.contains(tag)) {
      if (source.isEmpty) source = tag;
    } else if (bgmIndexTagAudience.contains(tag)) {
      if (audience.isEmpty) audience = tag;
    } else {
      genres.add(tag);
    }
  }
  return BgmIndexTags(genres: genres, source: source, audience: audience);
}

/// The orders of the wall (app.js's sort select).
enum BgmIndexSort {
  /// The latest reply of its threads first (the default).
  recent,

  /// The latest first air date first.
  air,

  /// By title.
  name,

  /// The best score first.
  score,

  /// The most threads first.
  count,
}

/// The filters of the wall (app.js `state`). Every field is a filter in effect; their empty values filter nothing.
final class BgmIndexFilter {
  /// Constructor.
  const BgmIndexFilter({
    this.type = 0,
    this.kind,
    this.year = '',
    this.source = '',
    this.audience = '',
    this.genres = const [],
    this.query = '',
  });

  /// The thread type, 0 for all.
  final int type;

  /// The kind, null for all.
  final BgmIndexKind? kind;

  /// The year of the first air date, empty for all.
  final String year;

  /// The source tag, empty for all.
  final String source;

  /// The audience tag, empty for all.
  final String audience;

  /// The genres a work must all have.
  final List<String> genres;

  /// The search as typed.
  final String query;

  /// Whether no filter but the search and the thread type is set: the unsorted threads can show only then.
  bool get onlyThreadFilters => kind == null && year.isEmpty && source.isEmpty && audience.isEmpty && genres.isEmpty;

  /// Whether nothing filters.
  bool get isEmpty => type == 0 && onlyThreadFilters && query.trim().isEmpty;

  /// A copy with the fields given changed; [kind] is cleared with [clearKind].
  BgmIndexFilter copyWith({
    int? type,
    BgmIndexKind? kind,
    bool clearKind = false,
    String? year,
    String? source,
    String? audience,
    List<String>? genres,
    String? query,
  }) => BgmIndexFilter(
    type: type ?? this.type,
    kind: clearKind ? null : kind ?? this.kind,
    year: year ?? this.year,
    source: source ?? this.source,
    audience: audience ?? this.audience,
    genres: genres ?? this.genres,
    query: query ?? this.query,
  );

  /// The filter with tag [tag] of a work page added (app.js's tag chips of the dialog): its source or audience filter
  /// when it is one, else one more genre.
  BgmIndexFilter withTag(String tag) {
    if (bgmIndexTagSource.contains(tag)) {
      return copyWith(source: tag);
    }
    if (bgmIndexTagAudience.contains(tag)) {
      return copyWith(audience: tag);
    }
    return genres.contains(tag) ? this : copyWith(genres: [...genres, tag]);
  }
}

/// A filter left out when counting the options of that filter ([BgmIndexWallIndex.facets]).
enum BgmIndexFacet {
  /// The thread type.
  type,

  /// The kind.
  kind,

  /// The year.
  year,

  /// The source.
  source,

  /// The audience.
  audience,
}

/// A poster of the wall: a subject with the threads shown for it, or the card of the unsorted threads.
final class BgmIndexCard {
  /// Constructor.
  const BgmIndexCard({required this.subject, required this.threads, required this.lastPost});

  /// The subject; null for the unsorted card.
  final BgmIndexSubject? subject;

  /// Its threads the filters let through.
  final List<BgmIndexThread> threads;

  /// The latest reply of [threads].
  final int lastPost;

  /// Whether it is the card of the unsorted threads.
  bool get unsorted => subject == null;
}

/// The options of each filter, each with the number of works it would show with every other filter applied (app.js
/// `facets`): the counts follow the search and the other filters.
final class BgmIndexFacets {
  /// Constructor.
  const BgmIndexFacets({
    required this.types,
    required this.typeAll,
    required this.kinds,
    required this.kindAll,
    required this.years,
    required this.sources,
    required this.audiences,
    required this.genres,
  });

  /// Works by thread type (a work counts once for each type of its threads).
  final Map<int, int> types;

  /// Works of any thread type.
  final int typeAll;

  /// Works by kind.
  final Map<BgmIndexKind, int> kinds;

  /// Works of any kind.
  final int kindAll;

  /// Works by year of their first air date.
  final Map<String, int> years;

  /// Works by source tag.
  final Map<String, int> sources;

  /// Works by audience tag.
  final Map<String, int> audiences;

  /// Works by genre, among the works every filter lets through.
  final Map<String, int> genres;
}

/// A wall prepared for filtering (app.js `prepare`): the threads of each subject, the unsorted threads, and what the
/// search compares, computed once per answer.
final class BgmIndexWallIndex {
  /// Index [wall].
  BgmIndexWallIndex(this.wall) {
    for (final t in wall.threads) {
      _keys[t.tid] = bgmIndexNorm(t.subject);
      if (t.sids.isEmpty) {
        unsorted.add(t);
        continue;
      }
      for (final sid in t.sids) {
        (_bySid[sid] ??= []).add(t);
      }
    }
    // JavaScript walks an object's integer keys in ascending order: the order of equal posters in every sort.
    subjects = wall.subjects.values.sorted((a, b) => a.id.compareTo(b.id));
  }

  /// The wall.
  final BgmIndexWall wall;

  /// The subjects by ascending id.
  late final List<BgmIndexSubject> subjects;

  /// The threads linked to no subject (only an editor gets them).
  final List<BgmIndexThread> unsorted = [];

  final Map<int, List<BgmIndexThread>> _bySid = {};
  final Map<int, String> _keys = {};
  final Map<int, BgmIndexTags> _tags = {};
  final Map<int, String> _hay = {};

  /// The titles shown as the search compares them ([bgmIndexNorm]), by subject, for the titles of [_titlesKey]:
  /// normalizing every title again at each key of a search that matches few works froze the wall.
  final Map<int, String> _titles = {};
  Object? _titlesKey;

  /// What the search compares with Traditional characters as their Simplified ones ([foldRunsForSearch]): the names
  /// of a subject ([_hay], each name folded by itself), its title shown ([_titles]) and the thread titles ([_keys]).
  /// Made at the first search that looks at them and not with the index, which may be built on another isolate:
  /// the dictionary lives on the UI isolate only.
  final Map<int, String> _foldedHay = {};
  final Map<int, String> _foldedTitles = {};
  final Map<int, String> _foldedKeys = {};

  /// Whether the folded texts were made with the dictionary: made without it (the first letters typed before it was
  /// read), they are made again once it is there, or a name in the other script would stay out of reach.
  bool _foldedWithDictionary = false;

  /// The search folded last, so that the works of one search fold it once.
  String? _query;
  String _foldedQuery = '';

  /// The title of [s] as the search compares it. Kept while [titleKey] (what [titleOf] depends on) stays the same; a
  /// null [titleKey] keeps nothing.
  String _normTitle(BgmIndexSubject s, String Function(BgmIndexSubject) titleOf, Object? titleKey) {
    if (titleKey == null) {
      return bgmIndexNorm(titleOf(s));
    }
    if (titleKey != _titlesKey) {
      _titles.clear();
      _foldedTitles.clear();
      _titlesKey = titleKey;
    }
    return _titles[s.id] ??= bgmIndexNorm(titleOf(s));
  }

  /// The search [q] (as [bgmIndexNorm] makes it) with Traditional characters as their Simplified ones.
  ///
  /// The plugin's page compares the texts as they are written, so a work Bangumi names in Simplified Chinese only
  /// (no Taiwan name) was not found by a member who types Traditional, and the other way round. Both sides are
  /// folded here as the app's other searches do (the lists kept on the device, the quick open box); the comparison
  /// as written is still made first, so that whatever the plugin's page finds is found.
  String _fold(String q) {
    final ready = ChineseDisplay.instance.isReady(ChineseDisplayMode.simplified);
    if (ready != _foldedWithDictionary) {
      _foldedHay.clear();
      _foldedTitles.clear();
      _foldedKeys.clear();
      _query = null;
      _foldedWithDictionary = ready;
    }
    if (q != _query) {
      _query = q;
      _foldedQuery = foldRunsForSearch(q);
    }
    return _foldedQuery;
  }

  /// Whether a name of [s] or its title shown holds the search: [q] as written, or [folded].
  bool _subjectHolds(
    BgmIndexSubject s,
    String Function(BgmIndexSubject) titleOf,
    Object? titleKey,
    String q,
    String folded,
  ) {
    final hay = _hay[s.id] ??= bgmIndexNorm([s.ja, s.cn, s.tw, s.hk, s.en, s.romaji].join('|'));
    if (hay.contains(q)) {
      return true;
    }
    final title = _normTitle(s, titleOf, titleKey);
    if (title.contains(q)) {
      return true;
    }
    // Each name by itself: a Japanese name beside a Chinese one must not keep the Chinese one from being folded.
    final foldedHay = _foldedHay[s.id] ??= [
      for (final name in [s.ja, s.cn, s.tw, s.hk, s.en, s.romaji]) foldRunsForSearch(bgmIndexNorm(name)),
    ].join();
    if (foldedHay.contains(folded)) {
      return true;
    }
    final foldedTitle = titleKey == null ? foldRunsForSearch(title) : _foldedTitles[s.id] ??= foldRunsForSearch(title);
    return foldedTitle.contains(folded);
  }

  /// Whether the title of thread [t] holds the search: [q] as written, or [folded].
  bool _threadHolds(BgmIndexThread t, String q, String folded) {
    final key = _keys[t.tid] ?? '';
    return key.contains(q) || (_foldedKeys[t.tid] ??= foldRunsForSearch(key)).contains(folded);
  }

  /// The threads of subject [sid], as the plugin ordered them.
  List<BgmIndexThread> threadsOf(int sid) => _bySid[sid] ?? const [];

  /// The tag groups of [s].
  BgmIndexTags tagsOf(BgmIndexSubject s) => _tags[s.id] ??= bgmIndexTagsOf(s.tags);

  /// The latest reply of [threads], 0 for none.
  static int lastPostOf(Iterable<BgmIndexThread> threads) => threads.fold(0, (m, t) => t.lastPost > m ? t.lastPost : m);

  bool _typeShows(BgmIndexThread t, BgmIndexFilter f) => f.type == 0 || t.typeId == f.type;

  /// The threads of [s] that [f] shows, ignoring the filter [skip]; null when [f] hides the work (app.js `pass`).
  /// [titleOf] gives the title shown, which the search looks at too; [titleKey] is what it depends on (the language
  /// and the script), so that each title is normalized once per key. [query] is the search as [bgmIndexNorm] makes it.
  List<BgmIndexThread>? pass(
    BgmIndexSubject s,
    BgmIndexFilter f, {
    required String Function(BgmIndexSubject) titleOf,
    Object? titleKey,
    BgmIndexFacet? skip,
    String? query,
  }) {
    final all = threadsOf(s.id);
    if (all.isEmpty) {
      return null;
    }
    final ts = skip == BgmIndexFacet.type ? all : all.where((t) => _typeShows(t, f)).toList();
    if (ts.isEmpty) {
      return null;
    }
    if (skip != BgmIndexFacet.kind && f.kind != null && s.kind != f.kind) {
      return null;
    }
    if (skip != BgmIndexFacet.year && f.year.isNotEmpty && bgmIndexYear(s.date) != f.year) {
      return null;
    }
    final tg = tagsOf(s);
    if (skip != BgmIndexFacet.source && f.source.isNotEmpty && tg.source != f.source) {
      return null;
    }
    if (skip != BgmIndexFacet.audience && f.audience.isNotEmpty && tg.audience != f.audience) {
      return null;
    }
    // The genres are counted among the works every filter lets through, so they are never skipped.
    if (f.genres.isNotEmpty && !f.genres.every(tg.genres.contains)) {
      return null;
    }
    final q = query ?? bgmIndexNorm(f.query);
    if (q.isNotEmpty) {
      final folded = _fold(q);
      if (!_subjectHolds(s, titleOf, titleKey, q, folded) && !ts.any((t) => _threadHolds(t, q, folded))) {
        return null;
      }
    }
    return ts;
  }

  /// The unsorted threads [f] shows (app.js `unsortedVisible`): none while a filter of the works is set, else those of
  /// the thread type whose title holds the search.
  List<BgmIndexThread> unsortedShown(BgmIndexFilter f) {
    if (!f.onlyThreadFilters) {
      return const [];
    }
    final q = bgmIndexNorm(f.query);
    final folded = q.isEmpty ? '' : _fold(q);
    return [
      for (final t in unsorted)
        if (_typeShows(t, f) && (q.isEmpty || _threadHolds(t, q, folded))) t,
    ];
  }

  /// The count of each option of each filter with [f] (app.js `facets`); [titleKey] as [pass].
  BgmIndexFacets facets(BgmIndexFilter f, {required String Function(BgmIndexSubject) titleOf, Object? titleKey}) {
    final q = bgmIndexNorm(f.query);
    final types = <int, int>{};
    final kinds = <BgmIndexKind, int>{};
    final years = <String, int>{};
    final sources = <String, int>{};
    final audiences = <String, int>{};
    final genres = <String, int>{};
    var typeAll = 0;
    var kindAll = 0;
    void add<K>(Map<K, int> m, K k) => m[k] = (m[k] ?? 0) + 1;
    for (final s in subjects) {
      if (pass(s, f, titleOf: titleOf, titleKey: titleKey, skip: BgmIndexFacet.type, query: q) case final ts?) {
        typeAll++;
        for (final type in {for (final t in ts) t.typeId}) {
          add(types, type);
        }
      }
      if (pass(s, f, titleOf: titleOf, titleKey: titleKey, skip: BgmIndexFacet.kind, query: q) != null) {
        add(kinds, s.kind);
        kindAll++;
      }
      if (s.date.isNotEmpty &&
          pass(s, f, titleOf: titleOf, titleKey: titleKey, skip: BgmIndexFacet.year, query: q) != null) {
        add(years, bgmIndexYear(s.date));
      }
      final tg = tagsOf(s);
      if (tg.source.isNotEmpty &&
          pass(s, f, titleOf: titleOf, titleKey: titleKey, skip: BgmIndexFacet.source, query: q) != null) {
        add(sources, tg.source);
      }
      if (tg.audience.isNotEmpty &&
          pass(s, f, titleOf: titleOf, titleKey: titleKey, skip: BgmIndexFacet.audience, query: q) != null) {
        add(audiences, tg.audience);
      }
      if (pass(s, f, titleOf: titleOf, titleKey: titleKey, query: q) != null) {
        for (final g in tg.genres) {
          add(genres, g);
        }
      }
    }
    return BgmIndexFacets(
      types: types,
      typeAll: typeAll,
      kinds: kinds,
      kindAll: kindAll,
      years: years,
      sources: sources,
      audiences: audiences,
      genres: genres,
    );
  }

  /// The posters [f] shows in the order [sort] (app.js `cards`), the unsorted card last when it has threads. [nameKey]
  /// gives what the order by name compares (see [bgmIndexNameKey]); [titleKey] as [pass].
  List<BgmIndexCard> cards(
    BgmIndexFilter f,
    BgmIndexSort sort, {
    required String Function(BgmIndexSubject) titleOf,
    required String Function(BgmIndexSubject) nameKey,
    Object? titleKey,
  }) {
    final q = bgmIndexNorm(f.query);
    final list = <BgmIndexCard>[
      for (final s in subjects)
        if (pass(s, f, titleOf: titleOf, titleKey: titleKey, query: q) case final ts?)
          BgmIndexCard(subject: s, threads: ts, lastPost: lastPostOf(ts)),
    ];
    final names = sort == BgmIndexSort.name ? {for (final c in list) c.subject!.id: nameKey(c.subject!)} : null;
    // A stable sort, as JavaScript's: equal posters stay by id.
    mergeSort<BgmIndexCard>(
      list,
      compare: switch (sort) {
        BgmIndexSort.recent => (a, b) => b.lastPost.compareTo(a.lastPost),
        BgmIndexSort.air => (a, b) => b.subject!.date.compareTo(a.subject!.date),
        BgmIndexSort.name => (a, b) => names![a.subject!.id]!.compareTo(names[b.subject!.id]!),
        BgmIndexSort.score => (a, b) => b.subject!.score.compareTo(a.subject!.score),
        BgmIndexSort.count => (a, b) {
          final n = b.threads.length.compareTo(a.threads.length);
          return n != 0 ? n : b.lastPost.compareTo(a.lastPost);
        },
      },
    );
    final un = unsortedShown(f);
    if (un.isNotEmpty) {
      list.add(BgmIndexCard(subject: null, threads: un, lastPost: lastPostOf(un)));
    }
    return list;
  }

  /// The members of the series of [s] a work page offers (app.js `seasonPicker`): the subjects of its series known to
  /// the wall, without the "other" kind (music videos, adverts) unless it is [s] or has threads. Fewer than two means
  /// there is nothing to choose.
  List<BgmIndexSubject> seasonsOf(BgmIndexSubject s) => [
    for (final id in wall.series[s.seriesId] ?? [s.id])
      if (wall.subjects[id] case final m?)
        if (id == s.id || threadsOf(id).isNotEmpty || m.kind != BgmIndexKind.other) m,
  ];

  /// The music albums of subject [sid] in the order of [bgmIndexMusicOrder] (app.js `musicStrip`); none without a
  /// music index ([BgmIndexWall.musicUrl] empty).
  List<BgmIndexMusic> musicOf(int sid) {
    final items = wall.music?[sid];
    if (items == null || items.isEmpty || wall.musicUrl.isEmpty) {
      return const [];
    }
    int rank(BgmIndexMusic m) {
      final i = bgmIndexMusicOrder.indexOf(m.relation);
      return i < 0 ? bgmIndexMusicOrder.length : i;
    }

    final sorted = [...items];
    mergeSort<BgmIndexMusic>(sorted, compare: (a, b) => rank(a).compareTo(rank(b)));
    return sorted;
  }
}

/// From how many threads a wall is indexed on another isolate ([bgmIndexIndexOf]): normalizing every thread title
/// for the search takes a few hundred milliseconds on a phone for the walls of a big forum (5000 threads), which
/// froze the page at every load.
const int bgmIndexIsolateThreads = 1000;

/// The walls indexed on another isolate so far, for the tests.
@visibleForTesting
int bgmIndexIndexesBuiltInIsolate = 0;

/// [wall] indexed ([BgmIndexWallIndex]): on another isolate from [bgmIndexIsolateThreads] threads, the index (plain
/// maps and lists) coming back without a copy.
Future<BgmIndexWallIndex> bgmIndexIndexOf(BgmIndexWall wall) async {
  if (wall.threads.length < bgmIndexIsolateThreads) {
    return BgmIndexWallIndex(wall);
  }
  bgmIndexIndexesBuiltInIsolate++;
  return Isolate.run(() => BgmIndexWallIndex(wall));
}

/// Whether the member whose wall says [info] may edit the index of forum [fid] (app.js `canEdit`).
bool bgmIndexEditsForum(BgmIndexForumInfo? info, int fid) => info?.edit?.fids.contains(fid) ?? false;

/// The query of an edit page opened from a wall whose answer says [info] (app.js `editUrl`): the forum of the thread
/// [threadFid] when it is about one, else the wall's forum [wallFid] when the member edits it, else none (the editor
/// then covers every forum the member edits, as for a wall of a forum above the indexed ones).
Map<String, String> bgmIndexEditQuery(BgmIndexForumInfo? info, {int? threadFid, int? wallFid}) {
  final fid = threadFid ?? (wallFid != null && bgmIndexEditsForum(info, wallFid) ? wallFid : null);
  return {'fid': ?fid?.toString()};
}

/// What the order by name compares for [s] in [locale] (app.js `name` order).
///
/// English: the letter of app.js `azKey` first, then the English, romanized or original name in lower case (app.js
/// `sortName`). That letter is the first one of the English name when it starts with a letter or a digit, else of the
/// romanized one; a digit, any other character (a Japanese-only name) or none at all is `#`, which goes before the
/// letters. So a work known only by its Japanese name comes first, not after Z, and an English name starting with a
/// mark is placed by its romanized one.
///
/// Chinese: the title. The web page groups Chinese titles by their pinyin initial with the browser's collation, which
/// Dart lacks; the app compares the titles as they are.
String bgmIndexNameKey(BgmIndexSubject s, AppLocale locale) => switch (locale) {
  AppLocale.en =>
    '${_azBucketEn(s)}${[s.en, s.romaji, s.ja].firstWhere((e) => e.isNotEmpty, orElse: () => '').toLowerCase()}',
  _ => bgmIndexTitle(s, locale).toLowerCase(),
};

final _letterOrDigit = RegExp('^[a-z0-9]', caseSensitive: false);
final _letter = RegExp('[a-z]', caseSensitive: false);

/// The group of [s] in the English order by name (app.js `azKey` for `en`): its upper-case initial, or `0` where app.js
/// says `#` (app.js compares `#` as `0`, before every letter).
String _azBucketEn(BgmIndexSubject s) {
  final text = _letterOrDigit.hasMatch(s.en) ? s.en : (s.romaji.isNotEmpty ? s.romaji : s.en);
  final trimmed = text.trim();
  final c = trimmed.isEmpty ? '' : String.fromCharCode(trimmed.runes.first);
  return _letter.hasMatch(c) ? c.toUpperCase() : '0';
}

/// The absolute url of a page of the music index [musicUrl] (relative to the forum, as the plugin sends it) with
/// [fragment] (`r=<rsid>` for an album, `w=<sid>` for every album of a work); empty without [musicUrl].
String bgmIndexMusicLink(String musicUrl, String fragment) {
  if (musicUrl.isEmpty) {
    return '';
  }
  final page = Uri.parse('$baseUrl/').resolve(musicUrl);
  return page.replace(fragment: fragment).toString();
}

/// The page of subject [sid] on Bangumi.
String bgmIndexBangumiUrl(int sid) => 'https://bgm.tv/subject/$sid';

/// The summary of a subject to show in [locale] from its summaries by language [summary] (`cn`, `tw`, `en`), and
/// whether it is another language's (app.js `summary`, which then adds a note): zh-CN takes the Taiwan text when
/// there is no Simplified one, zh-TW and English take the Simplified one. The app converts the script afterwards.
({String text, bool fallback}) bgmIndexSummaryOf(Map<String, String> summary, AppLocale locale) {
  final cn = summary['cn'] ?? '';
  final tw = summary['tw'] ?? '';
  final en = summary['en'] ?? '';
  return switch (locale) {
    AppLocale.zhCn => cn.isNotEmpty ? (text: cn, fallback: false) : (text: tw, fallback: tw.isNotEmpty),
    AppLocale.zhTw => tw.isNotEmpty ? (text: tw, fallback: false) : (text: cn, fallback: cn.isNotEmpty),
    AppLocale.en => en.isNotEmpty ? (text: en, fallback: false) : (text: cn, fallback: cn.isNotEmpty),
  };
}

/// The day of [seconds] since the epoch in local time, `YYYY-MM-DD` (app.js `fmtDate`).
String bgmIndexDate(int seconds) {
  final d = DateTime.fromMillisecondsSinceEpoch(seconds * 1000);
  String two(int n) => n.toString().padLeft(2, '0');
  return '${d.year}-${two(d.month)}-${two(d.day)}';
}

/// The thread types of [threads] with their counts, in ascending order of id as the plugin's page lists them (app.js
/// `threadList`).
Map<int, int> bgmIndexTypeCounts(Iterable<BgmIndexThread> threads) {
  final counts = <int, int>{};
  for (final t in threads) {
    counts[t.typeId] = (counts[t.typeId] ?? 0) + 1;
  }
  return Map.fromEntries(counts.entries.sorted((a, b) => a.key.compareTo(b.key)));
}

/// [threads] newest first by the date they were posted (app.js `threadList`), of thread type [type] only unless it is
/// null (type 0 is the threads without a type).
List<BgmIndexThread> bgmIndexThreadsNewestFirst(Iterable<BgmIndexThread> threads, {int? type}) {
  final list = [
    for (final t in threads)
      if (type == null || t.typeId == type) t,
  ];
  mergeSort<BgmIndexThread>(list, compare: (a, b) => b.dateline.compareTo(a.dateline));
  return list;
}
