/// What the music wall shows of a wall's answer, ported from the plugin's own page (`static/music.js` of bgmmusic
/// 1.7.0): the releases with their threads, roles and sources, the same-name singles shown as one card, the names per
/// language, the filters with their counts, the three views and four orders, and what the pages of a release, an
/// artist and a work list.
///
/// Pure functions and plain classes, so that every rule is tested without a widget (and replayed against the plugin's
/// script, see `test/regression/test_1654_bgmmusic_logic_cards_test.dart`). The texts shown come from the caller (the
/// i18n files); the Chinese here are values of Bangumi and the plugin that are compared, never shown.
library;

import 'dart:isolate';
import 'dart:math' as math;

import 'package:collection/collection.dart';
import 'package:flutter/foundation.dart' show visibleForTesting;
import 'package:tsdm_client/features/bgmindex/utils/wall_logic.dart';
import 'package:tsdm_client/features/bgmmusic/models/bgmmusic.dart';
import 'package:tsdm_client/i18n/strings.g.dart';
import 'package:tsdm_client/utils/chinese_display/chinese_converter.dart';
import 'package:tsdm_client/utils/chinese_display/chinese_display.dart';
import 'package:tsdm_client/utils/local_filter.dart';

/// The views of the wall (music.js `state.view`: `rel`, `art`, `work`).
enum BgmMusicView {
  /// One card per release (the default).
  release,

  /// One card per artist of the releases shown.
  artist,

  /// One card per work the releases shown were made for.
  work,
}

/// The orders of the wall (music.js's sort select).
enum BgmMusicSort {
  /// The latest reply of its threads first (the default).
  recent,

  /// The latest release date first.
  date,

  /// By name.
  name,

  /// The most threads first, then the latest reply.
  count,
}

/// What a release is to a work, or by its own tags, in the order the plugin lists them (music.js `ROLE_ORDER`). The
/// names are the keys of `bgmMusic.labels.roles`.
enum BgmMusicRole {
  /// An opening theme.
  op,

  /// An ending theme.
  ed,

  /// An insert song.
  insert,

  /// A theme song.
  theme,

  /// A soundtrack.
  ost,

  /// A character song.
  character,

  /// An image song.
  image,

  /// A drama CD.
  drama,

  /// A concert, or music of a real-world subject.
  live,

  /// An album.
  album,

  /// A single.
  single,
}

/// What kind of work music was made for, and so where a release comes from (music.js `fam` and `srcs`). The names are
/// the keys of `bgmMusic.labels.families`, in the order the plugin's filter lists them.
enum BgmMusicFamily {
  /// An anime.
  anime,

  /// A game.
  game,

  /// A television drama.
  drama,

  /// A film (and any other real-world work).
  movie,

  /// A concert.
  live,

  /// No work at all: a release of the artist's own. Never the family of a work.
  none,
}

/// The role Bangumi's relation [relation] of a release to a work means (music.js `ROLE_OF_REL`), null for any other.
BgmMusicRole? bgmMusicRoleOfRelation(String relation) => _roleOfRelation[relation];

const _roleOfRelation = <String, BgmMusicRole>{
  '片头曲': BgmMusicRole.op,
  '片尾曲': BgmMusicRole.ed,
  '插入歌': BgmMusicRole.insert,
  '原声集': BgmMusicRole.ost,
  '主题歌': BgmMusicRole.theme,
  '角色歌': BgmMusicRole.character,
  '印象曲': BgmMusicRole.image,
  '广播剧': BgmMusicRole.drama,
  '三次元': BgmMusicRole.live,
  '演出': BgmMusicRole.live,
};

/// The role Bangumi's tag [tag] of a release means (music.js `ROLE_OF_TAG`), null for any other.
BgmMusicRole? bgmMusicRoleOfTag(String tag) => _roleOfTag[tag];

const _roleOfTag = <String, BgmMusicRole>{
  'OP': BgmMusicRole.op,
  'ED': BgmMusicRole.ed,
  'IN': BgmMusicRole.insert,
  'OST': BgmMusicRole.ost,
  '原声': BgmMusicRole.ost,
  '插入歌': BgmMusicRole.insert,
  '角色歌': BgmMusicRole.character,
  'Album': BgmMusicRole.album,
  'Single': BgmMusicRole.single,
  'EP': BgmMusicRole.single,
};

final _dramaPlatform = RegExp('日剧|电视剧|剧集|欧美剧|韩剧|国产剧');
final _livePlatform = RegExp('演出|演唱会');

/// The family of work [w] (music.js `prepare`): an anime or a game by Bangumi's subject type, else by its platform in
/// Bangumi's words: a drama, a concert, and a film for everything else.
BgmMusicFamily bgmMusicFamilyOf(BgmMusicWork w) => switch (w.type) {
  2 => BgmMusicFamily.anime,
  4 => BgmMusicFamily.game,
  _ when _dramaPlatform.hasMatch(w.platform) => BgmMusicFamily.drama,
  _ when _livePlatform.hasMatch(w.platform) => BgmMusicFamily.live,
  _ => BgmMusicFamily.movie,
};

/// The text [s] as the plugin's search compares it (music.js `norm`, the same as the anime index's): lower case,
/// without blanks, punctuation and symbols.
///
/// The same result as `bgmIndexNorm`, without its regular expression for the texts made only of characters whose
/// fate is known here: the expression (Unicode classes) costs about a microsecond a character, which for the names and
/// titles of a 5000-thread wall is a few hundred milliseconds, a first search that freezes the page.
String bgmMusicNorm(String s) {
  if (s.isEmpty) {
    return s;
  }
  final lower = s.toLowerCase();
  StringBuffer? out;
  var kept = 0;
  for (var i = 0; i < lower.length; i++) {
    final c = lower.codeUnitAt(i);
    final bool keep;
    if (c < 0x80) {
      // Of ASCII, letters and digits stay; every other printable character is punctuation or a symbol, and the
      // blanks go; the remaining control characters are neither.
      keep = (c >= 0x61 && c <= 0x7a) || (c >= 0x30 && c <= 0x39) || c < 0x09 || (c > 0x0d && c < 0x20) || c == 0x7f;
    } else if ((c >= 0x4e00 && c <= 0x9fff) ||
        (c >= 0x3400 && c <= 0x4dbf) ||
        (c >= 0x3041 && c <= 0x3096) ||
        (c >= 0x30a1 && c <= 0x30fa) ||
        c == 0x30fc) {
      // Chinese characters and kana (with the long vowel mark) are letters.
      keep = true;
    } else if ((c >= 0x3000 && c <= 0x3003) || (c >= 0x3008 && c <= 0x3011) || (c >= 0x3014 && c <= 0x301b)) {
      // The ideographic blank, comma and full stop, and the CJK brackets of thread titles.
      keep = false;
    } else {
      // Anything else is left to the expression that knows every character.
      return bgmIndexNorm(s);
    }
    if (keep) {
      if (out != null) {
        out.writeCharCode(c);
      } else {
        kept = i + 1;
      }
    } else {
      out ??= StringBuffer(lower.substring(0, kept));
    }
  }
  return out?.toString() ?? lower;
}

/// The year of a date `YYYY-MM-DD` [d], empty when none (music.js `year`).
String bgmMusicYear(String d) => bgmIndexYear(d);

// ------------------------------------------------------------------ names

/// The name of release [r] in the app's language [locale], before the member's 简繁 conversion (music.js `relName`):
/// the Chinese name for a Chinese reader when there is one, else the original. The web page converts the Chinese name
/// to the reader's script with OpenCC; the app does it for every forum text with its own setting afterwards
/// (`displayText`), as on the pages of the anime index (`bgmIndexTitle`).
String bgmMusicReleaseName(BgmMusicRelease r, AppLocale locale) {
  if (locale != AppLocale.en && r.cn.isNotEmpty) {
    return r.cn;
  }
  // The plugin shows nothing for a release without an original name; its Chinese one is better than no name.
  return r.ja.isNotEmpty ? r.ja : r.cn;
}

/// The other names of release [r] under its name in [locale] (music.js `releaseView`): the original when the Chinese
/// one is shown, the Chinese one for an English reader.
List<String> bgmMusicReleaseAltNames(BgmMusicRelease r, AppLocale locale) {
  final seen = {bgmMusicReleaseName(r, locale)};
  return [
    for (final n in [r.ja, if (locale == AppLocale.en) r.cn])
      if (n.isNotEmpty && seen.add(n)) n,
  ];
}

/// The name of work [w] in [locale], before the member's 简繁 conversion (music.js `workName`): the Simplified name
/// first for zh-CN, the Taiwan name first for zh-TW, the English then the romanized name for English; the original
/// name when there is nothing else. Where the web page converts the other script's name with OpenCC, the app takes
/// that name as it is and its display setting converts it, as [bgmIndexTitle].
String bgmMusicWorkName(BgmMusicWork w, AppLocale locale) {
  final candidates = switch (locale) {
    AppLocale.zhCn => [w.cn, w.tw, w.ja],
    AppLocale.zhTw => [w.tw, w.cn, w.ja],
    AppLocale.en => [w.en, w.romaji, w.ja],
  };
  return candidates.firstWhere((e) => e.isNotEmpty, orElse: () => w.cn);
}

/// The other names of work [w] under its name in [locale] (music.js `workView`): the original and the Simplified
/// one, each once and neither equal to the name.
List<String> bgmMusicWorkAltNames(BgmMusicWork w, AppLocale locale) {
  final seen = {bgmMusicWorkName(w, locale)};
  return [
    for (final n in [w.ja, w.cn])
      if (n.isNotEmpty && seen.add(n)) n,
  ];
}

/// The name of artist [a] (music.js `artName`): artists keep their own name (usually Japanese or Latin) in every
/// language; the Chinese one only when there is no other.
String bgmMusicArtistName(BgmMusicArtist a) => a.name.isNotEmpty ? a.name : a.cn;

/// The Chinese name of artist [a] shown beside the name for a Chinese reader (music.js `artAlt`), empty for an English
/// reader, when there is none or when it is the name shown already (the plugin's page repeats it for an artist who has
/// only a Chinese name).
String bgmMusicArtistAlt(BgmMusicArtist a, AppLocale locale) =>
    locale == AppLocale.en || a.cn == bgmMusicArtistName(a) ? '' : a.cn;

/// The ASCII blanks, punctuation and symbols in the order the browser's collation gives them (the same for every
/// language): all of them before the digits.
const _nameMarks = ' _-,;:!?.\'"()[]{}@*/\\&#%`^+<=>|~\$';

/// The lower-case Latin letters with a mark of Latin-1 and Latin Extended A and B, each followed by its letter
/// without the mark (Unicode's canonical decomposition, which Dart does not have).
const _latinMarked =
    'àaáaâaãaäaåaçcèeéeêeëeìiíiîiïiñnòoóoôoõoöoùuúuûuüuýyÿyāaăaąaćcĉcċcčcďdēeĕeėeęeěe'
    'ĝgğgġgģgĥhĩiīiĭiįiĵjķkĺlļlľlńnņnňnōoŏoőoŕrŗrřrśsŝsşsšsţtťtũuūuŭuůuűuųuŵwŷyźzżzžz'
    'ơoưuǎaǐiǒoǔuǖuǘuǚuǜuǟaǡaǧgǩkǫoǭoǰjǵgǹnǻaȁaȃaȅeȇeȉiȋiȍoȏoȑrȓrȕuȗușsțtȟhȧaȩeȫoȭoȯo'
    'ȱoȳy';

/// The base letters of [_latinMarked], and the letters the collation reads as other letters without Unicode
/// decomposing them.
final Map<int, String> _latinBase = {
  for (var i = 0; i < _latinMarked.length; i += 2) _latinMarked.codeUnitAt(i): _latinMarked[i + 1],
  0xdf: 'ss',
  0xe6: 'ae',
  0xf8: 'o',
  0x111: 'd',
  0x142: 'l',
  0x153: 'oe',
};

/// Blanks, punctuation and symbols outside ASCII; only asked about the characters no quicker test knows.
final _nameMark = RegExp(r'[\p{P}\p{S}\p{Z}]', unicode: true);

/// What the order by name compares for the name [name] of a card: two names are in the order of their keys' code
/// units.
///
/// The web page compares the names with the browser's collation (`Intl.Collator`, pinyin for a Chinese reader), which
/// Dart lacks. The key follows it where that is cheap: case does not count, blanks, punctuation and symbols come
/// before the digits (the ASCII ones in the browser's order), the digits before the letters, a Latin letter with a
/// mark is its letter (`Élan` among the E), full-width Latin letters and digits are the plain ones. What it does not
/// follow: every other script comes after the Latin letters by code unit (kana, then Chinese characters, by character
/// and not by pronunciation), where the browser has the Chinese names first, by pinyin, for a Chinese reader; names
/// that differ only by case or by a mark count as equal (the browser has the lower case and the unmarked first), and
/// the cards' tie-breaker decides.
String bgmMusicNameKey(String name) {
  final lower = name.toLowerCase();
  final out = StringBuffer();
  for (var i = 0; i < lower.length; i++) {
    var c = lower.codeUnitAt(i);
    if (c >= 0xff01 && c <= 0xff5e) {
      // Full-width ASCII, already in lower case.
      c -= 0xfee0;
    } else if (c == 0x3000) {
      c = 0x20;
    }
    if (c < 0x80) {
      final mark = (c >= 0x30 && c <= 0x39) || (c >= 0x61 && c <= 0x7a)
          ? -1
          : _nameMarks.indexOf(String.fromCharCode(c));
      // The marks take the code units below the digits, in the collation's order; a control character is nothing.
      if (mark >= 0) {
        out.writeCharCode(mark + 1);
      } else if (c >= 0x30) {
        out.writeCharCode(c);
      }
    } else if (c >= 0x300 && c <= 0x36f) {
      // A combining mark (a name sent decomposed, or the dot `İ` leaves behind in lower case) does not count.
    } else if (c < 0x250) {
      final base = _latinBase[c];
      if (base != null) {
        out.write(base);
      } else if (_nameMark.hasMatch(String.fromCharCode(c))) {
        out
          ..writeCharCode(0x2f)
          ..writeCharCode(c);
      } else {
        out.writeCharCode(c);
      }
    } else if ((c >= 0x3041 && c <= 0x3096) || (c >= 0x30a1 && c <= 0x30fa) || (c >= 0x3400 && c <= 0x9fff)) {
      // Kana and Chinese characters, the bulk of the names: letters, no need to ask.
      out.writeCharCode(c);
    } else if (_nameMark.hasMatch(String.fromCharCode(c))) {
      // A mark outside ASCII: after the ASCII ones (the browser mixes them in), still before the digits.
      out
        ..writeCharCode(0x2f)
        ..writeCharCode(c);
    } else {
      out.writeCharCode(c);
    }
  }
  return out.toString();
}

// ------------------------------------------------------------------ the prepared wall

/// A release of a prepared wall ([BgmMusicIndex]): the release with what music.js `prepare` derives for it.
final class BgmMusicEntry {
  BgmMusicEntry._(this.release);

  /// The release as the plugin sent it.
  final BgmMusicRelease release;

  /// Its threads, as the plugin ordered them (latest reply first); for the main release of a same-name group, the
  /// threads of its other versions follow, each once.
  final List<BgmMusicThread> threads = [];

  /// The media of [threads].
  final Set<BgmMusicMedia> media = {};

  /// What it is, by its tags and by its relation to each work; a real-world subject (type 6) is always
  /// [BgmMusicRole.live].
  final Set<BgmMusicRole> roles = {};

  /// Where it comes from: the family of each of its works; [BgmMusicFamily.none] for music (type 3) made for no work,
  /// [BgmMusicFamily.live] for a real-world subject made for none.
  final Set<BgmMusicFamily> sources = {};

  /// Its artists that the wall knows, in the plugin's order.
  List<int> artists = const [];

  /// Its links to the works the wall knows.
  List<BgmMusicWorkLink> works = const [];

  /// The albums and soundtracks of the wall that hold this song.
  List<int> within = const [];

  /// The latest reply of [threads], 0 without one.
  int lastPost = 0;

  /// For the main release of a group of same-name singles of one artist: every release of the group, itself first;
  /// empty for any other release.
  List<int> versions = const [];

  /// For another version of such a group: the main release, whose card stands for it; 0 otherwise. A hidden release
  /// has no card of its own but still has its page (with its own [threads]).
  int hiddenBy = 0;

  /// The release's id.
  int get id => release.id;

  /// Whether the card of another release stands for this one.
  bool get hidden => hiddenBy != 0;

  /// [roles] in the plugin's order (music.js `ROLE_ORDER`), for the tags of the release's page.
  List<BgmMusicRole> get rolesInOrder => roles.sorted((a, b) => a.index.compareTo(b.index));

  /// The first of [roles] in the plugin's order, for the tag on its card (music.js `roleTag`); null without a role.
  BgmMusicRole? get firstRole => roles.isEmpty ? null : roles.reduce((a, b) => a.index <= b.index ? a : b);
}

/// The filters of the wall (music.js `state`). Every field is a filter in effect; their empty values filter nothing.
final class BgmMusicFilter {
  /// Constructor.
  const BgmMusicFilter({
    this.media,
    this.kind,
    this.role,
    this.source,
    this.type = 0,
    this.year = '',
    this.query = '',
  });

  /// What the threads offer, null for all.
  final BgmMusicMedia? media;

  /// The kind of release, null (or [BgmMusicKind.none]) for all.
  final BgmMusicKind? kind;

  /// The role, null for all.
  final BgmMusicRole? role;

  /// The source, null for all.
  final BgmMusicFamily? source;

  /// The thread type, 0 for all.
  final int type;

  /// The year of the release date, empty for all.
  final String year;

  /// The search as typed.
  final String query;

  /// Whether none of the filters that hide the unsorted threads is set (music.js `cards`: the role, the source and
  /// the year; the kind is not one of them).
  bool get showsUnsorted => role == null && source == null && year.isEmpty;

  /// Whether nothing filters.
  bool get isEmpty =>
      media == null &&
      (kind == null || kind == BgmMusicKind.none) &&
      showsUnsorted &&
      type == 0 &&
      query.trim().isEmpty;

  /// A copy with the fields given changed; a filter that null means "all" for is cleared with its `clear` flag.
  BgmMusicFilter copyWith({
    BgmMusicMedia? media,
    bool clearMedia = false,
    BgmMusicKind? kind,
    bool clearKind = false,
    BgmMusicRole? role,
    bool clearRole = false,
    BgmMusicFamily? source,
    bool clearSource = false,
    int? type,
    String? year,
    String? query,
  }) => BgmMusicFilter(
    media: clearMedia ? null : media ?? this.media,
    kind: clearKind ? null : kind ?? this.kind,
    role: clearRole ? null : role ?? this.role,
    source: clearSource ? null : source ?? this.source,
    type: type ?? this.type,
    year: year ?? this.year,
    query: query ?? this.query,
  );
}

/// A filter left out when counting the options of that filter ([BgmMusicIndex.facets], music.js `relPass`'s `skip`).
enum BgmMusicFacet {
  /// The media.
  media,

  /// The kind.
  kind,

  /// The role.
  role,

  /// The source.
  source,

  /// The thread type.
  type,

  /// The year.
  year,
}

/// The options of each filter, each with the number of releases it would show with every other filter applied
/// (music.js `facets`): the counts follow the search and the other filters, whatever the view.
final class BgmMusicFacets {
  /// Constructor.
  const BgmMusicFacets({
    required this.media,
    required this.mediaAll,
    required this.kinds,
    required this.roles,
    required this.sources,
    required this.types,
    required this.typeAll,
    required this.years,
  });

  /// Releases by media (a release counts once for each media of its threads).
  final Map<BgmMusicMedia, int> media;

  /// Releases of any media.
  final int mediaAll;

  /// Releases by kind; those of no known kind are not counted.
  final Map<BgmMusicKind, int> kinds;

  /// Releases by role (a release counts once for each of its roles).
  final Map<BgmMusicRole, int> roles;

  /// Releases by source (once for each of its sources).
  final Map<BgmMusicFamily, int> sources;

  /// Releases by thread type (once for each type of its threads).
  final Map<int, int> types;

  /// Releases of any thread type.
  final int typeAll;

  /// Releases by year of their release date.
  final Map<String, int> years;

  /// [years]' keys, the latest first, as the plugin's select lists them.
  List<String> get yearsLatestFirst => years.keys.sorted((a, b) => b.compareTo(a));
}

/// A card of the wall: a release, an artist or a work with the threads counted for it, or the card of the unsorted
/// threads (music.js `cards`).
final class BgmMusicCard {
  /// Constructor.
  const BgmMusicCard({
    required this.count,
    required this.lastPost,
    this.release,
    this.artist,
    this.work,
    this.releaseCount = 0,
    this.date = '',
    this.name = '',
    this.threads = const [],
  });

  /// The release of a card of the releases view.
  final BgmMusicEntry? release;

  /// The artist of a card of the artists view.
  final BgmMusicArtist? artist;

  /// The work of a card of the works view.
  final BgmMusicWork? work;

  /// The number on the card: the threads the filters let through. For an artist or a work, the sum over its releases
  /// shown (a thread of two of them counts twice, as on the web page).
  final int count;

  /// For an artist or a work: its releases shown.
  final int releaseCount;

  /// The latest reply of the threads counted.
  final int lastPost;

  /// What the order by date compares: the release's date; an artist's latest release shown; a work's own date, or
  /// its latest release shown when it has none.
  final String date;

  /// The name shown, in the language asked, before the member's 简繁 conversion. Empty for the unsorted card.
  final String name;

  /// For a release, its threads the filters let through; for the unsorted card, the unsorted threads shown. Empty for
  /// an artist or a work (their pages list them).
  final List<BgmMusicThread> threads;

  /// Whether it is the card of the unsorted threads.
  bool get unsorted => release == null && artist == null && work == null;

  /// The id of what the card shows, 0 for the unsorted card.
  int get id => release?.id ?? artist?.id ?? work?.id ?? 0;
}

/// A search as it is compared: `raw` as the plugin's page compares it ([bgmMusicNorm]), `folded` with Traditional
/// characters as their Simplified ones too, run by run between kana ([foldRunsForSearch]).
typedef BgmMusicQuery = ({String raw, String folded});

/// What the search [typed] compares. On the UI isolate only: the dictionary lives there.
BgmMusicQuery bgmMusicQueryOf(String typed) {
  final raw = bgmMusicNorm(typed);
  return (raw: raw, folded: foldRunsForSearch(raw));
}

/// A wall prepared for showing (music.js `prepare`): the threads, roles and sources of each release, the family of
/// each work, the releases of each artist and work, the same-name singles grouped, and the unsorted threads; computed
/// once per answer ([bgmMusicIndexOf]).
///
/// What the search compares is made in two steps: the plain form ([bgmMusicNorm]) of every name and thread title with
/// the index, which is the costly part and may run on another isolate; their Simplified/Traditional folding at the
/// first search that looks at them, and kept, because the dictionary lives on the UI isolate.
final class BgmMusicIndex {
  /// Index [wall].
  BgmMusicIndex(this.wall) {
    // JavaScript walks an object's integer keys in ascending order: the order of equal cards in every sort, and of
    // every list made by walking the releases.
    releases = [
      for (final r in wall.releases.values.sorted((a, b) => a.id.compareTo(b.id))) BgmMusicEntry._(r),
    ];
    for (final e in releases) {
      _byId[e.id] = e;
    }
    for (final a in wall.artists.values) {
      _artistKeys[a.id] = [bgmMusicNorm(a.name), bgmMusicNorm(a.cn)];
    }
    for (final w in wall.works.values) {
      _families[w.id] = bgmMusicFamilyOf(w);
      _workKeys[w.id] = [bgmMusicNorm(w.ja), bgmMusicNorm(w.cn), bgmMusicNorm(w.tw), bgmMusicNorm(w.en)];
    }
    for (final t in wall.threads) {
      _keys[t.tid] = bgmMusicNorm(t.subject);
      if (t.sids.isEmpty) {
        unsorted.add(t);
        continue;
      }
      // Each release once: the plugin never links a thread twice to a release, and a thread listed twice under a
      // release would be counted twice.
      for (final sid in t.sids.toSet()) {
        final e = _byId[sid];
        if (e == null) {
          continue;
        }
        e.threads.add(t);
        e.media.add(t.media);
      }
    }
    for (final e in releases) {
      final r = e.release;
      _releaseKeys[e.id] = [bgmMusicNorm(r.ja), bgmMusicNorm(r.cn)];
      e.lastPost = lastPostOf(e.threads);
      for (final tag in r.tags) {
        if (bgmMusicRoleOfTag(tag) case final role?) {
          e.roles.add(role);
        }
      }
      e.works = [
        for (final link in r.works)
          if (wall.works.containsKey(link.sid)) link,
      ];
      for (final link in e.works) {
        final role = bgmMusicRoleOfRelation(link.relation);
        if (role != null) {
          e.roles.add(role);
        }
        e.sources.add(_families[link.sid]!);
        (_byWork[link.sid] ??= []).add((id: e.id, role: role));
      }
      if (r.type == 6) {
        e.roles.add(BgmMusicRole.live);
        if (e.works.isEmpty) {
          e.sources.add(BgmMusicFamily.live);
        }
      }
      if (e.works.isEmpty && r.type == 3) {
        e.sources.add(BgmMusicFamily.none);
      }
      e.artists = [
        for (final a in r.artists)
          if (wall.artists.containsKey(a)) a,
      ];
      for (final a in e.artists) {
        (_byArtist[a] ??= []).add(e.id);
      }
      e.within = [
        for (final id in r.within)
          if (_byId.containsKey(id)) id,
      ];
    }
    _groupSameNames();
  }

  /// The same song filed twice on Bangumi (a download single and a CD single, say) is one card: the singles with
  /// threads that share a name and a first artist are a group; the one with the most threads (the earliest release
  /// date among equals) stands for the others and takes their threads.
  void _groupSameNames() {
    final groups = <String, List<BgmMusicEntry>>{};
    for (final e in releases) {
      if (e.release.kind != BgmMusicKind.single || e.threads.isEmpty) {
        continue;
      }
      final key = '${_releaseKeys[e.id]![0]}|${e.artists.firstOrNull ?? 0}';
      (groups[key] ??= []).add(e);
    }
    for (final g in groups.values) {
      if (g.length < 2) {
        continue;
      }
      // Stable, as JavaScript's sort: equal versions stay by id.
      mergeSort<BgmMusicEntry>(
        g,
        compare: (a, b) {
          final n = b.threads.length.compareTo(a.threads.length);
          return n != 0 ? n : a.release.date.compareTo(b.release.date);
        },
      );
      final main = g.first..versions = [for (final e in g) e.id];
      final seen = Set<BgmMusicThread>.identity()..addAll(main.threads);
      for (final e in g.skip(1)) {
        e.hiddenBy = main.id;
        for (final t in e.threads) {
          if (seen.add(t)) {
            main.threads.add(t);
          }
        }
        main.media.addAll(e.media);
      }
      main.lastPost = lastPostOf(main.threads);
    }
  }

  /// The wall.
  final BgmMusicWall wall;

  /// The releases by ascending id.
  late final List<BgmMusicEntry> releases;

  /// The threads linked to no release (only an editor gets them).
  final List<BgmMusicThread> unsorted = [];

  final Map<int, BgmMusicEntry> _byId = {};
  final Map<int, BgmMusicFamily> _families = {};
  final Map<int, List<int>> _byArtist = {};
  final Map<int, List<({int id, BgmMusicRole? role})>> _byWork = {};

  /// The thread titles as the plugin's search compares them ([bgmMusicNorm]), by thread id.
  final Map<int, String> _keys = {};

  /// The names the search looks at, each as the plugin's search compares it: a release's two names, an artist's two,
  /// a work's four (not the romanized one). Made with the index, on its isolate: they are the costly part.
  final Map<int, List<String>> _releaseKeys = {};
  final Map<int, List<String>> _artistKeys = {};
  final Map<int, List<String>> _workKeys = {};

  /// [_keys] folded ([foldRunsForSearch]), made at the first search that looks at a thread's title.
  final Map<int, String> _foldedKeys = {};

  /// The names of an artist and of a work folded and joined, made at the first search that looks at them.
  final Map<int, String> _foldedArtists = {};
  final Map<int, String> _foldedWorks = {};

  /// The names of each release, its artists and its works as the search compares them, plain and folded, made at the
  /// first search.
  final Map<int, BgmMusicQuery> _hay = {};

  /// Whether the folded texts were made with the dictionary: made without it, they are made again once it is there,
  /// or a Traditional name would stay out of reach of the folded search.
  bool _foldedWithDictionary = false;

  /// The release [sid] prepared, null when the wall has none.
  BgmMusicEntry? entry(int sid) => _byId[sid];

  /// The family of work [sid]; a film when the wall does not have the work.
  BgmMusicFamily familyOf(int sid) => _families[sid] ?? BgmMusicFamily.movie;

  /// The latest reply of [threads], 0 for none.
  static int lastPostOf(Iterable<BgmMusicThread> threads) => threads.fold(0, (m, t) => t.lastPost > m ? t.lastPost : m);

  // ---------------------------------------------------------------- the search

  /// Starts the folded texts over when the dictionary arrived (or left, in a test) since they were made.
  void _syncFolding() {
    final ready = ChineseDisplay.instance.isReady(ChineseDisplayMode.simplified);
    if (ready != _foldedWithDictionary) {
      _foldedKeys.clear();
      _foldedArtists.clear();
      _foldedWorks.clear();
      _hay.clear();
      _foldedWithDictionary = ready;
    }
  }

  /// The names the search looks at for [e] (music.js `relPass`'s `hay`): its two names, its artists' and its works'.
  /// The plugin joins them with a `|` that its `norm` then removes, so they are one run of characters; each is folded
  /// by itself ([foldRunsForSearch]).
  BgmMusicQuery _hayOf(BgmMusicEntry e) => _hay[e.id] ??= () {
    final own = _releaseKeys[e.id]!;
    final raw = StringBuffer()..writeAll(own);
    final folded = StringBuffer()..writeAll(own.map(foldRunsForSearch));
    for (final a in e.artists) {
      final keys = _artistKeys[a]!;
      raw.writeAll(keys);
      folded.write(_foldedArtists[a] ??= keys.map(foldRunsForSearch).join());
    }
    for (final link in e.works) {
      final keys = _workKeys[link.sid]!;
      raw.writeAll(keys);
      folded.write(_foldedWorks[link.sid] ??= keys.map(foldRunsForSearch).join());
    }
    return (raw: raw.toString(), folded: folded.toString());
  }();

  /// Whether the title of [t] holds [q]: as the plugin compares it, or folded. Both are tried, so that folding only
  /// ever finds more than the web page does.
  bool _titleHolds(BgmMusicThread t, BgmMusicQuery q) {
    final key = _keys[t.tid] ?? '';
    return key.contains(q.raw) || (_foldedKeys[t.tid] ??= foldRunsForSearch(key)).contains(q.folded);
  }

  bool _threadShows(BgmMusicThread t, BgmMusicFilter f, BgmMusicFacet? skip) =>
      (skip == BgmMusicFacet.media || f.media == null || t.media == f.media) &&
      (skip == BgmMusicFacet.type || f.type == 0 || t.typeId == f.type);

  /// The threads of [e] that [f] shows, ignoring the filter [skip]; null when [f] hides the release (music.js
  /// `relPass`). A release shows when one of its threads is of the media and thread type asked, it is not hidden behind
  /// a same-name release, it is of the kind, role, source and year asked, and the search is in one of its names, its
  /// artists' or works' names, or the title of one of those threads. [query] is the search as [bgmMusicQueryOf] makes
  /// it, for callers that ask for many releases.
  List<BgmMusicThread>? pass(BgmMusicEntry e, BgmMusicFilter f, {BgmMusicFacet? skip, BgmMusicQuery? query}) {
    final ts = [
      for (final t in e.threads)
        if (_threadShows(t, f, skip)) t,
    ];
    if (ts.isEmpty || e.hidden) {
      return null;
    }
    final kind = f.kind == BgmMusicKind.none ? null : f.kind;
    if (skip != BgmMusicFacet.kind && kind != null && e.release.kind != kind) {
      return null;
    }
    if (skip != BgmMusicFacet.role && f.role != null && !e.roles.contains(f.role)) {
      return null;
    }
    if (skip != BgmMusicFacet.source && f.source != null && !e.sources.contains(f.source)) {
      return null;
    }
    if (skip != BgmMusicFacet.year && f.year.isNotEmpty && bgmMusicYear(e.release.date) != f.year) {
      return null;
    }
    final q = query ?? bgmMusicQueryOf(f.query);
    if (q.raw.isNotEmpty) {
      _syncFolding();
      final hay = _hayOf(e);
      if (!hay.raw.contains(q.raw) && !hay.folded.contains(q.folded) && !ts.any((t) => _titleHolds(t, q))) {
        return null;
      }
    }
    return ts;
  }

  /// The unsorted threads [f] shows (music.js `cards`): none while a role, a source or a year is asked, else those of
  /// the media and thread type asked whose title holds the search.
  List<BgmMusicThread> unsortedShown(BgmMusicFilter f) {
    if (unsorted.isEmpty || !f.showsUnsorted) {
      return const [];
    }
    final q = bgmMusicQueryOf(f.query);
    _syncFolding();
    return [
      for (final t in unsorted)
        if (_threadShows(t, f, null) && (q.raw.isEmpty || _titleHolds(t, q))) t,
    ];
  }

  /// The count of each option of each filter with [f] (music.js `facets`).
  BgmMusicFacets facets(BgmMusicFilter f) {
    final q = bgmMusicQueryOf(f.query);
    final media = <BgmMusicMedia, int>{};
    final kinds = <BgmMusicKind, int>{};
    final roles = <BgmMusicRole, int>{};
    final sources = <BgmMusicFamily, int>{};
    final types = <int, int>{};
    final years = <String, int>{};
    var mediaAll = 0;
    var typeAll = 0;
    void add<K>(Map<K, int> m, K k) => m[k] = (m[k] ?? 0) + 1;
    for (final e in releases) {
      // Nothing shows a release without threads or behind another one, whatever is skipped.
      if (e.threads.isEmpty || e.hidden) {
        continue;
      }
      if (pass(e, f, skip: BgmMusicFacet.media, query: q) case final ts?) {
        mediaAll++;
        for (final m in {for (final t in ts) t.media}) {
          add(media, m);
        }
      }
      if (pass(e, f, skip: BgmMusicFacet.type, query: q) case final ts?) {
        typeAll++;
        for (final type in {for (final t in ts) t.typeId}) {
          add(types, type);
        }
      }
      if (e.roles.isNotEmpty && pass(e, f, skip: BgmMusicFacet.role, query: q) != null) {
        for (final role in e.roles) {
          add(roles, role);
        }
      }
      if (e.release.kind != BgmMusicKind.none && pass(e, f, skip: BgmMusicFacet.kind, query: q) != null) {
        add(kinds, e.release.kind);
      }
      if (e.sources.isNotEmpty && pass(e, f, skip: BgmMusicFacet.source, query: q) != null) {
        for (final source in e.sources) {
          add(sources, source);
        }
      }
      if (e.release.date.isNotEmpty && pass(e, f, skip: BgmMusicFacet.year, query: q) != null) {
        add(years, bgmMusicYear(e.release.date));
      }
    }
    return BgmMusicFacets(
      media: media,
      mediaAll: mediaAll,
      kinds: kinds,
      roles: roles,
      sources: sources,
      types: types,
      typeAll: typeAll,
      years: years,
    );
  }

  /// The cards [f] shows in [view], in the order [sort], named in [locale] (music.js `cards`).
  ///
  /// The releases view has one card per release shown, and last the card of the unsorted threads when it has any
  /// ([unsortedShown]). The other views add up, for each artist or work, the releases shown that it has a part in.
  /// Every order is stable on the id, as JavaScript's: [BgmMusicSort.recent] the latest reply first,
  /// [BgmMusicSort.date] the latest date first, [BgmMusicSort.count] the most threads then the latest reply,
  /// [BgmMusicSort.name] by [bgmMusicNameKey].
  List<BgmMusicCard> cards(BgmMusicFilter f, BgmMusicView view, BgmMusicSort sort, AppLocale locale) {
    final q = bgmMusicQueryOf(f.query);
    final shown = [
      for (final e in releases)
        if (pass(e, f, query: q) case final ts?) (entry: e, threads: ts),
    ];
    final List<BgmMusicCard> out;
    if (view == BgmMusicView.release) {
      out = [
        for (final (:entry, :threads) in shown)
          BgmMusicCard(
            release: entry,
            count: threads.length,
            lastPost: lastPostOf(threads),
            date: entry.release.date,
            name: bgmMusicReleaseName(entry.release, locale),
            threads: threads,
          ),
      ];
    } else {
      final sums = <int, _Sum>{};
      for (final (:entry, :threads) in shown) {
        final lastPost = lastPostOf(threads);
        final keys = view == BgmMusicView.artist ? entry.artists : [for (final link in entry.works) link.sid];
        for (final key in keys) {
          (sums[key] ??= _Sum()).add(entry, threads.length, lastPost);
        }
      }
      out = [
        // By ascending id, as JavaScript walks the sums.
        for (final MapEntry(key: id, value: sum) in sums.entries.sorted((a, b) => a.key.compareTo(b.key)))
          if (view == BgmMusicView.artist)
            BgmMusicCard(
              artist: wall.artists[id],
              count: sum.count,
              releaseCount: sum.releases.length,
              lastPost: sum.lastPost,
              date: sum.date,
              name: bgmMusicArtistName(wall.artists[id]!),
            )
          else
            BgmMusicCard(
              work: wall.works[id],
              count: sum.count,
              releaseCount: sum.releases.length,
              lastPost: sum.lastPost,
              date: wall.works[id]!.date.isNotEmpty ? wall.works[id]!.date : sum.date,
              name: bgmMusicWorkName(wall.works[id]!, locale),
            ),
      ];
    }
    final names = sort == BgmMusicSort.name ? {for (final c in out) c.id: bgmMusicNameKey(c.name)} : null;
    mergeSort<BgmMusicCard>(
      out,
      compare: switch (sort) {
        BgmMusicSort.recent => (a, b) => b.lastPost.compareTo(a.lastPost),
        // Dates are `YYYY-MM-DD`: compared as texts, a release without one last.
        BgmMusicSort.date => (a, b) => b.date.compareTo(a.date),
        BgmMusicSort.name => (a, b) => names![a.id]!.compareTo(names[b.id]!),
        BgmMusicSort.count => (a, b) {
          final n = b.count.compareTo(a.count);
          return n != 0 ? n : b.lastPost.compareTo(a.lastPost);
        },
      },
    );
    if (view == BgmMusicView.release) {
      final un = unsortedShown(f);
      if (un.isNotEmpty) {
        out.add(BgmMusicCard(count: un.length, lastPost: lastPostOf(un), threads: un));
      }
    }
    return out;
  }

  // ---------------------------------------------------------------- the pages

  /// The artists of [e], in the plugin's order.
  List<BgmMusicArtist> artistsOf(BgmMusicEntry e) => [for (final a in e.artists) wall.artists[a]!];

  /// The line of artists under a release (music.js `artistLine`): the names of its first three.
  String artistLine(BgmMusicEntry e) => artistsOf(e).take(3).map(bgmMusicArtistName).join(' / ');

  /// The works [e] was made for, each with what the release is to it (null for a relation that is no role).
  List<({BgmMusicWork work, BgmMusicRole? role})> worksOf(BgmMusicEntry e) => [
    for (final link in e.works) (work: wall.works[link.sid]!, role: bgmMusicRoleOfRelation(link.relation)),
  ];

  /// The same-name releases the page of [e] lists (music.js `releaseView`): every version of its group, itself first,
  /// when it is the main release of one; none otherwise.
  List<BgmMusicEntry> versionsOf(BgmMusicEntry e) =>
      e.versions.length > 1 ? [for (final id in e.versions) _byId[id]!] : const [];

  /// The albums and soundtracks of the wall that hold the song [e].
  List<BgmMusicEntry> withinOf(BgmMusicEntry e) => [for (final id in e.within) _byId[id]!];

  /// The releases the page of artist [aid] lists (music.js `artistView`): those with threads, the latest release date
  /// first. A version hidden behind a same-name release is listed too, with its own threads.
  List<BgmMusicEntry> artistReleases(int aid) {
    final list = [
      for (final id in _byArtist[aid] ?? const <int>[])
        if (_byId[id]!.threads.isNotEmpty) _byId[id]!,
    ];
    mergeSort<BgmMusicEntry>(list, compare: (a, b) => b.release.date.compareTo(a.release.date));
    return list;
  }

  /// Every thread of [artistReleases], each once, in the order of the releases; the page lists them newest first
  /// ([bgmMusicThreadsNewestFirst]).
  List<BgmMusicThread> artistThreads(int aid) {
    final seen = Set<BgmMusicThread>.identity();
    return [
      for (final e in artistReleases(aid))
        for (final t in e.threads)
          if (seen.add(t)) t,
    ];
  }

  /// The music the page of work [sid] lists (music.js `workView`): its releases with threads, grouped by what they
  /// are to the work, the groups in the plugin's order ([BgmMusicRole]) and last those of no role (a null role, 相关音乐);
  /// in a group, the earliest release date first.
  List<({BgmMusicRole? role, List<BgmMusicEntry> releases})> workGroups(int sid) {
    final groups = <BgmMusicRole?, List<BgmMusicEntry>>{};
    for (final (:id, :role) in _byWork[sid] ?? const <({int id, BgmMusicRole? role})>[]) {
      final e = _byId[id]!;
      if (e.threads.isNotEmpty) {
        (groups[role] ??= []).add(e);
      }
    }
    return [
      for (final role in <BgmMusicRole?>[...BgmMusicRole.values, null])
        if (groups[role] case final list?)
          (
            role: role,
            releases: list
              ..sort((a, b) {
                final d = a.release.date.compareTo(b.release.date);
                // The list was filled by ascending id: equal dates stay so.
                return d != 0 ? d : a.id.compareTo(b.id);
              }),
          ),
    ];
  }

  /// The singles of the wall a track of [e] may link to, by their name as [bgmMusicNorm] makes it (music.js
  /// `releaseExtra`'s `byName`): the singles with a card of their own (with threads, not hidden), other than [e], that
  /// share an artist with it (or when either has no artist). Of two singles of one name, the one with the higher id.
  Map<String, BgmMusicEntry> singlesByName(BgmMusicEntry e) => {
    for (final o in releases)
      if (o.id != e.id &&
          o.release.kind == BgmMusicKind.single &&
          !o.hidden &&
          o.threads.isNotEmpty &&
          (e.artists.isEmpty || o.artists.isEmpty || o.artists.any(e.artists.contains)))
        bgmMusicNorm(o.release.ja): o,
  };

  /// The track list of [e] from its details [detail] (music.js `releaseExtra`), see [bgmMusicTrackList].
  BgmMusicTrackList trackList(BgmMusicEntry e, BgmMusicReleaseDetail detail) =>
      bgmMusicTrackList(detail, singles: singlesByName(e));

  /// The info lines of [detail] (music.js `releaseExtra`), see [bgmMusicInfoLines].
  List<BgmMusicInfoLine> infoLines(BgmMusicReleaseDetail detail) => bgmMusicInfoLines(detail, artists: wall.artists);

  /// The store links of [e] with its details [detail] (music.js `releaseExtra`), see [bgmMusicStoreLinks]: the search
  /// links ask for its first artist's name and its original name.
  List<BgmMusicStoreLink> storeLinks(BgmMusicEntry e, BgmMusicReleaseDetail? detail) => bgmMusicStoreLinks(
    detail,
    artist: e.artists.isEmpty ? '' : wall.artists[e.artists.first]!.name,
    name: e.release.ja,
  );

  /// Which edition the thread [t] listed under [e] probably is, for its tag (music.js `threadList`): asked only for an
  /// audio thread, see [bgmMusicGuessEdition].
  BgmMusicEdition? editionOfThread(BgmMusicEntry e, BgmMusicThread t) =>
      t.media == BgmMusicMedia.audio ? bgmMusicGuessEdition(e.release, t) : null;
}

/// What an artist or a work adds up to in its view.
final class _Sum {
  int count = 0;
  int lastPost = 0;
  String date = '';
  final Set<int> releases = {};

  /// Adds release [e], shown with [threads] threads whose latest reply is [latest].
  void add(BgmMusicEntry e, int threads, int latest) {
    count += threads;
    releases.add(e.id);
    if (latest > lastPost) {
      lastPost = latest;
    }
    if (e.release.date.compareTo(date) > 0) {
      date = e.release.date;
    }
  }
}

/// From how many threads a wall is prepared on another isolate ([bgmMusicIndexOf]), as the anime index's walls
/// ([bgmIndexIsolateThreads]): putting every name and thread title in the form the search compares is the costly part
/// of a wall of a big forum (5000 threads).
const int bgmMusicIsolateThreads = 1000;

/// The walls prepared on another isolate so far, for the tests.
@visibleForTesting
int bgmMusicIndexesBuiltInIsolate = 0;

/// [wall] prepared ([BgmMusicIndex]): on another isolate from [bgmMusicIsolateThreads] threads, the index (plain maps
/// and lists) coming back without a copy. Nothing that needs the Simplified/Traditional dictionary is computed there:
/// that isolate does not have it.
Future<BgmMusicIndex> bgmMusicIndexOf(BgmMusicWall wall) async {
  if (wall.threads.length < bgmMusicIsolateThreads) {
    return BgmMusicIndex(wall);
  }
  bgmMusicIndexesBuiltInIsolate++;
  return Isolate.run(() => BgmMusicIndex(wall));
}

// ------------------------------------------------------------------ editions

/// The known editions of release [r] for the line under its card (music.js `edSummary`, "CD 4曲 + 配信"): for each, in
/// the plugin's order, whether it is a download and its number of tracks (0 when not known: no track count is shown).
/// The page words and joins them.
List<({bool download, int tracks})> bgmMusicEditionSummary(BgmMusicRelease r) => [
  for (final e in r.editions) (download: e.download, tracks: e.tracks),
];

/// The quality of edition [e] as the release's page shows it beside the date and the track count (music.js
/// `editionBox`): nothing for a plain CD, and what a CD comes with (`CD · 24bit/96kHz` is `24bit/96kHz`) without the
/// word CD, which the edition's name already says.
String bgmMusicEditionQuality(BgmMusicEdition e) =>
    e.quality == 'CD' ? '' : e.quality.replaceFirst(RegExp('^CD · '), '');

final _dateOnly = RegExp(r'^(\d{4})(?:-(\d{2})(?:-(\d{2}))?)?$');

/// The day [date] (`YYYY-MM-DD`, `YYYY-MM` or `YYYY`) in days since the epoch, null for anything else: what
/// JavaScript's `Date.parse` makes of the dates the plugin sends (it writes them `YYYY-MM-DD`).
double? _days(String date) {
  final m = _dateOnly.firstMatch(date);
  if (m == null) {
    return null;
  }
  final month = int.parse(m[2] ?? '1');
  final day = int.parse(m[3] ?? '1');
  if (month < 1 || month > 12 || day < 1 || day > 31) {
    return null;
  }
  // A day its month does not have (02-30) rolls over into the next month, in the browser as here.
  return DateTime.utc(int.parse(m[1]!), month, day).millisecondsSinceEpoch / Duration.millisecondsPerDay;
}

final _lossy = RegExp('MP3|AAC');

/// Which edition of release [r] the thread [t] probably is (music.js `guessEdition`); null when the release has fewer
/// than two known editions (there is nothing to tell apart).
///
/// Each edition gets a distance and the nearest wins, the earlier one among equals: the days between the release date
/// in the thread's title and the edition's date (30 when either is not known), plus 15 for each track the edition has
/// more or less than the size in the title suggests (120 MB a track for high-resolution audio, 9 for MP3 or AAC, 35
/// otherwise; at least one track).
BgmMusicEdition? bgmMusicGuessEdition(BgmMusicRelease r, BgmMusicThread t) {
  if (r.editions.length < 2) {
    return null;
  }
  BgmMusicEdition? best;
  var bestScore = 1e9;
  for (final e in r.editions) {
    double score;
    if (t.releaseDate.isNotEmpty && e.date.isNotEmpty) {
      final a = _days(t.releaseDate);
      final b = _days(e.date);
      if (a == null || b == null) {
        // A date that cannot be read compares with nothing: the plugin's page never picks such an edition.
        continue;
      }
      score = (a - b).abs();
    } else {
      score = 30;
    }
    if (t.sizeMb != 0 && e.tracks != 0) {
      final perTrack = t.hiRes
          ? 120
          : t.formats.any(_lossy.hasMatch)
          ? 9
          : 35;
      // Math.round: halves go up.
      final estimate = math.max(1, (t.sizeMb / perTrack + 0.5).floor());
      score += (estimate - e.tracks).abs() * 15;
    }
    if (score < bestScore) {
      bestScore = score;
      best = e;
    }
  }
  return best;
}

// ------------------------------------------------------------------ a release's details

/// [threads] newest first by the date they were posted (music.js `threadList`), threads of one second staying as they
/// were.
List<BgmMusicThread> bgmMusicThreadsNewestFirst(Iterable<BgmMusicThread> threads) {
  final list = [...threads];
  mergeSort<BgmMusicThread>(list, compare: (a, b) => b.dateline.compareTo(a.dateline));
  return list;
}

final _safeUrl = RegExp(r'''^https?://[^"'()\\\s]+$''');

/// Whether [url] is a web address the page may link to (music.js `safeUrl`): http or https, without blanks, quotes,
/// brackets or backslashes.
bool bgmMusicSafeUrl(String url) => _safeUrl.hasMatch(url);

/// The names of the sources of a release that are written the same in every language (music.js `releaseView`'s
/// `SRC`), by [BgmMusicRelease.source].
const _sourceBrands = <String, String>{
  'mb': 'MusicBrainz',
  'discogs': 'Discogs',
  'ototoy': 'OTOTOY',
  'mora': 'mora',
  'apple': 'Apple Music',
  'bandcamp': 'Bandcamp',
  'steam': 'Steam',
  'booth': 'BOOTH',
  'getchu': 'Getchu',
};

/// The link under the name of release [r] (music.js `releaseView`): its page on Bangumi, or for a release Bangumi does
/// not have, its page at the source the plugin took it from (the page then notes "Bangumi 未收录"); null when that
/// source gave no address that can be linked.
///
/// `brand` is the source's name when every language writes it the same; empty for Bangumi and for the sources the page
/// has to word (`sonyselect`, `asobistore`, `shop`, `manual`, and any the app does not know: see
/// [BgmMusicRelease.source]).
({String url, bool bangumi, String brand})? bgmMusicReleaseLink(BgmMusicRelease r) {
  if (r.onBangumi) {
    return (url: bgmIndexBangumiUrl(r.id), bangumi: true, brand: '');
  }
  if (!bgmMusicSafeUrl(r.url)) {
    return null;
  }
  return (url: r.url, bangumi: false, brand: _sourceBrands[r.source] ?? '');
}

/// The page of artist [aid] on Bangumi (music.js `artistView`).
String bgmMusicArtistUrl(int aid) => 'https://bgm.tv/person/$aid';

/// A row of a release's track list.
final class BgmMusicTrackRow {
  /// Constructor.
  const BgmMusicTrackRow({required this.track, this.discHeader = 0, this.single});

  /// The track.
  final BgmMusicTrack track;

  /// The disc whose heading comes before this row, 0 for none: the first track of each disc of a release of several.
  final int discHeader;

  /// The single of the wall that is this song, which the row opens; null when there is none.
  final BgmMusicEntry? single;
}

/// The track list of a release's page (music.js `releaseExtra`).
final class BgmMusicTrackList {
  /// Constructor.
  const BgmMusicTrackList({this.rows = const [], this.multiDisc = false, this.fromOtotoy = false});

  /// The tracks in order; the title counts them.
  final List<BgmMusicTrackRow> rows;

  /// Whether the tracks are on several discs (the rows then carry the disc headings).
  final bool multiDisc;

  /// Whether the names are OTOTOY's because Bangumi lists no track.
  final bool fromOtotoy;
}

/// The Chinese name of track [t] shown after its name for a Chinese reader (music.js `releaseExtra`: `name（中文名）`),
/// empty for an English reader or without one.
String bgmMusicTrackAlt(BgmMusicTrack t, AppLocale locale) => locale == AppLocale.en ? '' : t.cn;

/// The track list of the details [detail] (music.js `releaseExtra`): Bangumi's tracks, or OTOTOY's track names on one
/// disc when Bangumi has none; a heading before each change of disc when there are several; and for each track, the
/// single of [singles] ([BgmMusicIndex.singlesByName]) with its name.
BgmMusicTrackList bgmMusicTrackList(
  BgmMusicReleaseDetail detail, {
  Map<String, BgmMusicEntry> singles = const {},
}) {
  var tracks = detail.tracks;
  var fromOtotoy = false;
  if (tracks.isEmpty) {
    final names = detail.stores['ototoy']?.trackNames ?? const <String>[];
    tracks = [for (final (i, name) in names.indexed) BgmMusicTrack(number: i + 1, name: name)];
    fromOtotoy = tracks.isNotEmpty;
  }
  final multiDisc = {for (final t in tracks) t.disc}.length > 1;
  var disc = 0;
  final rows = <BgmMusicTrackRow>[];
  for (final t in tracks) {
    var header = 0;
    if (multiDisc && t.disc != disc) {
      disc = t.disc;
      header = disc;
    }
    rows.add(BgmMusicTrackRow(track: t, discHeader: header, single: singles[bgmMusicNorm(t.name)]));
  }
  return BgmMusicTrackList(rows: rows, multiDisc: multiDisc, fromOtotoy: fromOtotoy);
}

/// What a line of a release's info box is ([BgmMusicInfoLine]).
enum BgmMusicInfoKind {
  /// The people of one role: [BgmMusicInfoLine.title] is the role in Bangumi's words, shown as it is.
  credit,

  /// The label (Bangumi's 厂牌), whose title the page words.
  label,

  /// Another line of Bangumi's info box: [BgmMusicInfoLine.title] is Bangumi's word for it, shown as it is.
  info,

  /// MusicBrainz's catalogue number ("Cat. No.").
  catalogNo,

  /// MusicBrainz's barcode ("Barcode").
  barcode,
}

/// A line of a release's info box (music.js `releaseExtra`'s `dl`).
final class BgmMusicInfoLine {
  /// Constructor.
  const BgmMusicInfoLine({required this.kind, this.title = '', this.people = const [], this.values = const []});

  /// What it is.
  final BgmMusicInfoKind kind;

  /// Bangumi's word for a [BgmMusicInfoKind.credit] or [BgmMusicInfoKind.info] line (it is data: shown through the
  /// member's 简繁 setting like any forum text); empty for the others.
  final String title;

  /// The people of a credit line, in order; `artist` is true for one who has a page in the wall (opened by its id).
  final List<({BgmMusicCredit credit, bool artist})> people;

  /// The values of any other line; the page joins several with its list separator (the plugin's `、`).
  final List<String> values;
}

/// The name a credit [c] is listed by: its own, the Chinese one when it has no other.
String bgmMusicCreditName(BgmMusicCredit c) => c.name.isNotEmpty ? c.name : c.cn;

/// Bangumi's info keys the plugin's page shows, in its order.
const _infoKeys = ['厂牌', '版本特性', '价格', '播放时长', '会场'];
const _labelKey = '厂牌';

/// The lines of the info box of the details [detail], in the order the plugin's page shows them (music.js
/// `releaseExtra`): every role of the credits with its people, those in [artists] (the wall's) as links; then the
/// label, the edition's features, the price, the playing time and the venue of Bangumi's info box, each unless the
/// credits already list it (a label credited as a person is a link there); then MusicBrainz's catalogue number and
/// barcode.
List<BgmMusicInfoLine> bgmMusicInfoLines(
  BgmMusicReleaseDetail detail, {
  Map<int, BgmMusicArtist> artists = const {},
}) {
  final mb = detail.stores['mb'];
  return [
    for (final MapEntry(key: role, value: people) in detail.credits.entries)
      BgmMusicInfoLine(
        kind: BgmMusicInfoKind.credit,
        title: role,
        people: [for (final c in people) (credit: c, artist: artists.containsKey(c.id))],
      ),
    for (final key in _infoKeys)
      if (!detail.credits.containsKey(key))
        if (detail.info[key] case final values? when values.isNotEmpty)
          BgmMusicInfoLine(
            kind: key == _labelKey ? BgmMusicInfoKind.label : BgmMusicInfoKind.info,
            title: key == _labelKey ? '' : key,
            values: values,
          ),
    if (mb != null && mb.catalogNo.isNotEmpty)
      BgmMusicInfoLine(kind: BgmMusicInfoKind.catalogNo, values: [mb.catalogNo]),
    if (mb != null && mb.barcode.isNotEmpty) BgmMusicInfoLine(kind: BgmMusicInfoKind.barcode, values: [mb.barcode]),
  ];
}

/// The stores and databases a release's page links to, in the plugin's order (music.js `STORES`).
enum BgmMusicStoreSite {
  /// mora.
  mora('mora', 'https://mora.jp/search/top?keyWord=', 'mora'),

  /// OTOTOY.
  ototoy('OTOTOY', 'https://ototoy.jp/find/?q=', 'ototoy'),

  /// Amazon Japan: never resolved by the plugin, searched by barcode when MusicBrainz has one.
  amazon('Amazon', 'https://www.amazon.co.jp/s?i=popular&k=', ''),

  /// Bandcamp.
  bandcamp('Bandcamp', 'https://bandcamp.com/search?q=', 'bandcamp'),

  /// Apple Music.
  apple('Apple Music', 'https://music.apple.com/jp/search?term=', 'apple'),

  /// MusicBrainz.
  musicBrainz('MusicBrainz', 'https://musicbrainz.org/search?type=release&query=', 'mb'),

  /// Discogs.
  discogs('Discogs', 'https://www.discogs.com/search/?type=release&q=', 'discogs'),

  /// Sony Select (索尼精选).
  sonySelect('', 'https://music.sonyselect.net/search.html?keyword=', 'sonyselect')
  ;

  const BgmMusicStoreSite(this.brand, this.searchUrl, this.key);

  /// Its name when every language writes it the same; empty for [sonySelect], which the page words.
  final String brand;

  /// Its search page, the query to be appended.
  final String searchUrl;

  /// Its key in [BgmMusicReleaseDetail.stores], empty when the plugin never resolves it.
  final String key;
}

/// A link of a release's page to a store or a database.
final class BgmMusicStoreLink {
  /// Constructor.
  const BgmMusicStoreLink({required this.site, required this.url, required this.direct});

  /// Where to.
  final BgmMusicStoreSite site;

  /// The address.
  final String url;

  /// Whether it is the release's own page there (the plugin resolved it, "↗") rather than a search ("⌕").
  final bool direct;
}

/// The store links of a release with the details [detail] (null while they are not there, or when they could not be
/// read: every link is then a search), in the plugin's order (music.js `releaseExtra`): the release's page at each
/// store the plugin resolved to an address that can be linked; else that store's search for "[artist] [name]" (the
/// first artist's name and the release's original name); Amazon searches MusicBrainz's barcode when there is one.
List<BgmMusicStoreLink> bgmMusicStoreLinks(
  BgmMusicReleaseDetail? detail, {
  required String artist,
  required String name,
}) {
  final query = Uri.encodeComponent('$artist $name');
  final stores = detail?.stores ?? const <String, BgmMusicStore>{};
  final barcode = stores['mb']?.barcode ?? '';
  return [
    for (final site in BgmMusicStoreSite.values)
      if (stores[site.key]?.url case final url? when bgmMusicSafeUrl(url))
        BgmMusicStoreLink(site: site, url: url, direct: true)
      else if (site == BgmMusicStoreSite.amazon && barcode.isNotEmpty)
        BgmMusicStoreLink(site: site, url: '${site.searchUrl}${Uri.encodeComponent(barcode)}', direct: false)
      else
        BgmMusicStoreLink(site: site, url: '${site.searchUrl}$query', direct: false),
  ];
}

/// What one download store sells of a release (a line of music.js `releaseExtra`'s `offers`).
final class BgmMusicOfferLine {
  /// Constructor.
  const BgmMusicOfferLine({
    required this.site,
    this.offers = const [],
    this.quality = '',
    this.codecs = const [],
    this.price = '',
    this.tracks = 0,
    this.date = '',
  });

  /// The store.
  final BgmMusicStoreSite site;

  /// mora's qualities with their prices in yen.
  final List<BgmMusicOffer> offers;

  /// The best quality sold (OTOTOY, Sony Select).
  final String quality;

  /// The formats sold (OTOTOY).
  final List<String> codecs;

  /// The price as the store gives it (Bandcamp, Sony Select, Apple Music).
  final String price;

  /// The number of tracks, 0 when not known.
  final int tracks;

  /// The release date there (OTOTOY, Bandcamp, Apple Music).
  final String date;

  /// The parts of the line after the store's name, in the plugin's order, to be joined with the page's separator
  /// (` · `); [tracksText] words a track count ("4曲").
  ///
  /// mora: its qualities, each with its price (`AAC ¥250 / FLAC ¥500`), then the track count. The others: what they
  /// have of the quality, the formats, the price, the track count and the date.
  List<String> parts({required String Function(int tracks) tracksText}) => [
    if (offers.isNotEmpty) offers.map((o) => '${o.quality} ¥${o.price}').join(' / '),
    if (quality.isNotEmpty) quality,
    if (codecs.isNotEmpty) codecs.join(' / '),
    if (price.isNotEmpty) price,
    if (tracks != 0) tracksText(tracks),
    if (date.isNotEmpty) date,
  ];
}

/// What the download stores sell of the release of [detail], in the plugin's order (music.js `releaseExtra`): mora
/// (when it lists qualities), OTOTOY, Bandcamp, Sony Select, Apple Music; a store that says nothing has no line.
List<BgmMusicOfferLine> bgmMusicOffers(BgmMusicReleaseDetail detail) {
  final s = detail.stores;
  final lines = [
    if (s['mora'] case final mora? when mora.offers.isNotEmpty)
      BgmMusicOfferLine(site: BgmMusicStoreSite.mora, offers: mora.offers, tracks: mora.tracks),
    if (s['ototoy'] case final o?)
      BgmMusicOfferLine(
        site: BgmMusicStoreSite.ototoy,
        quality: o.quality,
        codecs: o.codecs,
        tracks: o.tracks,
        date: o.date,
      ),
    if (s['bandcamp'] case final b?)
      BgmMusicOfferLine(site: BgmMusicStoreSite.bandcamp, price: b.price, tracks: b.tracks, date: b.date),
    if (s['sonyselect'] case final y?)
      BgmMusicOfferLine(site: BgmMusicStoreSite.sonySelect, quality: y.quality, price: y.price, tracks: y.tracks),
    if (s['apple'] case final a?)
      BgmMusicOfferLine(site: BgmMusicStoreSite.apple, price: a.price, tracks: a.tracks, date: a.date),
  ];
  return [
    for (final line in lines)
      if (line.parts(tracksText: (n) => '$n').isNotEmpty) line,
  ];
}

// ------------------------------------------------------------------ editors

/// Whether the member whose wall says [info] may edit the music index of board [fid] (music.js `canEdit`, without its
/// manage switch, which is the page's).
bool bgmMusicEditsForum(BgmMusicWallInfo? info, int fid) => info?.edit?.fids.contains(fid) ?? false;

/// Whether that member may edit release [e]: one of its threads is in a board they edit (music.js `releaseView`'s
/// "修改名称 / 整批搬移").
bool bgmMusicEditsRelease(BgmMusicWallInfo? info, BgmMusicEntry e) =>
    e.threads.any((t) => bgmMusicEditsForum(info, t.fid));

/// The query of an edit page opened from a wall whose answer says [info] (music.js `editUrl`): the board of the thread
/// [threadFid] when it is about one, else the wall's board [wallFid] when the member edits it, else none (the editor
/// then covers every board the member edits).
Map<String, String> bgmMusicEditQuery(BgmMusicWallInfo? info, {int? threadFid, int? wallFid}) {
  final fid = threadFid ?? (wallFid != null && bgmMusicEditsForum(info, wallFid) ? wallFid : null);
  return {'fid': ?fid?.toString()};
}
