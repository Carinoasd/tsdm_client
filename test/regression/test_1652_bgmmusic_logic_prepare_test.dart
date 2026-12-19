/// The music wall prepared for showing (`BgmMusicIndex`), ported from the plugin's page (`static/music.js` of bgmmusic
/// 1.7.0, `prepare`):
///
/// - The releases by ascending id (ten-digit ids too); the threads of each as the plugin ordered them, each once; the
///   media of those threads; the latest reply; the threads linked to nothing are the unsorted ones.
/// - The family of a work: an anime or a game by its type, else by its platform (a drama, a concert, a film for the
///   rest).
/// - The roles of a release from its tags and from its relation to each work; a real-world subject is always "live".
/// - Its sources: the family of each work; "none" for music made for no work, "live" for a real-world subject made for
///   none; works, artists and albums the wall does not have are left out.
/// - The same-name singles of one first artist are one card: the one with the most threads (the earliest date, then
///   the lowest id among equals) stands for the others and takes their threads, each once.
/// - A big wall is prepared on another isolate, and searched afterwards as any other.
/// - The enums are the keys of the i18n labels, in the plugin's order.
library;

import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:tsdm_client/features/bgmmusic/models/bgmmusic.dart';
import 'package:tsdm_client/features/bgmmusic/utils/music_logic.dart';
import 'package:tsdm_client/i18n/strings.g.dart';
import 'package:tsdm_client/utils/chinese_display/chinese_display.dart';

BgmMusicThread _t(int tid, List<int> sids, {int lp = 0, BgmMusicMedia m = BgmMusicMedia.audio, String s = ''}) =>
    BgmMusicThread(tid: tid, fid: 2, subject: s, lastPost: lp, media: m, sids: sids);

BgmMusicRelease _r(
  int id, {
  String ja = '',
  String d = '',
  int type = 3,
  List<int> ar = const [],
  List<(int, String)> w = const [],
  List<String> tg = const [],
  BgmMusicKind k = BgmMusicKind.none,
  List<int> within = const [],
}) => BgmMusicRelease(
  id: id,
  type: type,
  ja: ja.isEmpty ? 'release $id' : ja,
  date: d,
  tags: tg,
  artists: ar,
  works: [for (final (sid, relation) in w) BgmMusicWorkLink(sid: sid, relation: relation)],
  kind: k,
  within: within,
);

BgmMusicWall _wall({
  required List<BgmMusicRelease> releases,
  required List<BgmMusicThread> threads,
  List<BgmMusicArtist> artists = const [],
  List<BgmMusicWork> works = const [],
}) => BgmMusicWall(
  info: const BgmMusicWallInfo(),
  threads: threads,
  releases: {for (final r in releases) r.id: r},
  artists: {for (final a in artists) a.id: a},
  works: {for (final w in works) w.id: w},
);

BgmMusicIndex _index({
  required List<BgmMusicRelease> releases,
  required List<BgmMusicThread> threads,
  List<BgmMusicArtist> artists = const [],
  List<BgmMusicWork> works = const [],
}) => BgmMusicIndex(_wall(releases: releases, threads: threads, artists: artists, works: works));

List<int> _tids(BgmMusicEntry e) => [for (final t in e.threads) t.tid];

void main() {
  setUp(ChineseDisplay.instance.useConverters);

  group('the threads of the releases', () {
    final index = _index(
      releases: [_r(3000000017), _r(30), _r(10), _r(20)],
      threads: [
        _t(1, [10], lp: 900),
        _t(2, [30, 10], lp: 800, m: BgmMusicMedia.mv),
        _t(3, [], lp: 700),
        _t(4, [10, 10, 77], lp: 600),
        _t(5, [3000000017], lp: 500, m: BgmMusicMedia.live),
        _t(6, [77], lp: 400),
      ],
    );

    test('the releases by ascending id, ten digits and all', () {
      expect(index.releases.map((e) => e.id), [10, 20, 30, 3000000017]);
      expect(index.entry(3000000017)!.release.id, 3000000017);
      expect(index.entry(77), isNull);
    });

    test("each release has its threads in the plugin's order, each once", () {
      expect(_tids(index.entry(10)!), [1, 2, 4], reason: 'a thread linked twice to a release is one thread');
      expect(_tids(index.entry(30)!), [2]);
      expect(_tids(index.entry(20)!), isEmpty);
      expect(_tids(index.entry(3000000017)!), [5]);
    });

    test('the media and the latest reply of those threads', () {
      expect(index.entry(10)!.media, {BgmMusicMedia.audio, BgmMusicMedia.mv});
      expect(index.entry(30)!.media, {BgmMusicMedia.mv});
      expect(index.entry(20)!.media, isEmpty);
      expect(index.entry(10)!.lastPost, 900);
      expect(index.entry(30)!.lastPost, 800);
      expect(index.entry(20)!.lastPost, 0);
      expect(BgmMusicIndex.lastPostOf(const []), 0);
    });

    test('a thread linked to nothing is unsorted; one linked to a release the wall lacks is neither', () {
      expect(index.unsorted.map((t) => t.tid), [3]);
    });
  });

  group('the family of a work', () {
    test('an anime or a game by its type, whatever the platform', () {
      expect(bgmMusicFamilyOf(const BgmMusicWork(id: 1, type: 2, platform: '剧场版')), BgmMusicFamily.anime);
      expect(bgmMusicFamilyOf(const BgmMusicWork(id: 1, type: 2, platform: '日剧')), BgmMusicFamily.anime);
      expect(bgmMusicFamilyOf(const BgmMusicWork(id: 1, type: 4, platform: '演出')), BgmMusicFamily.game);
    });

    test('else by its platform: a drama, a concert, and a film for the rest', () {
      for (final pf in ['日剧', '电视剧', '剧集', '欧美剧', '韩剧', '国产剧', '网络剧集']) {
        expect(bgmMusicFamilyOf(BgmMusicWork(id: 1, type: 6, platform: pf)), BgmMusicFamily.drama, reason: pf);
      }
      for (final pf in ['演出', '演唱会', '线上演唱会']) {
        expect(bgmMusicFamilyOf(BgmMusicWork(id: 1, type: 6, platform: pf)), BgmMusicFamily.live, reason: pf);
      }
      for (final pf in ['电影', '', 'TV', '综艺']) {
        expect(bgmMusicFamilyOf(BgmMusicWork(id: 1, type: 6, platform: pf)), BgmMusicFamily.movie, reason: pf);
      }
      expect(bgmMusicFamilyOf(const BgmMusicWork(id: 1, type: 1, platform: '日剧')), BgmMusicFamily.drama);
      expect(bgmMusicFamilyOf(const BgmMusicWork(id: 1, platform: '演出 日剧')), BgmMusicFamily.drama, reason: 'first');
    });
  });

  group('the roles and the sources of a release', () {
    const works = [
      BgmMusicWork(id: 100, type: 2),
      BgmMusicWork(id: 200, type: 4),
      BgmMusicWork(id: 300, type: 6, platform: '日剧'),
      BgmMusicWork(id: 400, type: 6, platform: '演唱会'),
      BgmMusicWork(id: 500, type: 6, platform: '电影'),
    ];

    test("every tag of the plugin's table, and no other", () {
      const expected = {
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
      for (final MapEntry(key: tag, value: role) in expected.entries) {
        expect(bgmMusicRoleOfTag(tag), role, reason: tag);
        final index = _index(
          releases: [
            _r(1, tg: ['J-POP', tag]),
          ],
          threads: const [],
        );
        expect(index.entry(1)!.roles, {role}, reason: tag);
      }
      for (final tag in ['op', 'album', '片头曲', 'Live', '', '主题歌']) {
        expect(bgmMusicRoleOfTag(tag), isNull, reason: tag);
      }
    });

    test("every relation of the plugin's table, and no other", () {
      const expected = {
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
      for (final MapEntry(key: relation, value: role) in expected.entries) {
        expect(bgmMusicRoleOfRelation(relation), role, reason: relation);
        final index = _index(
          works: works,
          releases: [
            _r(1, w: [(100, relation)]),
          ],
          threads: const [],
        );
        expect(index.entry(1)!.roles, {role}, reason: relation);
      }
      for (final relation in ['OP', '原声', '其他', '', '片头']) {
        expect(bgmMusicRoleOfRelation(relation), isNull, reason: relation);
      }
    });

    test("tags and relations add up; the order of the page is the plugin's", () {
      final index = _index(
        works: works,
        releases: [
          _r(1, tg: ['Single', 'ED'], w: [(100, '片头曲'), (200, '片尾曲'), (300, '其他')]),
        ],
        threads: const [],
      );
      final e = index.entry(1)!;
      expect(e.roles, {BgmMusicRole.single, BgmMusicRole.ed, BgmMusicRole.op});
      expect(e.rolesInOrder, [BgmMusicRole.op, BgmMusicRole.ed, BgmMusicRole.single]);
      expect(e.firstRole, BgmMusicRole.op);
      expect(e.sources, {BgmMusicFamily.anime, BgmMusicFamily.game, BgmMusicFamily.drama});
    });

    test('a real-world subject is always live; made for no work, it comes from a concert', () {
      final index = _index(
        works: works,
        releases: [
          _r(1, type: 6),
          _r(2, type: 6, w: [(500, '')], tg: ['OP']),
        ],
        threads: const [],
      );
      expect(index.entry(1)!.roles, {BgmMusicRole.live});
      expect(index.entry(1)!.sources, {BgmMusicFamily.live});
      expect(index.entry(2)!.roles, {BgmMusicRole.op, BgmMusicRole.live});
      expect(index.entry(2)!.sources, {BgmMusicFamily.movie});
    });

    test('music made for no work has no source; any other type made for none has nothing', () {
      final index = _index(
        works: works,
        releases: [
          _r(1),
          _r(2, type: 1),
          _r(3, w: [(400, '演出')]),
        ],
        threads: const [],
      );
      expect(index.entry(1)!.sources, {BgmMusicFamily.none});
      expect(index.entry(1)!.roles, isEmpty);
      expect(index.entry(1)!.firstRole, isNull);
      expect(index.entry(2)!.sources, isEmpty);
      expect(index.entry(3)!.sources, {BgmMusicFamily.live});
      expect(index.entry(3)!.roles, {BgmMusicRole.live});
    });

    test('works, artists and albums the wall does not have are left out', () {
      final index = _index(
        works: works,
        artists: const [
          BgmMusicArtist(id: 1, name: 'Alice'),
          BgmMusicArtist(id: 2, name: 'Bob'),
        ],
        releases: [
          _r(1, w: [(999, '片头曲')], ar: [9, 2, 1], within: [2, 8]),
          _r(2, w: [(999, '片头曲'), (100, '')], ar: [9]),
        ],
        threads: const [],
      );
      final e = index.entry(1)!;
      expect(e.works, isEmpty);
      expect(e.roles, isEmpty, reason: 'the relation to a work the wall lacks gives no role');
      expect(e.sources, {BgmMusicFamily.none}, reason: 'made for no work the wall knows');
      expect(e.artists, [2, 1]);
      expect(e.within, [2]);
      expect(index.entry(2)!.works.map((l) => l.sid), [100]);
      expect(index.entry(2)!.sources, {BgmMusicFamily.anime});
      expect(index.entry(2)!.artists, isEmpty);
      expect(index.familyOf(100), BgmMusicFamily.anime);
      expect(index.familyOf(300), BgmMusicFamily.drama);
      expect(index.familyOf(999), BgmMusicFamily.movie);
    });
  });

  group('the same-name singles', () {
    const artists = [BgmMusicArtist(id: 1, name: 'Alice'), BgmMusicArtist(id: 2, name: 'Bob')];
    BgmMusicRelease single(int id, String ja, {List<int> ar = const [1], String d = '', BgmMusicKind? k}) =>
        _r(id, ja: ja, ar: ar, d: d, k: k ?? BgmMusicKind.single);

    test('the one with the most threads stands for the others and takes their threads', () {
      final index = _index(
        artists: artists,
        releases: [single(10, 'Star Light!'), single(20, 'star light'), single(30, 'STAR・LIGHT')],
        threads: [
          _t(1, [10], lp: 100),
          _t(2, [20], lp: 300, m: BgmMusicMedia.mv),
          _t(3, [20], lp: 200),
          _t(4, [30, 20], lp: 900, m: BgmMusicMedia.live),
          _t(5, [30], lp: 50),
        ],
      );
      final main = index.entry(20)!;
      expect(main.versions, [20, 30, 10], reason: 'itself first, then by threads');
      expect(main.hidden, isFalse);
      expect(_tids(main), [2, 3, 4, 5, 1], reason: "its own, then the others', the shared one once");
      expect(main.media, {BgmMusicMedia.mv, BgmMusicMedia.audio, BgmMusicMedia.live});
      expect(main.lastPost, 900);
      for (final id in [10, 30]) {
        expect(index.entry(id)!.hiddenBy, 20);
        expect(index.entry(id)!.hidden, isTrue);
        expect(index.entry(id)!.versions, isEmpty);
      }
      expect(_tids(index.entry(30)!), [4, 5], reason: 'a hidden version keeps its own threads for its page');
      expect(_tids(index.entry(10)!), [1]);
      expect(index.entry(10)!.lastPost, 100);
    });

    test('the main release takes the media of the versions behind it', () {
      final index = _index(
        artists: artists,
        releases: [single(10, 'Same'), single(20, 'Same')],
        threads: [
          _t(1, [10]),
          _t(2, [10]),
          _t(3, [20], m: BgmMusicMedia.mv),
        ],
      );
      // The media of a release is a set kept beside its threads: the web page adds the versions' to it, so that the
      // card passes the MV filter with the thread it took.
      expect(index.entry(10)!.versions, [10, 20]);
      expect(index.entry(10)!.media, {BgmMusicMedia.audio, BgmMusicMedia.mv});
      expect(index.entry(20)!.media, {BgmMusicMedia.mv});
    });

    test('among equals, the earliest release date, then the lowest id', () {
      final byDate = _index(
        artists: artists,
        releases: [
          single(10, 'Same', d: '2020-05-01'),
          single(20, 'Same', d: '2020-04-01'),
          single(30, 'Same'),
        ],
        threads: [
          _t(1, [10]),
          _t(2, [20]),
          _t(3, [30]),
        ],
      );
      expect(byDate.entry(30)!.versions, [30, 20, 10], reason: 'no date is before any date, as on the web page');
      final byId = _index(
        artists: artists,
        releases: [
          single(20, 'Same', d: '2020-04-01'),
          single(10, 'Same', d: '2020-04-01'),
        ],
        threads: [
          _t(1, [20]),
          _t(2, [10]),
        ],
      );
      expect(byId.entry(10)!.versions, [10, 20]);
      expect(byId.entry(20)!.hiddenBy, 10);
    });

    test('no group: another first artist, another kind, no thread, another name', () {
      final index = _index(
        artists: artists,
        releases: [
          single(10, 'Same'),
          single(20, 'Same', ar: [2, 1]),
          single(30, 'Same', k: BgmMusicKind.album),
          single(40, 'Same'),
          single(50, 'Same too'),
          single(60, 'Same', k: BgmMusicKind.none),
        ],
        threads: [
          _t(1, [10]),
          _t(2, [20]),
          _t(3, [30]),
          _t(5, [50]),
          _t(6, [60]),
        ],
      );
      for (final e in index.releases) {
        expect(e.hidden, isFalse, reason: '${e.id}');
        expect(e.versions, isEmpty, reason: '${e.id}');
      }
    });

    test('the first artist is the first the wall knows; singles without one group together', () {
      final index = _index(
        artists: artists,
        releases: [
          single(10, 'Same', ar: [9, 2]),
          single(20, 'Same', ar: [2]),
          single(30, 'Solo', ar: []),
          single(40, 'Solo', ar: [9]),
          single(50, 'Solo', ar: [1]),
        ],
        threads: [
          _t(1, [10]),
          _t(2, [20]),
          _t(3, [30]),
          _t(4, [40]),
          _t(5, [50]),
        ],
      );
      expect(index.entry(10)!.versions, [10, 20]);
      expect(index.entry(30)!.versions, [30, 40]);
      expect(index.entry(50)!.hidden, isFalse);
    });

    test('several groups in one wall do not mix', () {
      final index = _index(
        artists: artists,
        releases: [
          single(10, 'One'),
          single(11, 'One'),
          single(20, 'One', ar: [2]),
          single(21, 'One', ar: [2]),
          single(30, 'Two'),
        ],
        threads: [
          _t(1, [10]),
          _t(2, [11]),
          _t(3, [11]),
          _t(4, [20]),
          _t(5, [21]),
          _t(6, [30]),
        ],
      );
      expect(index.entry(11)!.versions, [11, 10]);
      expect(index.entry(20)!.versions, [20, 21]);
      expect(_tids(index.entry(11)!), [2, 3, 1]);
      expect(_tids(index.entry(20)!), [4, 5]);
      expect(index.entry(30)!.versions, isEmpty);
    });
  });

  group('a big wall', () {
    BgmMusicWall wall(int threads, int releases) => _wall(
      artists: const [BgmMusicArtist(id: 1, name: 'Alice')],
      releases: [
        for (var i = 1; i <= releases; i++) _r(i, ja: '示例单曲 $i', d: '2020-01-01', ar: [1], k: BgmMusicKind.single),
      ],
      threads: [
        for (var i = 0; i < threads; i++) _t(1000 + i, [1 + i % releases], lp: i, s: 'Release, number $i!'),
      ],
    );

    test('prepared on another isolate from its size on, the same index', () async {
      bgmMusicIndexesBuiltInIsolate = 0;
      final small = await bgmMusicIndexOf(wall(bgmMusicIsolateThreads - 1, 10));
      expect(bgmMusicIndexesBuiltInIsolate, 0);
      expect(small.entry(1)!.threads, hasLength(100));
      final big = await bgmMusicIndexOf(wall(5000, 2000));
      expect(bgmMusicIndexesBuiltInIsolate, 1);
      expect(big.releases, hasLength(2000));
      expect(_tids(big.entry(7)!), [1006, 3006, 5006]);
      expect(big.entry(7)!.lastPost, 4006);
      final found = big.cards(
        const BgmMusicFilter(query: 'number 3006'),
        BgmMusicView.release,
        BgmMusicSort.recent,
        AppLocale.zhCn,
      );
      expect(
        found.single.release!.id,
        1007,
        reason: 'the titles are searched in an index that came from another isolate',
      );
      expect(found.single.threads.map((t) => t.tid), [2006, 4006], reason: 'every thread of the release found');
      final here = BgmMusicIndex(wall(5000, 2000));
      expect(
        [
          for (final c in big.cards(const BgmMusicFilter(), BgmMusicView.release, BgmMusicSort.count, AppLocale.en))
            c.id,
        ],
        [
          for (final c in here.cards(const BgmMusicFilter(), BgmMusicView.release, BgmMusicSort.count, AppLocale.en))
            c.id,
        ],
      );
    });

    test('exactly at the threshold it is the other isolate', () async {
      bgmMusicIndexesBuiltInIsolate = 0;
      await bgmMusicIndexOf(wall(bgmMusicIsolateThreads, 10));
      expect(bgmMusicIndexesBuiltInIsolate, 1);
      expect(bgmMusicIsolateThreads, 1000);
    });
  });

  group('the enums', () {
    final all = jsonDecode(File('lib/i18n/en.i18n.json').readAsStringSync()) as Map<String, dynamic>;
    final labels = (all['bgmMusic'] as Map<String, dynamic>)['labels'] as Map<String, dynamic>;

    test("the roles are the keys of the labels, in the plugin's order", () {
      expect([for (final r in BgmMusicRole.values) r.name], (labels['roles'] as Map<String, dynamic>).keys);
      expect(BgmMusicRole.values.map((r) => r.name), [
        'op',
        'ed',
        'insert',
        'theme',
        'ost',
        'character',
        'image',
        'drama',
        'live',
        'album',
        'single',
      ]);
    });

    test('the families, the views and the orders', () {
      expect([for (final f in BgmMusicFamily.values) f.name], (labels['families'] as Map<String, dynamic>).keys);
      expect(BgmMusicFamily.values.map((f) => f.name), ['anime', 'game', 'drama', 'movie', 'live', 'none']);
      expect([for (final v in BgmMusicView.values) v.name], (labels['views'] as Map<String, dynamic>).keys);
      expect(BgmMusicSort.values.map((s) => s.name), ['recent', 'date', 'name', 'count']);
    });
  });
}
