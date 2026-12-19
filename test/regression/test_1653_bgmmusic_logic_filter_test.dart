/// The filters and the search of the music wall, ported from the plugin's page (`static/music.js` of bgmmusic 1.7.0,
/// `relPass` and `facets`):
///
/// - A release shows when one of its threads is of the media and thread type asked, it is not behind a same-name
///   release, and it is of the kind, role, source and year asked; the threads returned are those of the media and type.
/// - The search compares texts without case, blanks, punctuation and symbols (`norm`), over the release's two names,
///   its artists' and works' names (not the romanized one) and the titles of its threads shown.
/// - Unlike the plugin's page, the search folds Simplified and Traditional on both sides once the dictionary is there:
///   either script finds either, in every name and title; what the plugin's page finds is always found; texts folded
///   before the dictionary came are folded again.
/// - The facets: each option counts the releases every other filter lets through; a release counts once for each
///   media and thread type of its threads shown, each of its roles and sources; the year and the kind only when known.
/// - The unsorted threads show unless a role, a source or a year is asked; the filter's own helpers.
library;

import 'dart:io';
import 'dart:math';

import 'package:flutter_test/flutter_test.dart';
import 'package:tsdm_client/features/bgmindex/utils/wall_logic.dart';
import 'package:tsdm_client/features/bgmmusic/models/bgmmusic.dart';
import 'package:tsdm_client/features/bgmmusic/utils/music_logic.dart';
import 'package:tsdm_client/i18n/strings.g.dart';
import 'package:tsdm_client/utils/chinese_display/chinese_converter.dart';
import 'package:tsdm_client/utils/chinese_display/chinese_display.dart';
import 'package:tsdm_client/utils/local_filter.dart';

/// The dictionary the app ships.
ChineseConverter _t2s() => ChineseConverter.parse(File(chineseDisplayT2sAsset).readAsStringSync());

BgmMusicThread _t(
  int tid,
  List<int> sids, {
  int lp = 0,
  int type = 0,
  String s = '',
  BgmMusicMedia m = BgmMusicMedia.audio,
}) => BgmMusicThread(tid: tid, fid: 2, typeId: type, subject: s, lastPost: lp, media: m, sids: sids);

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

/// The ids of the releases [f] shows.
List<int> _shown(BgmMusicIndex index, BgmMusicFilter f, {BgmMusicFacet? skip}) => [
  for (final e in index.releases)
    if (index.pass(e, f, skip: skip) != null) e.id,
];

List<int> _found(BgmMusicIndex index, String query) => _shown(index, BgmMusicFilter(query: query));

void main() {
  setUp(ChineseDisplay.instance.useConverters);
  tearDown(ChineseDisplay.instance.useConverters);

  test('what the search compares: lower case, no blanks, punctuation or symbols', () {
    expect(bgmMusicNorm('Bocchi the Rock!'), 'bocchitherock');
    expect(bgmMusicNorm('  Star☆Light ～ (Remix) [24bit/96kHz]  '), 'starlightremix24bit96khz');
    expect(bgmMusicNorm('【自购】示例单曲・ＡＢＣ｜１'), '自购示例单曲ａｂｃ１');
    expect(bgmMusicNorm("a|b+c=d\$e^f`g~h<i>j\t\n k'l\"m"), 'abcdefghijklm');
    expect(bgmMusicNorm('!!!'), isEmpty);
    expect(bgmMusicNorm(''), isEmpty);
    expect(bgmMusicYear('2020-05-01'), '2020');
    expect(bgmMusicYear(''), isEmpty);
  });

  test('the quick way of normalizing gives what the expression gives, for every character', () {
    // `bgmMusicNorm` decides by itself for ASCII, Chinese characters, kana and the CJK brackets; the anime index's
    // `bgmIndexNorm` is the plugin's expression as it is.
    final differing = <String>[];
    for (var c = 0; c <= 0xffff; c++) {
      for (final text in [String.fromCharCode(c), 'A${String.fromCharCode(c)}b', '「${String.fromCharCode(c)}」 x']) {
        if (bgmMusicNorm(text) != bgmIndexNorm(text)) {
          differing.add('U+${c.toRadixString(16)} in ${text.codeUnits}');
        }
      }
    }
    expect(differing, isEmpty);
    final random = Random(1653);
    const alphabet = 'aZ9 _-!~|\t\n【】「」『』（）・ー、。々〆ほしカナ星光樓层ＡＢ１｜☆♪é😀\u00a0\u3000';
    final runes = alphabet.runes.toList();
    for (var i = 0; i < 20000; i++) {
      final text = String.fromCharCodes([
        for (var n = random.nextInt(12); n > 0; n--) runes[random.nextInt(runes.length)],
      ]);
      expect(bgmMusicNorm(text), bgmIndexNorm(text), reason: '${text.runes.toList()}');
    }
    expect(bgmMusicNorm('【自購】Star・Light ～ハルカ～ [FLAC]'), '自購starlightハルカflac');
    expect(bgmMusicNorm('plain'), 'plain');
    expect(bgmMusicNorm('MiXed 123'), 'mixed123');
  });

  group('the filters', () {
    const works = [
      BgmMusicWork(id: 100, type: 2),
      BgmMusicWork(id: 200, type: 4),
    ];
    final index = _index(
      works: works,
      releases: [
        _r(10, d: '2020-05-01', k: BgmMusicKind.single, tg: ['OP'], w: [(100, '片头曲')]),
        _r(20, d: '2021-01-01', k: BgmMusicKind.album, w: [(200, '原声集')]),
        _r(30, d: '2020-12-31', k: BgmMusicKind.ost, tg: ['ED', 'OST']),
        _r(40, type: 6),
        _r(50, d: '2020-01-01', k: BgmMusicKind.single),
      ],
      threads: [
        _t(1, [10], type: 1),
        _t(2, [10], type: 2, m: BgmMusicMedia.mv),
        _t(3, [20], type: 1),
        _t(4, [30], type: 2),
        _t(5, [40], type: 3, m: BgmMusicMedia.live),
        _t(6, [30], type: 1, m: BgmMusicMedia.live),
      ],
    );

    test('nothing asked: every release with a thread', () {
      expect(_shown(index, const BgmMusicFilter()), [10, 20, 30, 40]);
      expect(index.pass(index.entry(50)!, const BgmMusicFilter()), isNull);
      expect(index.pass(index.entry(10)!, const BgmMusicFilter())!.map((t) => t.tid), [1, 2]);
    });

    test('the media: a thread of it, and only those threads', () {
      expect(_shown(index, const BgmMusicFilter(media: BgmMusicMedia.audio)), [10, 20, 30]);
      expect(_shown(index, const BgmMusicFilter(media: BgmMusicMedia.mv)), [10]);
      expect(_shown(index, const BgmMusicFilter(media: BgmMusicMedia.live)), [30, 40]);
      final ts = index.pass(index.entry(10)!, const BgmMusicFilter(media: BgmMusicMedia.mv))!;
      expect(ts.map((t) => t.tid), [2]);
    });

    test('the thread type; with the media, one thread must be of both', () {
      expect(_shown(index, const BgmMusicFilter(type: 1)), [10, 20, 30]);
      expect(_shown(index, const BgmMusicFilter(type: 2)), [10, 30]);
      expect(_shown(index, const BgmMusicFilter(type: 9)), isEmpty);
      expect(_shown(index, const BgmMusicFilter(type: 1, media: BgmMusicMedia.mv)), isEmpty);
      expect(_shown(index, const BgmMusicFilter(type: 1, media: BgmMusicMedia.live)), [30]);
      expect(index.pass(index.entry(30)!, const BgmMusicFilter(type: 1))!.map((t) => t.tid), [6]);
    });

    test('the kind, the role, the source, the year', () {
      expect(_shown(index, const BgmMusicFilter(kind: BgmMusicKind.single)), [10]);
      expect(_shown(index, const BgmMusicFilter(kind: BgmMusicKind.ost)), [30]);
      expect(_shown(index, const BgmMusicFilter(kind: BgmMusicKind.live)), isEmpty, reason: 'the kind, not the role');
      expect(_shown(index, const BgmMusicFilter(kind: BgmMusicKind.none)), [10, 20, 30, 40], reason: 'no kind asked');
      expect(_shown(index, const BgmMusicFilter(role: BgmMusicRole.op)), [10]);
      expect(_shown(index, const BgmMusicFilter(role: BgmMusicRole.ost)), [20, 30]);
      expect(_shown(index, const BgmMusicFilter(role: BgmMusicRole.live)), [40]);
      expect(_shown(index, const BgmMusicFilter(role: BgmMusicRole.theme)), isEmpty);
      expect(_shown(index, const BgmMusicFilter(source: BgmMusicFamily.anime)), [10]);
      expect(_shown(index, const BgmMusicFilter(source: BgmMusicFamily.game)), [20]);
      expect(_shown(index, const BgmMusicFilter(source: BgmMusicFamily.none)), [30]);
      expect(_shown(index, const BgmMusicFilter(source: BgmMusicFamily.live)), [40]);
      expect(_shown(index, const BgmMusicFilter(year: '2020')), [10, 30]);
      expect(_shown(index, const BgmMusicFilter(year: '2021')), [20]);
      expect(_shown(index, const BgmMusicFilter(year: '202')), isEmpty, reason: 'the whole year');
    });

    test('every filter at once', () {
      const f = BgmMusicFilter(
        media: BgmMusicMedia.audio,
        kind: BgmMusicKind.ost,
        role: BgmMusicRole.ed,
        source: BgmMusicFamily.none,
        type: 2,
        year: '2020',
      );
      expect(_shown(index, f), [30]);
      expect(_shown(index, f.copyWith(type: 1)), isEmpty);
      expect(_shown(index, f.copyWith(year: '2021')), isEmpty);
    });

    test('a filter skipped is not applied; the others still are', () {
      const f = BgmMusicFilter(media: BgmMusicMedia.mv, kind: BgmMusicKind.album, type: 1, year: '2021');
      expect(_shown(index, f), isEmpty);
      expect(_shown(index, f, skip: BgmMusicFacet.media), [20]);
      expect(_shown(index, const BgmMusicFilter(media: BgmMusicMedia.mv, type: 1), skip: BgmMusicFacet.type), [10]);
      expect(_shown(index, const BgmMusicFilter(kind: BgmMusicKind.album, type: 2), skip: BgmMusicFacet.kind), [
        10,
        30,
      ]);
      expect(_shown(index, const BgmMusicFilter(role: BgmMusicRole.op, type: 1), skip: BgmMusicFacet.role), [
        10,
        20,
        30,
      ]);
      expect(
        _shown(
          index,
          const BgmMusicFilter(source: BgmMusicFamily.game, year: '2020'),
          skip: BgmMusicFacet.source,
        ),
        [10, 30],
      );
      expect(
        _shown(
          index,
          const BgmMusicFilter(year: '1999', kind: BgmMusicKind.single),
          skip: BgmMusicFacet.year,
        ),
        [10],
      );
      final ts = index.pass(
        index.entry(10)!,
        const BgmMusicFilter(media: BgmMusicMedia.mv, type: 1),
        skip: BgmMusicFacet.media,
      )!;
      expect(ts.map((t) => t.tid), [1], reason: 'the media skipped, the type still filters the threads');
    });

    test('a version behind a same-name release never shows, whatever is skipped', () {
      final grouped = _index(
        artists: const [BgmMusicArtist(id: 1, name: 'Alice')],
        releases: [
          _r(10, ja: 'Same', ar: [1], k: BgmMusicKind.single),
          _r(11, ja: 'same!', ar: [1], k: BgmMusicKind.single, d: '2020-01-01'),
        ],
        threads: [
          _t(1, [10]),
          _t(2, [10]),
          _t(3, [11], m: BgmMusicMedia.mv),
        ],
      );
      expect(_shown(grouped, const BgmMusicFilter()), [10]);
      for (final skip in BgmMusicFacet.values) {
        expect(_shown(grouped, const BgmMusicFilter(), skip: skip), [10], reason: '$skip');
      }
      expect(_shown(grouped, const BgmMusicFilter(media: BgmMusicMedia.mv)), [10], reason: "by its version's thread");
      expect(_shown(grouped, const BgmMusicFilter(year: '2020')), isEmpty, reason: 'the main release has its own date');
    });
  });

  group('the search', () {
    final index = _index(
      artists: const [
        BgmMusicArtist(id: 1, name: 'Alice Band', cn: '爱丽丝乐队'),
        BgmMusicArtist(id: 2, name: 'Bob'),
      ],
      works: const [
        BgmMusicWork(id: 100, type: 2, ja: 'ほしのうた', cn: '星之歌', tw: '星星之歌', en: 'Song of Stars', romaji: 'Hoshi no Uta'),
      ],
      releases: [
        _r(10, ja: 'Star Light!', cn: '星光', ar: [1], tg: ['Vocaloid']),
        _r(20, ja: 'ミライ', ar: [2], w: [(100, '片头曲')]),
        _r(30, ja: 'Third'),
      ],
      threads: [
        _t(1, [10], s: '[Hi-Res] First post', type: 1),
        _t(2, [20], s: '【自购】Second / FLAC', type: 1),
        _t(3, [30], s: 'Third post (MV)', type: 2, m: BgmMusicMedia.mv),
        _t(4, [30], s: 'Third again', type: 1),
        _t(5, [], s: 'Lost Star'),
      ],
    );

    test('the names of the release, without case, blanks or punctuation', () {
      expect(_found(index, 'star light'), [10]);
      expect(_found(index, 'STARLIGHT'), [10]);
      expect(_found(index, 's-t-a-r l.i.g.h.t!'), [10]);
      expect(_found(index, '星光'), [10]);
      expect(_found(index, 'ミライ'), [20]);
      expect(_found(index, 'third'), [30]);
      expect(_found(index, 'nothing'), isEmpty);
    });

    test("its artists' names and its works' names, but not the romanized one nor the tags", () {
      expect(_found(index, 'alice'), [10]);
      expect(_found(index, '乐队'), [10]);
      expect(_found(index, 'bob'), [20]);
      expect(_found(index, 'ほしの'), [20]);
      expect(_found(index, '星之歌'), [20]);
      expect(_found(index, '星星'), [20]);
      expect(_found(index, 'song of stars'), [20]);
      expect(_found(index, 'hoshi'), isEmpty);
      expect(_found(index, 'vocaloid'), isEmpty);
      expect(_found(index, '片头曲'), isEmpty);
    });

    test('the names are one run, as on the web page: a search may span two of them', () {
      expect(_found(index, 'light星'), [10], reason: 'the end of the original name and the start of the Chinese one');
      expect(_found(index, '星光alice'), [10]);
    });

    test('the titles of the threads shown; every thread of the media and type comes back', () {
      expect(_found(index, 'hi res'), [10]);
      expect(_found(index, '自购'), [20]);
      expect(_found(index, 'flac'), [20]);
      final byTitle = index.pass(index.entry(30)!, const BgmMusicFilter(query: 'again'))!;
      expect(byTitle.map((t) => t.tid), [3, 4], reason: 'the release shows with all its threads');
      expect(
        _shown(index, const BgmMusicFilter(query: 'again', media: BgmMusicMedia.mv)),
        isEmpty,
        reason: 'the title of a thread the media hides is not searched',
      );
      expect(_shown(index, const BgmMusicFilter(query: 'third', media: BgmMusicMedia.mv)), [30]);
      expect(_shown(index, const BgmMusicFilter(query: '(mv)', type: 1)), isEmpty);
      expect(_shown(index, const BgmMusicFilter(query: '(mv)', type: 1), skip: BgmMusicFacet.type), [30]);
    });

    test('a search of blanks or marks alone is no search', () {
      expect(_found(index, '   '), [10, 20, 30]);
      expect(_found(index, '!!! ~'), [10, 20, 30]);
      expect(const BgmMusicFilter(query: '   ').isEmpty, isTrue);
    });

    test('a query made once serves many releases', () {
      final q = bgmMusicQueryOf('  STAR ');
      expect(q, (raw: 'star', folded: 'star'));
      expect(
        [
          for (final e in index.releases)
            if (index.pass(e, const BgmMusicFilter(), query: q) != null) e.id,
        ],
        [10, 20],
        reason: 'the query given is the one compared, whatever the filter says',
      );
    });
  });

  group('Simplified and Traditional', () {
    BgmMusicIndex build() => _index(
      artists: const [
        BgmMusicArtist(id: 1, name: 'Alice', cn: '愛麗絲樂隊'),
        BgmMusicArtist(id: 2, name: 'ボブ', cn: '鲍勃乐队'),
      ],
      works: const [
        BgmMusicWork(id: 100, type: 2, ja: 'アニメ', cn: '轻音少女', tw: '輕音部'),
      ],
      releases: [
        _r(10, ja: 'ほしの歌', cn: '樓層書籤', ar: [1]),
        _r(20, ja: 'Second', cn: '楼层书签', ar: [2]),
        _r(30, ja: 'Third', w: [(100, '片头曲')]),
        _r(40, ja: 'Fourth'),
        _r(50, ja: 'Fifth'),
      ],
      threads: [
        _t(1, [10], s: 'one'),
        _t(2, [20], s: 'two'),
        _t(3, [30], s: 'three'),
        _t(4, [40], s: '【自購】發燒音樂 FLAC'),
        _t(5, [50], s: '【自購】ハルカ 專輯'),
        _t(6, [], s: '未歸類的專輯'),
        _t(7, [40], s: '进击的巨人 の 原声集'),
      ],
    );

    test('without the dictionary a text is found as it is written only, as on the web page', () {
      final index = build();
      expect(_found(index, '樓層書籤'), [10]);
      expect(_found(index, '楼层书签'), [20]);
      expect(_found(index, '发烧'), isEmpty);
      expect(bgmMusicQueryOf('樓層 書籤!'), (raw: '樓層書籤', folded: '樓層書籤'));
    });

    test('with it, either script finds either: release names', () {
      ChineseDisplay.instance.useConverters(t2s: _t2s());
      final index = build();
      expect(bgmMusicQueryOf('樓層 書籤!'), (raw: '樓層書籤', folded: '楼层书签'));
      expect(_found(index, '樓層書籤'), [10, 20], reason: 'typed Traditional');
      expect(_found(index, '楼层书签'), [10, 20], reason: 'typed Simplified');
      expect(_found(index, '书签'), [10, 20]);
      expect(
        foldForSearch('ほしの歌樓層書籤'),
        'ほしの歌樓層書籤',
        reason: 'the converter leaves a text with kana alone: each name has to be folded by itself',
      );
    });

    test("artists' and works' names", () {
      ChineseDisplay.instance.useConverters(t2s: _t2s());
      final index = build();
      expect(_found(index, '爱丽丝乐队'), [10]);
      expect(_found(index, '愛麗絲'), [10]);
      expect(_found(index, '樂隊'), [10, 20], reason: 'typed Traditional, one written Simplified beside a kana name');
      expect(_found(index, '乐队'), [10, 20]);
      expect(_found(index, '輕音少女'), [30]);
      expect(_found(index, '轻音部'), [30]);
    });

    test('thread titles, the unsorted ones too', () {
      ChineseDisplay.instance.useConverters(t2s: _t2s());
      final index = build();
      expect(_found(index, '发烧音乐'), [40]);
      expect(_found(index, '發燒音樂'), [40]);
      expect(_found(index, '自购'), [40, 50], reason: 'a title holding kana is folded around its kana');
      expect(_found(index, '自購'), [40, 50], reason: 'what the web page finds is always found');
      expect(_found(index, '專輯'), [50]);
      expect(index.unsortedShown(const BgmMusicFilter(query: '未归类的专辑')).map((t) => t.tid), [6]);
      expect(index.unsortedShown(const BgmMusicFilter(query: '未歸類')).map((t) => t.tid), [6]);
      final cards = index.cards(
        const BgmMusicFilter(query: '专辑'),
        BgmMusicView.release,
        BgmMusicSort.recent,
        AppLocale.zhCn,
      );
      expect([for (final c in cards) c.id], [50, 0], reason: "release 50's title holds kana, and the unsorted card");
    });

    test('a text holding kana is folded around the kana, on both sides', () {
      ChineseDisplay.instance.useConverters(t2s: _t2s());
      final index = build();
      // The converter takes a text with one kana for Japanese and leaves all of it alone; music titles are full of
      // Japanese song names beside Chinese words.
      expect(foldForSearch('自購ハルカ專輯'), '自購ハルカ專輯');
      expect(bgmMusicQueryOf('自購 ハルカ 專輯'), (raw: '自購ハルカ專輯', folded: '自购ハルカ专辑'));
      expect(bgmMusicQueryOf('ハルカ'), (raw: 'ハルカ', folded: 'ハルカ'));
      expect(bgmMusicQueryOf('ｶﾞ專輯ー'), (raw: 'ｶﾞ專輯ー', folded: 'ｶﾞ专辑ー'), reason: 'half-width kana too');
      expect(_found(index, '专辑'), [50], reason: 'a Traditional title with kana, typed Simplified');
      expect(_found(index, 'ハルカ专辑'), [50], reason: 'the kana typed with it');
      expect(_found(index, 'ハルカ 專輯'), [50]);
      expect(_found(index, '進擊的巨人 の'), [40], reason: 'a query with kana, typed Traditional, a Simplified title');
      expect(_found(index, '進擊的巨人の原聲集'), [40]);
      expect(_found(index, '进击的巨人の'), [40]);
      expect(_found(index, 'ハルカ发烧'), isEmpty, reason: 'still one run: nothing found across two titles');
    });

    test('the dictionary arriving after a first search: the texts are folded again', () {
      final index = build();
      expect(_found(index, '楼层书签'), [20]);
      expect(_found(index, '发烧音乐'), isEmpty);
      expect(index.facets(const BgmMusicFilter(query: '楼层书签')).mediaAll, 1);
      ChineseDisplay.instance.useConverters(t2s: _t2s());
      expect(_found(index, '楼层书签'), [10, 20]);
      expect(_found(index, '发烧音乐'), [40]);
      expect(index.facets(const BgmMusicFilter(query: '楼层书签')).mediaAll, 2);
      // And gone again (only a test takes it away): as written only.
      ChineseDisplay.instance.useConverters();
      expect(_found(index, '楼层书签'), [20]);
      expect(_found(index, '發燒音樂'), [40]);
    });

    testWidgets('the dictionary of the app, loaded as the search loads it', (tester) async {
      final index = build();
      expect(ChineseDisplay.instance.isReady(ChineseDisplayMode.simplified), isFalse);
      await tester.runAsync(ensureSearchFolding);
      expect(ChineseDisplay.instance.isReady(ChineseDisplayMode.simplified), isTrue);
      expect(_found(index, '樓層書籤'), [10, 20]);
    });
  });

  group('the facets', () {
    const works = [
      BgmMusicWork(id: 100, type: 2),
      BgmMusicWork(id: 200, type: 4),
    ];
    final index = _index(
      works: works,
      releases: [
        _r(
          10,
          ja: 'Alpha',
          d: '2020-05-01',
          k: BgmMusicKind.single,
          tg: ['OP', 'Single'],
          w: [(100, '片头曲'), (200, '')],
        ),
        _r(20, ja: 'Beta', d: '2021-01-01', k: BgmMusicKind.album, w: [(200, '原声集')]),
        _r(30, ja: 'Gamma', k: BgmMusicKind.single, tg: ['OP']),
        _r(40, ja: 'Delta', d: '2020-07-07'),
        _r(50, ja: 'No threads', d: '1999-01-01', k: BgmMusicKind.ost, tg: ['ED']),
      ],
      threads: [
        _t(1, [10], type: 1),
        _t(2, [10], type: 1),
        _t(3, [10], type: 2, m: BgmMusicMedia.mv),
        _t(4, [20], type: 2),
        _t(5, [30], type: 3, m: BgmMusicMedia.live),
        _t(6, [40]),
        _t(7, [], type: 9, m: BgmMusicMedia.mv),
      ],
    );

    test('nothing asked: every release once per media, type, role and source it has', () {
      final f = index.facets(const BgmMusicFilter());
      expect(f.mediaAll, 4);
      expect(f.media, {BgmMusicMedia.audio: 3, BgmMusicMedia.mv: 1, BgmMusicMedia.live: 1});
      expect(f.typeAll, 4);
      expect(f.types, {1: 1, 2: 2, 3: 1, 0: 1}, reason: 'two threads of one type are one release; no unsorted thread');
      expect(f.kinds, {BgmMusicKind.single: 2, BgmMusicKind.album: 1}, reason: 'an unknown kind is not counted');
      expect(f.roles, {BgmMusicRole.op: 2, BgmMusicRole.single: 1, BgmMusicRole.ost: 1});
      expect(f.sources, {BgmMusicFamily.anime: 1, BgmMusicFamily.game: 2, BgmMusicFamily.none: 2});
      expect(f.years, {'2020': 2, '2021': 1}, reason: 'a release without a date is in no year');
      expect(f.yearsLatestFirst, ['2021', '2020']);
    });

    test('each count is with every other filter applied, its own left out', () {
      final f = index.facets(const BgmMusicFilter(media: BgmMusicMedia.audio, kind: BgmMusicKind.single, year: '2020'));
      expect(f.mediaAll, 1);
      expect(f.media, {BgmMusicMedia.audio: 1, BgmMusicMedia.mv: 1}, reason: 'the other media of the releases shown');
      expect(f.kinds, {BgmMusicKind.single: 1}, reason: 'the releases of 2020 with an audio thread, by kind');
      expect(f.years, {'2020': 1}, reason: 'the singles with an audio thread, by year: Gamma has none');
      expect(f.roles, {BgmMusicRole.op: 1, BgmMusicRole.single: 1});
      expect(f.sources, {BgmMusicFamily.anime: 1, BgmMusicFamily.game: 1});
      expect(f.typeAll, 1);
      expect(f.types, {1: 1}, reason: 'the threads the media shows');
    });

    test('the thread types follow the media, the media the thread type', () {
      final byType = index.facets(const BgmMusicFilter(type: 2));
      expect(byType.media, {BgmMusicMedia.mv: 1, BgmMusicMedia.audio: 1});
      expect(byType.mediaAll, 2);
      expect(byType.types, {1: 1, 2: 2, 3: 1, 0: 1});
      expect(byType.typeAll, 4);
      final byMedia = index.facets(const BgmMusicFilter(media: BgmMusicMedia.mv));
      expect(byMedia.types, {2: 1});
      expect(byMedia.typeAll, 1);
      expect(byMedia.mediaAll, 4);
    });

    test('the role, the source and the search', () {
      final byRole = index.facets(const BgmMusicFilter(role: BgmMusicRole.ost));
      expect(byRole.roles, {BgmMusicRole.op: 2, BgmMusicRole.single: 1, BgmMusicRole.ost: 1});
      expect(byRole.sources, {BgmMusicFamily.game: 1});
      expect(byRole.kinds, {BgmMusicKind.album: 1});
      final bySource = index.facets(const BgmMusicFilter(source: BgmMusicFamily.none));
      expect(bySource.sources, {BgmMusicFamily.anime: 1, BgmMusicFamily.game: 2, BgmMusicFamily.none: 2});
      expect(bySource.roles, {BgmMusicRole.op: 1});
      expect(bySource.years, {'2020': 1});
      final searched = index.facets(const BgmMusicFilter(query: 'alpha'));
      expect(searched.mediaAll, 1);
      expect(searched.kinds, {BgmMusicKind.single: 1});
      expect(searched.years, {'2020': 1});
      expect(index.facets(const BgmMusicFilter(query: 'nothing')).mediaAll, 0);
      expect(index.facets(const BgmMusicFilter(query: 'nothing')).years, isEmpty);
    });
  });

  group('the unsorted threads', () {
    final index = _index(
      releases: [_r(10)],
      threads: [
        _t(1, [10]),
        _t(2, [], type: 1, s: 'Lost & found'),
        _t(3, [], type: 2, m: BgmMusicMedia.mv, s: 'Another'),
      ],
    );

    test('all of them without a filter; by media, thread type and title', () {
      expect(index.unsortedShown(const BgmMusicFilter()).map((t) => t.tid), [2, 3]);
      expect(index.unsortedShown(const BgmMusicFilter(media: BgmMusicMedia.mv)).map((t) => t.tid), [3]);
      expect(index.unsortedShown(const BgmMusicFilter(type: 1)).map((t) => t.tid), [2]);
      expect(index.unsortedShown(const BgmMusicFilter(query: 'lost+found')).map((t) => t.tid), [2]);
      expect(index.unsortedShown(const BgmMusicFilter(query: 'release')), isEmpty);
      expect(index.unsortedShown(const BgmMusicFilter(kind: BgmMusicKind.album)).map((t) => t.tid), [2, 3]);
    });

    test('none while a role, a source or a year is asked', () {
      expect(index.unsortedShown(const BgmMusicFilter(role: BgmMusicRole.op)), isEmpty);
      expect(index.unsortedShown(const BgmMusicFilter(source: BgmMusicFamily.anime)), isEmpty);
      expect(index.unsortedShown(const BgmMusicFilter(year: '2020')), isEmpty);
    });
  });

  group('the filter itself', () {
    test('empty when nothing filters', () {
      expect(const BgmMusicFilter().isEmpty, isTrue);
      expect(const BgmMusicFilter(kind: BgmMusicKind.none).isEmpty, isTrue);
      for (final f in const [
        BgmMusicFilter(media: BgmMusicMedia.audio),
        BgmMusicFilter(kind: BgmMusicKind.single),
        BgmMusicFilter(role: BgmMusicRole.op),
        BgmMusicFilter(source: BgmMusicFamily.none),
        BgmMusicFilter(type: 1),
        BgmMusicFilter(year: '2020'),
        BgmMusicFilter(query: 'a'),
      ]) {
        expect(f.isEmpty, isFalse);
      }
      expect(const BgmMusicFilter(kind: BgmMusicKind.single, media: BgmMusicMedia.mv, type: 1).showsUnsorted, isTrue);
    });

    test('a copy changes what is given, clears what is asked, keeps the rest', () {
      const f = BgmMusicFilter(
        media: BgmMusicMedia.mv,
        kind: BgmMusicKind.album,
        role: BgmMusicRole.ed,
        source: BgmMusicFamily.game,
        type: 3,
        year: '2020',
        query: 'q',
      );
      final same = f.copyWith();
      expect(
        (same.media, same.kind, same.role, same.source, same.type, same.year, same.query),
        (BgmMusicMedia.mv, BgmMusicKind.album, BgmMusicRole.ed, BgmMusicFamily.game, 3, '2020', 'q'),
      );
      final changed = f.copyWith(
        media: BgmMusicMedia.live,
        kind: BgmMusicKind.ost,
        role: BgmMusicRole.op,
        source: BgmMusicFamily.anime,
        type: 0,
        year: '',
        query: '',
      );
      expect(
        (changed.media, changed.kind, changed.role, changed.source, changed.type, changed.year, changed.query),
        (BgmMusicMedia.live, BgmMusicKind.ost, BgmMusicRole.op, BgmMusicFamily.anime, 0, '', ''),
      );
      final cleared = f.copyWith(clearMedia: true, clearKind: true, clearRole: true, clearSource: true);
      expect((cleared.media, cleared.kind, cleared.role, cleared.source), (null, null, null, null));
      expect((cleared.type, cleared.year, cleared.query), (3, '2020', 'q'));
    });
  });
}
