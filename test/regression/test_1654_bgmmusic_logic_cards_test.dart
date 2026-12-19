/// The cards of the music wall (`BgmMusicIndex.cards`), ported from the plugin's page (`static/music.js` of bgmmusic
/// 1.7.0, `cards`):
///
/// - The releases view: one card per release shown, with its threads shown, their latest reply, its date and its name
///   in the language asked.
/// - The artists and works views add up the releases shown each has a part in: the threads (a thread of two of its
///   releases counts twice), the releases, the latest reply; an artist's date is its latest release shown, a work's
///   its own (its latest release shown when it has none).
/// - The four orders, each stable on the id as JavaScript's: latest reply; latest date (none last); most threads then
///   latest reply; the name in lower case (the browser's pinyin collation is not ported).
/// - The card of the unsorted threads: last, on the releases view only, not while a role, a source or a year is asked
///   (the kind does not hide it), following the media, the thread type and the search.
/// - The replay of the golden files: what the plugin's own script answers for made-up walls over a matrix of states
///   (`test/data/bgmmusic/logic_wall_*.json` and `logic_cards_*.json`). They are made by running `static/music.js`
///   itself under node (its `prepare`, `cards` and `facets` called on a plain object) over the walls of a seeded
///   generator: `node scripts/bgmmusic_golden/make_golden.js <the plugin's static/music.js> test/data/bgmmusic`.
///   The same seed gives the same files, so a diff after a new version of the plugin is a change of its behaviour.
library;

import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:tsdm_client/features/bgmmusic/models/bgmmusic.dart';
import 'package:tsdm_client/features/bgmmusic/utils/music_logic.dart';
import 'package:tsdm_client/i18n/strings.g.dart';
import 'package:tsdm_client/utils/chinese_display/chinese_display.dart';

BgmMusicThread _t(
  int tid,
  List<int> sids, {
  int lp = 0,
  int d = 0,
  int type = 0,
  String s = '',
  BgmMusicMedia m = BgmMusicMedia.audio,
}) => BgmMusicThread(tid: tid, fid: 2, typeId: type, subject: s, dateline: d, lastPost: lp, media: m, sids: sids);

BgmMusicRelease _r(
  int id, {
  String ja = '',
  String cn = '',
  String d = '',
  int type = 3,
  List<int> ar = const [],
  List<(int, String)> w = const [],
  List<String> tg = const [],
  BgmMusicKind k = BgmMusicKind.none,
}) => BgmMusicRelease(
  id: id,
  type: type,
  ja: ja.isEmpty ? 'release $id' : ja,
  cn: cn,
  date: d,
  tags: tg,
  artists: ar,
  works: [for (final (sid, relation) in w) BgmMusicWorkLink(sid: sid, relation: relation)],
  kind: k,
);

BgmMusicIndex _index({
  required List<BgmMusicRelease> releases,
  required List<BgmMusicThread> threads,
  List<BgmMusicArtist> artists = const [],
  List<BgmMusicWork> works = const [],
}) => BgmMusicIndex(
  BgmMusicWall(
    info: const BgmMusicWallInfo(),
    threads: threads,
    releases: {for (final r in releases) r.id: r},
    artists: {for (final a in artists) a.id: a},
    works: {for (final w in works) w.id: w},
  ),
);

const _none = BgmMusicFilter();

List<int> _ids(List<BgmMusicCard> cards) => [for (final c in cards) c.id];

// ---------------------------------------------------------------- the replay

/// FNV-1a (32 bits) over the UTF-16 code units of [s], as the oracle's `fnv`.
int _fnv(String s) {
  var h = 0x811c9dc5;
  for (final c in s.codeUnits) {
    h = ((h ^ c) * 0x01000193) & 0xffffffff;
  }
  return h;
}

const Map<String, BgmMusicRole> _roleKeys = {
  'OP': BgmMusicRole.op,
  'ED': BgmMusicRole.ed,
  'IN': BgmMusicRole.insert,
  'THEME': BgmMusicRole.theme,
  'OST': BgmMusicRole.ost,
  'CHAR': BgmMusicRole.character,
  'IMAGE': BgmMusicRole.image,
  'DRAMA': BgmMusicRole.drama,
  'LIVE': BgmMusicRole.live,
  'ALBUM': BgmMusicRole.album,
  'SINGLE': BgmMusicRole.single,
};

String _roleKey(BgmMusicRole role) => _roleKeys.entries.firstWhere((e) => e.value == role).key;

/// The filter of a state of the plugin's page.
BgmMusicFilter _filter(Map<String, dynamic> st) => BgmMusicFilter(
  media: st['media'] == null ? null : BgmMusicMedia.values.byName(st['media'] as String),
  kind: st['kind'] == null ? null : BgmMusicKind.values.byName(st['kind'] as String),
  role: _roleKeys[st['role']],
  source: st['src'] == null ? null : BgmMusicFamily.values.byName(st['src'] as String),
  type: st['type'] as int? ?? 0,
  year: st['year'] as String? ?? '',
  query: st['q'] as String? ?? '',
);

const Map<String, BgmMusicView> _views = {
  'rel': BgmMusicView.release,
  'art': BgmMusicView.artist,
  'work': BgmMusicView.work,
};
const Map<String, AppLocale> _locales = {'zh-CN': AppLocale.zhCn, 'zh-TW': AppLocale.zhTw, 'en': AppLocale.en};

/// The line the oracle writes for a card (`cardLine` of oracle.js).
String _line(BgmMusicCard c) {
  if (c.unsorted) {
    return 'u|${c.count}|${c.threads.map((t) => t.tid).join(',')}';
  }
  final kind = c.release != null
      ? 'rel'
      : c.artist != null
      ? 'art'
      : 'work';
  return [kind, c.id, c.count, if (c.release != null) '' else c.releaseCount, c.lastPost, c.date, c.name].join('|');
}

/// The facets as the plugin's page holds them.
Map<String, dynamic> _facets(BgmMusicFacets f) => {
  'media': {for (final e in f.media.entries) e.key.name: e.value},
  'mediaAll': f.mediaAll,
  'kind': {for (final e in f.kinds.entries) e.key.name: e.value},
  'role': {for (final e in f.roles.entries) _roleKey(e.key): e.value},
  'src': {for (final e in f.sources.entries) e.key.name: e.value},
  'type': {for (final e in f.types.entries) '${e.key}': e.value},
  'typeAll': f.typeAll,
  'year': f.years,
};

Map<String, dynamic> _json(String name) =>
    jsonDecode(File('test/data/bgmmusic/$name').readAsStringSync()) as Map<String, dynamic>;

/// Replays the golden file `logic_cards_[name].json` over the wall `logic_wall_[name].json`; returns how many states
/// and facets were compared.
(int, int) _replay(String name) {
  final wall = decodeBgmMusicWall(File('test/data/bgmmusic/logic_wall_$name.json').readAsStringSync())!;
  final index = BgmMusicIndex(wall);
  final golden = _json('logic_cards_$name.json');
  final cards = golden['cards'] as List;
  for (final row in cards.cast<List<dynamic>>()) {
    final st = row[0] as Map<String, dynamic>;
    final got = index.cards(
      _filter(st),
      _views[st['view']]!,
      BgmMusicSort.values.byName(st['sort'] as String),
      _locales[st['lang'] ?? 'zh-CN']!,
    );
    expect(_ids(got), row[1], reason: 'the cards in order for $st');
    expect([for (final c in got) c.count], row[2], reason: 'the numbers on the cards for $st');
    expect(_fnv(got.map(_line).join('\n')), row[3], reason: 'the releases, latest reply, date and name for $st');
  }
  final facets = golden['facets'] as List;
  for (final row in facets.cast<List<dynamic>>()) {
    final st = row[0] as Map<String, dynamic>;
    expect(_facets(index.facets(_filter(st))), row[1], reason: 'the facets for $st');
  }
  return (cards.length, facets.length);
}

void main() {
  // The golden files hold what the plugin's page finds, which folds nothing.
  setUp(ChineseDisplay.instance.useConverters);

  group('the releases view', () {
    final index = _index(
      releases: [
        _r(30, ja: 'Gamma', cn: '伽马', d: '2020-01-01'),
        _r(10, ja: 'Alpha', d: '2021-05-05'),
        _r(20, ja: 'Beta'),
        _r(40, ja: 'no threads'),
      ],
      threads: [
        _t(1, [10], lp: 500, type: 1),
        _t(2, [10], lp: 300, type: 2),
        _t(3, [30], lp: 400, type: 1),
        _t(4, [20, 30], lp: 100, type: 2),
      ],
    );

    test('a card per release with threads: its threads, latest reply, date and name', () {
      final cards = index.cards(_none, BgmMusicView.release, BgmMusicSort.recent, AppLocale.zhCn);
      expect(_ids(cards), [10, 30, 20]);
      final gamma = cards[1];
      expect(gamma.release!.id, 30);
      expect(gamma.count, 2);
      expect(gamma.threads.map((t) => t.tid), [3, 4]);
      expect(gamma.lastPost, 400);
      expect(gamma.date, '2020-01-01');
      expect(gamma.name, '伽马');
      expect(gamma.unsorted, isFalse);
      expect(gamma.releaseCount, 0);
      expect(index.cards(_none, BgmMusicView.release, BgmMusicSort.recent, AppLocale.en)[1].name, 'Gamma');
    });

    test('the number and the latest reply are of the threads the filters show', () {
      final cards = index.cards(const BgmMusicFilter(type: 2), BgmMusicView.release, BgmMusicSort.recent, AppLocale.en);
      expect(_ids(cards), [10, 20, 30]);
      expect([for (final c in cards) c.count], [1, 1, 1]);
      expect([for (final c in cards) c.lastPost], [300, 100, 100]);
    });
  });

  group('the artists and works views', () {
    final index = _index(
      artists: const [
        BgmMusicArtist(id: 1, name: 'Alice'),
        BgmMusicArtist(id: 2, name: 'Bob', cn: '鲍勃'),
        BgmMusicArtist(id: 3, cn: '卡罗尔'),
      ],
      works: const [
        BgmMusicWork(id: 100, type: 2, ja: 'ワーク', cn: '作品甲', en: 'Work A', date: '2010-04-01'),
        BgmMusicWork(id: 200, type: 4, ja: 'ゲーム', tw: '遊戲乙'),
      ],
      releases: [
        _r(10, d: '2021-05-05', ar: [1, 2], w: [(100, '片头曲')]),
        _r(20, d: '2019-01-01', ar: [1], w: [(100, '片尾曲'), (200, '')]),
        _r(30, d: '2022-02-02', ar: [3, 9], w: [(200, '原声集'), (900, '片头曲')]),
        _r(40, ar: [2]),
      ],
      threads: [
        _t(1, [10], lp: 500),
        _t(2, [10, 20], lp: 300),
        _t(3, [20], lp: 700, m: BgmMusicMedia.mv),
        _t(4, [30], lp: 100),
      ],
    );

    test('an artist adds up its releases shown: threads, releases, latest reply, latest release', () {
      final cards = index.cards(_none, BgmMusicView.artist, BgmMusicSort.recent, AppLocale.zhCn);
      expect(_ids(cards), [
        1,
        2,
        3,
      ], reason: 'the artist of a release without threads, and one the wall lacks, have no card');
      final alice = cards[0];
      expect(alice.artist!.id, 1);
      expect(alice.count, 4, reason: 'thread 2 is of two of her releases: counted for each, as on the web page');
      expect(alice.releaseCount, 2);
      expect(alice.lastPost, 700);
      expect(alice.date, '2021-05-05');
      expect(alice.name, 'Alice');
      expect(alice.threads, isEmpty);
      expect(cards[1].count, 2);
      expect(cards[1].releaseCount, 1);
      expect(cards[2].name, '卡罗尔', reason: 'the Chinese name when there is no other');
    });

    test('a work: its own date, or its latest release shown when it has none; its name by language', () {
      final cards = index.cards(_none, BgmMusicView.work, BgmMusicSort.recent, AppLocale.zhCn);
      expect(_ids(cards), [100, 200]);
      expect(cards[0].work!.id, 100);
      expect(cards[0].count, 4);
      expect(cards[0].releaseCount, 2);
      expect(cards[0].date, '2010-04-01');
      expect(cards[0].name, '作品甲');
      expect(cards[1].count, 3);
      expect(cards[1].date, '2022-02-02');
      expect(cards[1].name, '遊戲乙', reason: 'zh-CN takes the Taiwan name when there is no Simplified one');
      final en = index.cards(_none, BgmMusicView.work, BgmMusicSort.recent, AppLocale.en);
      expect([for (final c in en) c.name], ['Work A', 'ゲーム']);
    });

    test('only the releases the filters show are added up', () {
      final cards = index.cards(
        const BgmMusicFilter(media: BgmMusicMedia.mv),
        BgmMusicView.artist,
        BgmMusicSort.recent,
        AppLocale.en,
      );
      expect(_ids(cards), [1]);
      expect(cards.single.count, 1);
      expect(cards.single.releaseCount, 1);
      expect(cards.single.date, '2019-01-01');
      final works = index.cards(
        const BgmMusicFilter(role: BgmMusicRole.ost),
        BgmMusicView.work,
        BgmMusicSort.recent,
        AppLocale.en,
      );
      expect(_ids(works), [200]);
      expect(works.single.count, 1);
    });

    test('no unsorted card on these views', () {
      final withUnsorted = _index(
        artists: const [BgmMusicArtist(id: 1, name: 'Alice')],
        releases: [
          _r(10, ar: [1]),
        ],
        threads: [
          _t(1, [10]),
          _t(2, []),
        ],
      );
      expect(_ids(withUnsorted.cards(_none, BgmMusicView.artist, BgmMusicSort.recent, AppLocale.en)), [1]);
      expect(_ids(withUnsorted.cards(_none, BgmMusicView.work, BgmMusicSort.recent, AppLocale.en)), isEmpty);
      expect(_ids(withUnsorted.cards(_none, BgmMusicView.release, BgmMusicSort.recent, AppLocale.en)), [10, 0]);
    });
  });

  group('the orders', () {
    final index = _index(
      releases: [
        _r(1, ja: 'delta', d: '2020-01-01'),
        _r(2, ja: 'Bravo', d: '2022-06-01'),
        _r(3, ja: 'alpha'),
        _r(4, ja: 'charlie', cn: '查理', d: '2020-01-01'),
        _r(5, ja: '2nd', d: '2021-12-31'),
      ],
      threads: [
        _t(11, [1], lp: 50),
        _t(12, [1], lp: 40),
        _t(21, [2], lp: 90),
        _t(31, [3], lp: 90),
        _t(32, [3], lp: 10),
        _t(41, [4], lp: 60),
        _t(42, [4], lp: 60),
        _t(51, [5], lp: 20),
      ],
    );
    List<int> order(BgmMusicSort sort, [AppLocale locale = AppLocale.en]) =>
        _ids(index.cards(_none, BgmMusicView.release, sort, locale));

    test('recent: the latest reply first, equal ones by id', () {
      expect(order(BgmMusicSort.recent), [2, 3, 4, 1, 5]);
    });

    test('date: the latest first, equal ones by id, none last', () {
      expect(order(BgmMusicSort.date), [2, 5, 1, 4, 3]);
    });

    test('count: the most threads first, then the latest reply, then the id', () {
      expect(order(BgmMusicSort.count), [3, 4, 1, 2, 5]);
    });

    test('name: without case, digits before letters; the name of the language asked', () {
      expect(order(BgmMusicSort.name), [5, 3, 2, 4, 1]);
      expect(order(BgmMusicSort.name, AppLocale.zhCn), [
        5,
        3,
        2,
        1,
        4,
      ], reason: '查理 is compared, after the Latin names');
      expect(bgmMusicNameKey('Bravo'), 'bravo');
    });

    test("name: marks, digits, then letters with their accents off, as the browser's collation", () {
      // The order `Intl.Collator('en')` gives these names (tools/coll_check.js prints it), but for 「kagi」, which the
      // browser has between the ASCII marks and the app after them, still before the digits.
      const names = [
        '_underscore',
        '-dash',
        '[bracket]',
        '~tilde',
        '「kagi」',
        '10 years',
        '1st',
        '9 lives',
        'Ångström',
        'año',
        'b side',
        'b_side',
        'B-Side',
        'bside',
        'elan',
        'Élan vital',
        'emu',
        'fox',
        'Ｆull width',
        'isle',
        'İstanbul',
        'oracle',
        'øre',
        'straße',
        'strast',
        'Zebra',
        'zeta',
        'あい',
        '只有中文名',
      ];
      // Given in an order that is neither the expected one nor its reverse, so that a stable sort shows nothing.
      final ids = [for (var i = 0; i < names.length; i++) (i * 7) % names.length + 1];
      final byName = _index(
        releases: [for (final id in ids) _r(id, ja: names[id - 1])],
        threads: [
          for (final id in ids) _t(id, [id], lp: 1000 - id),
        ],
      );
      for (final locale in [AppLocale.en, AppLocale.zhCn]) {
        final cards = byName.cards(_none, BgmMusicView.release, BgmMusicSort.name, locale);
        expect([for (final c in cards) c.name], names, reason: '$locale');
      }
      final artists = _index(
        artists: [for (final id in ids) BgmMusicArtist(id: id, name: names[id - 1])],
        releases: [
          for (final id in ids) _r(id, ar: [id]),
        ],
        threads: [
          for (final id in ids) _t(id, [id]),
        ],
      );
      final cards = artists.cards(_none, BgmMusicView.artist, BgmMusicSort.name, AppLocale.en);
      expect([for (final c in cards) c.name], names);
    });

    test('name: what the key is made of', () {
      expect(bgmMusicNameKey('Élan Vital'), bgmMusicNameKey('elan vital'));
      expect(bgmMusicNameKey('E\u0301lan'), 'elan', reason: 'a mark sent apart from its letter');
      expect(bgmMusicNameKey('ＡＢ１'), 'ab1');
      expect(bgmMusicNameKey('Æon Œuvre Łódź'), bgmMusicNameKey('aeon oeuvre lodz'));
      expect(bgmMusicNameKey('a\u3000b'), bgmMusicNameKey('a b'), reason: 'the ideographic blank is a blank');
      expect(bgmMusicNameKey('星の歌'), '星の歌');
      // Every ASCII mark before every digit, in the browser's order.
      const marks = ' _-,;:!?.\'"()[]{}@*/\\&#%`^+<=>|~\$';
      expect(marks.length, 33);
      for (var i = 0; i < marks.length; i++) {
        expect(bgmMusicNameKey(marks[i]).compareTo(bgmMusicNameKey('0')), lessThan(0), reason: marks[i]);
        if (i > 0) {
          expect(bgmMusicNameKey(marks[i - 1]).compareTo(bgmMusicNameKey(marks[i])), lessThan(0), reason: marks[i]);
        }
      }
      expect(bgmMusicNameKey('・').compareTo(bgmMusicNameKey('0')), lessThan(0));
      expect(bgmMusicNameKey('★').compareTo(bgmMusicNameKey('~')), greaterThan(0));
      expect(bgmMusicNameKey('z').compareTo(bgmMusicNameKey('я')), lessThan(0));
    });

    test('the artists and works views take the same orders', () {
      final agg = _index(
        artists: const [
          BgmMusicArtist(id: 1, name: 'zed'),
          BgmMusicArtist(id: 2, name: 'Amy'),
          BgmMusicArtist(id: 3, name: 'mid'),
        ],
        releases: [
          _r(10, d: '2020-01-01', ar: [1]),
          _r(20, d: '2021-01-01', ar: [2]),
          _r(30, d: '2019-01-01', ar: [3, 2]),
        ],
        threads: [
          _t(1, [10], lp: 9),
          _t(2, [20], lp: 5),
          _t(3, [30], lp: 7),
          _t(4, [30], lp: 1),
        ],
      );
      List<int> by(BgmMusicSort sort) => _ids(agg.cards(_none, BgmMusicView.artist, sort, AppLocale.en));
      expect(by(BgmMusicSort.recent), [1, 2, 3]);
      expect(by(BgmMusicSort.date), [2, 1, 3]);
      expect(by(BgmMusicSort.count), [2, 3, 1]);
      expect(by(BgmMusicSort.name), [2, 3, 1]);
    });
  });

  group('the unsorted card', () {
    final index = _index(
      releases: [
        _r(10, d: '2020-01-01', tg: ['OP'], k: BgmMusicKind.single),
      ],
      threads: [
        _t(1, [10], lp: 5, type: 1),
        _t(2, [], lp: 9, type: 1, s: 'Lost & found'),
        _t(3, [], lp: 7, type: 2, m: BgmMusicMedia.mv, s: 'another one'),
      ],
    );
    List<BgmMusicCard> cards(BgmMusicFilter f) =>
        index.cards(f, BgmMusicView.release, BgmMusicSort.recent, AppLocale.en);

    test('last whatever the order, with the unsorted threads and their latest reply', () {
      for (final sort in BgmMusicSort.values) {
        final list = index.cards(_none, BgmMusicView.release, sort, AppLocale.en);
        expect(_ids(list), [10, 0], reason: '$sort');
        expect(list.last.unsorted, isTrue);
        expect(list.last.count, 2);
        expect(list.last.threads.map((t) => t.tid), [2, 3]);
        expect(list.last.lastPost, 9);
        expect(list.last.name, isEmpty);
      }
    });

    test('not while a role, a source or a year is asked; the kind does not hide it', () {
      expect(_ids(cards(const BgmMusicFilter(role: BgmMusicRole.op))), [10]);
      expect(_ids(cards(const BgmMusicFilter(source: BgmMusicFamily.none))), [10]);
      expect(_ids(cards(const BgmMusicFilter(year: '2020'))), [10]);
      expect(_ids(cards(const BgmMusicFilter(kind: BgmMusicKind.single))), [10, 0]);
      expect(_ids(cards(const BgmMusicFilter(kind: BgmMusicKind.album))), [0], reason: 'as on the web page');
    });

    test('follows the media, the thread type and the search of the titles', () {
      expect(cards(const BgmMusicFilter(media: BgmMusicMedia.mv)).single.threads.map((t) => t.tid), [3]);
      expect(cards(const BgmMusicFilter(type: 1)).last.threads.map((t) => t.tid), [2]);
      expect(cards(const BgmMusicFilter(query: 'LOST found')).single.threads.map((t) => t.tid), [2]);
      expect(cards(const BgmMusicFilter(media: BgmMusicMedia.live)), isEmpty);
      expect(cards(const BgmMusicFilter(query: 'nothing')), isEmpty);
    });

    test('none for a member who gets no unsorted thread', () {
      final plain = _index(
        releases: [_r(10)],
        threads: [
          _t(1, [10]),
        ],
      );
      expect(_ids(plain.cards(_none, BgmMusicView.release, BgmMusicSort.recent, AppLocale.en)), [10]);
      expect(plain.unsortedShown(_none), isEmpty);
    });
  });

  group("the plugin's own script, replayed", () {
    test('a made-up wall of 215 releases over every view, order and filter', () {
      final (states, facets) = _replay('main');
      expect(states, greaterThan(150));
      expect(facets, greaterThan(90));
    });

    test("a wall of plain Latin names: the order by name is the browser's", () {
      final (states, facets) = _replay('ascii');
      expect(states, greaterThan(30));
      expect(facets, greaterThan(3));
    });

    test('the golden files cover every view, order, filter and language', () {
      final states = [
        for (final name in ['main', 'ascii'])
          for (final row in (_json('logic_cards_$name.json')['cards'] as List).cast<List<dynamic>>())
            row[0] as Map<String, dynamic>,
      ];
      Set<Object?> seen(String key) => {for (final st in states) st[key]};
      expect(seen('view'), {'rel', 'art', 'work'});
      expect(seen('sort'), {'recent', 'date', 'count', 'name'});
      expect(seen('lang'), containsAll(['zh-CN', 'zh-TW', 'en']));
      expect(seen('media'), containsAll(['audio', 'mv', 'live']));
      expect(seen('kind'), containsAll(['single', 'album', 'ost', 'live']));
      expect(seen('role'), containsAll(_roleKeys.keys));
      expect(seen('src'), containsAll([for (final f in BgmMusicFamily.values) f.name]));
      expect(seen('type').length, greaterThan(4));
      expect(seen('year').length, greaterThan(8));
      expect(seen('q').length, greaterThan(20));
      // Every rule of the grouping is in the wall: releases behind another one, and unsorted threads.
      final index = BgmMusicIndex(
        decodeBgmMusicWall(File('test/data/bgmmusic/logic_wall_main.json').readAsStringSync())!,
      );
      expect(index.releases.where((e) => e.hidden).length, greaterThan(10));
      expect(index.releases.where((e) => e.versions.length == 3), isNotEmpty);
      expect(index.unsorted.length, greaterThan(10));
      expect(index.releases.where((e) => e.id >= 3000000000), hasLength(6));
    });
  });
}
