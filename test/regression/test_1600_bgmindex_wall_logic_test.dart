/// The rules of the poster wall, ported from the plugin's page (`static/app.js` of bgmindex 1.4.0), without a widget:
///
/// - The title per language: zh-CN cn → tw → ja, zh-TW tw → cn → ja, English en → romaji → ja; the other names under
///   it, each once.
/// - The years: one for a film or a single year, `start - end`, `start - present` for a work without an end date that
///   started less than 200 days ago (never for a film).
/// - The tags: the format and region tags dropped (TAG_SKIP), the first source and audience tag taken apart, the rest
///   genres; a work page's tag goes to its own filter.
/// - The search compares texts without case, blanks, punctuation and symbols, over every name, the title shown and
///   the titles of the threads shown.
/// - Every filter and its counts: each option counts the works every other filter lets through; the genres must all
///   be there; the unsorted threads show only without a filter of the works.
/// - Every order, stable on the subject id as JavaScript's; the seasons and music of a work; the summary per language.
/// - A big wall is indexed on another isolate; the titles the search compares are made once per language and script.
/// - The forum an edit page is opened for (app.js `editUrl`, `canEdit`).
library;

import 'package:flutter_test/flutter_test.dart';
import 'package:tsdm_client/constants/url.dart';
import 'package:tsdm_client/features/bgmindex/models/bgmindex.dart';
import 'package:tsdm_client/features/bgmindex/utils/wall_logic.dart';
import 'package:tsdm_client/i18n/strings.g.dart';

BgmIndexSubject _s(
  int id, {
  String ja = '',
  String cn = '',
  String tw = '',
  String en = '',
  String ro = '',
  String pf = 'TV',
  String d = '',
  String de = '',
  double sc = 0,
  List<String> gn = const [],
  int se = 0,
  bool nsfw = false,
}) => BgmIndexSubject(
  id: id,
  ja: ja,
  cn: cn,
  tw: tw,
  en: en,
  romaji: ro,
  platform: pf,
  date: d,
  dateEnd: de,
  score: sc,
  tags: gn,
  seriesId: se,
  nsfw: nsfw,
);

BgmIndexThread _t(int tid, List<int> sids, {int type = 0, int d = 0, int lp = 0, String s = '', int f = 11}) =>
    BgmIndexThread(tid: tid, fid: f, typeId: type, subject: s, dateline: d, lastPost: lp, sids: sids);

BgmIndexWallIndex _index(List<BgmIndexSubject> subjects, List<BgmIndexThread> threads, {Map<int, List<int>>? series}) =>
    BgmIndexWallIndex(
      BgmIndexWall(
        info: const BgmIndexForumInfo(forum: BgmIndexForum(fid: 10, name: 'A')),
        subjects: {for (final s in subjects) s.id: s},
        threads: threads,
        series: series ?? const {},
      ),
    );

String _title(BgmIndexSubject s) => bgmIndexTitle(s, AppLocale.zhCn);

List<int> _ids(List<BgmIndexCard> cards) => [for (final c in cards) c.subject?.id ?? 0];

void main() {
  group('titles', () {
    final full = _s(1, ja: 'ジャ', cn: '简', tw: '繁', en: 'Eng', ro: 'Romaji');
    test('each language takes its own name first', () {
      expect(bgmIndexTitle(full, AppLocale.zhCn), '简');
      expect(bgmIndexTitle(full, AppLocale.zhTw), '繁');
      expect(bgmIndexTitle(full, AppLocale.en), 'Eng');
    });

    test('then the other Chinese, then the original; English takes the romanized one first', () {
      expect(bgmIndexTitle(_s(1, ja: 'ジャ', tw: '繁'), AppLocale.zhCn), '繁');
      expect(bgmIndexTitle(_s(1, ja: 'ジャ', cn: '简'), AppLocale.zhTw), '简');
      expect(bgmIndexTitle(_s(1, ja: 'ジャ'), AppLocale.zhTw), 'ジャ');
      expect(bgmIndexTitle(_s(1, ja: 'ジャ', ro: 'Romaji', cn: '简'), AppLocale.en), 'Romaji');
      expect(bgmIndexTitle(_s(1, ja: 'ジャ', cn: '简'), AppLocale.en), 'ジャ');
    });

    test('the other names: the original, English (Chinese in English), romanized, each once', () {
      expect(bgmIndexAltNames(full, AppLocale.zhCn), ['ジャ', 'Eng', 'Romaji']);
      expect(bgmIndexAltNames(full, AppLocale.en), ['ジャ', '简', 'Romaji']);
      expect(bgmIndexAltNames(_s(1, ja: 'Same', en: 'Same'), AppLocale.zhCn), isEmpty);
    });
  });

  group('the years', () {
    final now = DateTime.utc(2026, 12, 17);
    String label(BgmIndexSubject s) => bgmIndexYearLabel(s, now: now, present: 'P');

    test('one year for a work within a year, both otherwise, none without a date', () {
      expect(label(_s(1, d: '2022-10-08', de: '2022-12-24')), '2022');
      expect(label(_s(1, d: '2023-09-29', de: '2024-03-22')), '2023 - 2024');
      expect(label(_s(1)), '');
    });

    test('no end date: "present" within 200 days of the start, the year after', () {
      expect(label(_s(1, d: '2026-10-01')), '2026 - P');
      expect(label(_s(1, d: '2026-06-01')), '2026 - P');
      expect(label(_s(1, d: '2026-05-01')), '2026');
      expect(label(_s(1, d: '2020-01-01')), '2020');
    });

    test('a film is one year, even airing or spanning years', () {
      expect(label(_s(1, pf: '剧场版', d: '2026-10-01')), '2026');
      expect(label(_s(1, pf: '剧场版', d: '2023-12-01', de: '2024-01-05')), '2023');
    });
  });

  group('tags', () {
    test('format and region tags dropped, the first source and audience apart, the rest genres', () {
      final tg = bgmIndexTagsOf(['TV', '日本', '漫画改', '音乐', '原创', '少女向', 'GL', '日常', 'R18', '中国香港']);
      expect(tg.genres, ['音乐', '日常']);
      expect(tg.source, '漫画改');
      expect(tg.audience, '少女向');
      expect(tg.all, ['音乐', '日常', '漫画改', '少女向']);
    });

    test("a work page's tag goes to its filter: source, audience, else one more genre", () {
      const f = BgmIndexFilter(genres: ['日常']);
      expect(f.withTag('漫画改').source, '漫画改');
      expect(f.withTag('BL').audience, 'BL');
      expect(f.withTag('音乐').genres, ['日常', '音乐']);
      expect(f.withTag('日常').genres, ['日常']);
    });
  });

  test('the search compares without case, blanks, punctuation or symbols', () {
    expect(bgmIndexNorm('Bocchi the Rock!'), 'bocchitherock');
    expect(bgmIndexNorm('孤独摇滚！ 第二季'), '孤独摇滚第二季');
    expect(bgmIndexNorm('Frieren: Beyond Journey’s End ★'), 'frierenbeyondjourneysend');
  });

  group('filters and counts', () {
    final subjects = [
      _s(1, cn: '甲', d: '2022-01-01', gn: ['漫画改', '音乐', '日常', '少年向'], sc: 7),
      _s(2, cn: '乙', d: '2023-01-01', gn: ['原创', '音乐'], sc: 9),
      _s(3, cn: '丙', en: 'Third', pf: '剧场版', d: '2023-06-01', gn: ['漫画改', '日常'], sc: 8),
      _s(4, cn: '丁', pf: 'OVA', d: '2021-01-01', gn: ['音乐'], sc: 6),
      _s(5, cn: '无帖子', d: '2020-01-01'),
    ];
    final threads = [
      _t(101, [1], type: 1, lp: 50, d: 5, s: '[组] 甲 1080p'),
      _t(102, [1, 3], type: 2, lp: 80, d: 8, s: 'Shared release'),
      _t(103, [2], type: 1, lp: 70, d: 7, s: '乙 BD'),
      _t(104, [4], type: 2, lp: 10, d: 1, s: '丁'),
      _t(105, [], type: 1, lp: 90, d: 9, s: 'Unmatched thread'),
    ];
    final index = _index(subjects, threads);

    test('a thread linked to two subjects is on both posters; a subject without threads is no poster', () {
      expect(index.threadsOf(1).map((t) => t.tid), [101, 102]);
      expect(index.threadsOf(3).map((t) => t.tid), [102]);
      final cards = index.cards(const BgmIndexFilter(), BgmIndexSort.recent, titleOf: _title, nameKey: _title);
      expect(_ids(cards), [1, 3, 2, 4, 0]);
      expect(cards.last.unsorted, isTrue);
      expect(cards.first.lastPost, 80);
    });

    test('the counts of each option apply every other filter', () {
      final facets = index.facets(const BgmIndexFilter(kind: BgmIndexKind.tv), titleOf: _title);
      // The kinds are counted without the kind filter.
      expect(facets.kinds, {BgmIndexKind.tv: 2, BgmIndexKind.movie: 1, BgmIndexKind.ova: 1});
      expect(facets.kindAll, 4);
      // The other counts follow it.
      expect(facets.years, {'2022': 1, '2023': 1});
      expect(facets.sources, {'漫画改': 1, '原创': 1});
      expect(facets.audiences, {'少年向': 1});
      expect(facets.genres, {'音乐': 2, '日常': 1});
      expect(facets.types, {1: 2, 2: 1});
      expect(facets.typeAll, 2);
    });

    group('each filter counts its own options without itself', () {
      // One more work: no date (no year to count, not even an empty one), two threads of the same type (counted once
      // for the work, as app.js keeps a set of types per work), its own source and audience.
      final more = _index(
        [
          ...subjects,
          _s(6, cn: '戊', gn: ['原创', '青年向']),
        ],
        [
          ...threads,
          _t(106, [6], type: 1, lp: 20),
          _t(107, [6], type: 1, lp: 30),
        ],
      );
      for (final (name, filter, own, expected, kindAll)
          in <(String, BgmIndexFilter, Object Function(BgmIndexFacets), Object, int)>[
            // The works of type 2 are 1, 3 and 4; every work still counts for type 1 and type 2.
            ('type', const BgmIndexFilter(type: 2), (f) => f.types, {1: 3, 2: 3}, 3),
            ('year', const BgmIndexFilter(year: '2023'), (f) => f.years, {'2021': 1, '2022': 1, '2023': 2}, 2),
            ('source', const BgmIndexFilter(source: '原创'), (f) => f.sources, {'漫画改': 2, '原创': 2}, 2),
            ('audience', const BgmIndexFilter(audience: '青年向'), (f) => f.audiences, {'少年向': 1, '青年向': 1}, 1),
          ]) {
        test(name, () {
          final facets = more.facets(filter, titleOf: _title);
          expect(own(facets), expected);
          // The other counts follow the filter.
          expect(facets.kindAll, kindAll);
        });
      }
    });

    test('the thread type keeps the works with threads of it, and only those threads', () {
      final cards = index.cards(const BgmIndexFilter(type: 2), BgmIndexSort.recent, titleOf: _title, nameKey: _title);
      expect(_ids(cards), [1, 3, 4]);
      expect(cards.first.threads.map((t) => t.tid), [102]);
    });

    test('genres must all be there; a source or a year hides the unsorted card', () {
      List<int> ids(BgmIndexFilter f) => _ids(index.cards(f, BgmIndexSort.recent, titleOf: _title, nameKey: _title));
      expect(ids(const BgmIndexFilter(genres: ['音乐'])), [1, 2, 4]);
      expect(ids(const BgmIndexFilter(genres: ['音乐', '日常'])), [1]);
      expect(ids(const BgmIndexFilter(source: '漫画改')), [1, 3]);
      expect(ids(const BgmIndexFilter(year: '2023')), [3, 2]);
      expect(ids(const BgmIndexFilter(audience: '少年向')), [1]);
    });

    test('the search looks at the names, the title shown and the threads shown', () {
      List<int> ids(String q, {int type = 0}) => _ids(
        index.cards(
          BgmIndexFilter(query: q, type: type),
          BgmIndexSort.recent,
          titleOf: _title,
          nameKey: _title,
        ),
      );
      expect(ids('third'), [3]);
      expect(ids('shared  RELEASE!'), [1, 3]);
      expect(ids('乙'), [2]);
      expect(ids('1080P'), [1]);
      expect(ids('unmatched'), [0]);
      // A thread of another type is not looked at.
      expect(ids('shared release', type: 1), isEmpty);
    });

    test('every order, equal works staying by id', () {
      List<int> ids(BgmIndexSort sort) => _ids(
        index.cards(const BgmIndexFilter(), sort, titleOf: _title, nameKey: _title),
      ).where((e) => e != 0).toList();
      expect(ids(BgmIndexSort.recent), [1, 3, 2, 4]);
      expect(ids(BgmIndexSort.air), [3, 2, 1, 4]);
      expect(ids(BgmIndexSort.score), [2, 3, 1, 4]);
      // Two threads for 1; one each for the others, by their latest reply.
      expect(ids(BgmIndexSort.count), [1, 3, 2, 4]);
      // The titles compared as they are: 丁 U+4E01, 丙 U+4E19, 乙 U+4E59, 甲 U+7532.
      expect(ids(BgmIndexSort.name), [4, 3, 2, 1]);
      expect(
        _ids(
          index.cards(
            const BgmIndexFilter(),
            BgmIndexSort.name,
            titleOf: _title,
            nameKey: (s) => bgmIndexNameKey(s, AppLocale.en),
          ),
        ).where((e) => e != 0),
        // English: the works without an English name have only their empty key, before "third".
        [1, 2, 4, 3],
      );
    });

    test('English by name: the group of the initial first, a Japanese-only name before the letters', () {
      final idx = _index(
        [
          _s(1, en: 'Zeta'),
          _s(2, ja: 'ぼっち', cn: '孤独'),
          _s(3, en: 'alpha'),
          _s(4, en: '.hack', ro: 'dotto hakku'),
          _s(5, en: '86 Eighty-Six'),
          _s(6, en: 'Beta'),
        ],
        [
          for (var i = 1; i <= 6; i++) _t(100 + i, [i]),
        ],
      );
      expect(
        _ids(
          idx.cards(
            const BgmIndexFilter(),
            BgmIndexSort.name,
            titleOf: _title,
            nameKey: (s) => bgmIndexNameKey(s, AppLocale.en),
          ),
        ),
        // `#` (Japanese only, a digit) before A, B, D (".hack" by its romanized name), Z; in a group by the name.
        [5, 2, 3, 6, 4, 1],
      );
    });

    test('the unsorted threads follow the type and the search only', () {
      expect(index.unsortedShown(const BgmIndexFilter(type: 2)), isEmpty);
      expect(index.unsortedShown(const BgmIndexFilter(type: 1)).map((t) => t.tid), [105]);
      expect(index.unsortedShown(const BgmIndexFilter(kind: BgmIndexKind.tv)), isEmpty);
    });
  });

  group('a work', () {
    test('its seasons: the members the wall knows, "other" ones only with threads or when shown', () {
      final index = _index(
        [
          _s(1, se: 1),
          _s(2, pf: '剧场版', se: 1),
          _s(3, pf: 'PV', se: 1),
          _s(4, pf: 'MV', se: 1),
        ],
        [
          _t(1, [1]),
          _t(2, [4]),
        ],
        series: {
          1: [1, 2, 3, 4, 99],
        },
      );
      expect(index.seasonsOf(index.wall.subjects[1]!).map((s) => s.id), [1, 2, 4]);
      expect(index.seasonsOf(index.wall.subjects[3]!).map((s) => s.id), [1, 2, 3, 4]);
      expect(index.seasonsOf(_s(7)).map((s) => s.id), isEmpty);
    });

    test('its music in the order of the roles, none without a music index', () {
      BgmIndexWallIndex wall(String musicUrl) => BgmIndexWallIndex(
        BgmIndexWall(
          info: const BgmIndexForumInfo(forum: BgmIndexForum(fid: 10, name: 'A')),
          musicUrl: musicUrl,
          music: {
            1: const [
              BgmIndexMusic(rsid: 3, relation: '原声集'),
              BgmIndexMusic(rsid: 4, relation: '未知'),
              BgmIndexMusic(rsid: 1, relation: '片尾曲'),
              BgmIndexMusic(rsid: 2, relation: '片头曲'),
            ],
          },
        ),
      );
      expect(wall('plugin.php?id=bgmmusic').musicOf(1).map((m) => m.rsid), [2, 1, 3, 4]);
      expect(wall('').musicOf(1), isEmpty);
      expect(bgmIndexMusicLink('plugin.php?id=bgmmusic', 'r=7'), '$baseUrl/plugin.php?id=bgmmusic#r=7');
      expect(bgmIndexMusicLink('', 'r=7'), '');
    });

    test('its threads newest first, its types in ascending order', () {
      final threads = [
        _t(1, [1], type: 2, d: 5),
        _t(2, [1], d: 9),
        _t(3, [1], type: 2, d: 7),
      ];
      expect(bgmIndexThreadsNewestFirst(threads).map((t) => t.tid), [2, 3, 1]);
      expect(bgmIndexThreadsNewestFirst(threads, type: 2).map((t) => t.tid), [3, 1]);
      expect(bgmIndexTypeCounts(threads), {0: 1, 2: 2});
    });

    test('its summary in the language, else the Chinese one with the note', () {
      const all = {'cn': '简', 'tw': '繁', 'en': 'Eng'};
      expect(bgmIndexSummaryOf(all, AppLocale.zhCn), (text: '简', fallback: false));
      expect(bgmIndexSummaryOf(all, AppLocale.zhTw), (text: '繁', fallback: false));
      expect(bgmIndexSummaryOf(all, AppLocale.en), (text: 'Eng', fallback: false));
      expect(bgmIndexSummaryOf(const {'tw': '繁'}, AppLocale.zhCn), (text: '繁', fallback: true));
      expect(bgmIndexSummaryOf(const {'cn': '简'}, AppLocale.zhTw), (text: '简', fallback: true));
      expect(bgmIndexSummaryOf(const {'cn': '简'}, AppLocale.en), (text: '简', fallback: true));
      expect(bgmIndexSummaryOf(const {}, AppLocale.en), (text: '', fallback: false));
    });
  });

  group('a big wall', () {
    BgmIndexWall wall(int threads, int subjects) => BgmIndexWall(
      info: const BgmIndexForumInfo(forum: BgmIndexForum(fid: 10, name: 'A')),
      subjects: {for (var i = 1; i <= subjects; i++) i: _s(i, cn: '作品 $i', d: '2020-01-01')},
      threads: [
        for (var i = 0; i < threads; i++) _t(1000 + i, [1 + i % subjects], s: 'Release, number $i!'),
      ],
    );

    test('indexed on another isolate from its size on, the same index', () async {
      bgmIndexIndexesBuiltInIsolate = 0;
      final small = await bgmIndexIndexOf(wall(bgmIndexIsolateThreads - 1, 10));
      expect(bgmIndexIndexesBuiltInIsolate, 0);
      expect(small.threadsOf(1), hasLength(100));
      final big = await bgmIndexIndexOf(wall(5000, 2000));
      expect(bgmIndexIndexesBuiltInIsolate, 1);
      expect(big.subjects, hasLength(2000));
      expect(big.threadsOf(7).map((t) => t.tid), [1006, 3006, 5006]);
      final found = big.cards(
        const BgmIndexFilter(query: 'number 3006'),
        BgmIndexSort.recent,
        titleOf: _title,
        nameKey: _title,
      );
      // Thread 4006 (the 3007th) is of subject 1007.
      expect(_ids(found), [1007]);
    });

    test('each title is made once per language and script, whatever the searches', () {
      final index = BgmIndexWallIndex(wall(200, 100));
      var titles = 0;
      String counted(BgmIndexSubject s) {
        titles++;
        return _title(s);
      }

      // A search matching nothing compares every title, and the counts of the filters compare them again.
      for (final q in ['zz', 'zzz', 'zzzz']) {
        final f = BgmIndexFilter(query: q);
        index
          ..cards(f, BgmIndexSort.recent, titleOf: counted, nameKey: _title, titleKey: 'zh')
          ..facets(f, titleOf: counted, titleKey: 'zh');
      }
      expect(titles, 100);
      index.cards(
        const BgmIndexFilter(query: 'zz'),
        BgmIndexSort.recent,
        titleOf: counted,
        nameKey: _title,
        titleKey: 'en',
      );
      expect(titles, 200, reason: 'another language: made again');
    });
  });

  test('the forum an edit page is opened for', () {
    const info = BgmIndexForumInfo(
      forum: BgmIndexForum(fid: 10, name: 'A'),
      edit: BgmIndexEdit(url: '', fids: [11, 12]),
    );
    expect(bgmIndexEditsForum(info, 11), isTrue);
    expect(bgmIndexEditsForum(info, 13), isFalse);
    expect(bgmIndexEditsForum(null, 11), isFalse);
    // A thread's forum; the wall's when the member edits it; else none, the editor covering every forum edited.
    expect(bgmIndexEditQuery(info, threadFid: 13, wallFid: 11), {'fid': '13'});
    expect(bgmIndexEditQuery(info, wallFid: 11), {'fid': '11'});
    expect(bgmIndexEditQuery(info, wallFid: 10), isEmpty);
    expect(bgmIndexEditQuery(null), isEmpty);
  });
}
