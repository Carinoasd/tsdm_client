/// The answers of the music index plugin's read endpoint (`bgmmusic` 1.7.0, `bgmmusic:api`) read into the app's
/// models: the music wall (`do=list`), a release's details (`do=release`) and an artist's (`do=artist`).
///
/// - Every field of every class, from samples in the plugin's shape (api.inc.php read line by line).
/// - The models read leniently: a missing or mistyped key has its default, numbers may come as texts, an object may
///   come as a list, an element that cannot be read is left out, and an answer that is no object gives null. Nothing
///   throws.
/// - The ids of releases reach ten digits (imported releases start at 3000000000) and are kept exact.
/// - Thread subjects, board names and thread type names come HTML-escaped and are decoded once; names from the
///   plugin's own tables (releases, artists, works) are not escaped and are left as they come.
///
/// The samples of test/data/bgmmusic are made up.
library;

import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:tsdm_client/features/bgmindex/models/bgmindex.dart';
import 'package:tsdm_client/features/bgmmusic/models/bgmmusic.dart';

String _text(String name) => File('test/data/bgmmusic/$name.json').readAsStringSync();

Map<String, dynamic> _json(String name) => jsonDecode(_text(name)) as Map<String, dynamic>;

void main() {
  group("A. a member's wall", () {
    late BgmMusicWall wall;
    setUp(() => wall = BgmMusicWall.fromJson(_json('list_member'))!);

    test('the answer and its boards', () {
      expect(wall.version, 1);
      expect(wall.generated, 1700000000);
      expect(wall.pending, 0);
      expect(wall.dataVersion, '37.249', reason: 'a text of two versions, not a number');
      expect(wall.info.fid, 20);
      expect(wall.info.name, '', reason: 'several boards answer');
      expect(wall.info.forums, {21: '音乐分享', 22: 'MV & Live'});
      expect(wall.info.admin, isFalse);
      expect(wall.info.edit, isNull, reason: 'edit: null');
      expect(wall.info.canEdit, isFalse);
      expect(wall.types, {1: '无损', 2: 'MP3 & AAC', 3: '<其他>'});
    });

    test('a thread: every field', () {
      expect(wall.threads.map((e) => e.tid), [1001, 1002, 1003, 1004, 1005, 1006, 1007], reason: "the plugin's order");
      final t = wall.threads[1];
      expect(t.tid, 1002);
      expect(t.fid, 21);
      expect(t.typeId, 2);
      expect(t.author, 'Bob');
      expect(t.dateline, 1699990000);
      expect(t.lastPost, 1700080000);
      expect(t.replies, 3);
      expect(t.views, 99);
      expect(t.price, 5);
      expect(t.readPerm, 20);
      expect(t.media, BgmMusicMedia.audio);
      expect(t.hiRes, isFalse);
      expect(t.formats, ['MP3', '320K', 'AAC']);
      expect(t.sids, [7002, 7001]);
      expect(t.releaseDate, '');
      expect(t.sizeMb, 0);

      final hires = wall.threads[0];
      expect(hires.hiRes, isTrue);
      expect(hires.formats, ['FLAC', '24bit/96kHz']);
      expect(hires.releaseDate, '2023-12-20');
      expect(hires.sizeMb, 138);
      expect(hires.typeId, 1);
    });

    test('the three media, an anonymous thread, sizes read from gigabytes', () {
      expect(wall.threads.map((e) => e.media), [
        BgmMusicMedia.audio,
        BgmMusicMedia.audio,
        BgmMusicMedia.mv,
        BgmMusicMedia.live,
        BgmMusicMedia.audio,
        BgmMusicMedia.audio,
        BgmMusicMedia.audio,
      ]);
      expect(wall.threads[2].author, '', reason: 'a: null');
      expect(wall.threads[2].sizeMb, 1239);
      expect(wall.threads[3].sizeMb, 28262);
      expect(wall.threads[5].sids, [3000000001]);
    });

    test('titles are decoded once', () {
      expect(
        wall.threads[0].subject,
        '[示例歌手] サンプルシングル / 示例单曲 [FLAC 24bit/96kHz][138MB] Rock & Roll "Live"',
      );
      // The member typed `&lt;b&gt;`; the forum stored `&amp;lt;b&amp;gt;`. Decoding twice would show `<b>`.
      expect(wall.threads[1].subject, "[示例歌手] 示例专辑 [MP3 320K] It's &lt;b&gt;");
    });

    test('a single with two editions, held by an album', () {
      expect(wall.releases.keys, [7001, 7002, 7003, 7004, 7006, 3000000001]);
      final r = wall.releases[7001]!;
      expect(r.id, 7001);
      expect(r.type, 3);
      expect(r.ja, 'サンプルシングル');
      expect(r.cn, '示例单曲');
      expect(r.platform, '');
      expect(r.date, '2024-01-10');
      expect(r.image, 'https://example.com/cover/7001.jpg');
      expect(r.source, 'bgm');
      expect(r.onBangumi, isTrue);
      expect(r.url, '');
      expect(r.tags, ['OP', 'Single']);
      expect(r.artists, [9001]);
      expect(r.works.map((e) => (e.sid, e.relation)), [(5001, '片头曲')]);
      expect(r.kind, BgmMusicKind.single);
      expect(r.within, [7002]);
      expect(r.editions.map((e) => (e.download, e.date, e.tracks, e.quality, e.sources.join(','))), [
        (true, '2023-12-20', 1, '24bit/96kHz', 'ototoy,mora'),
        (false, '2024-01-10', 4, 'CD', 'bgm,mb'),
      ]);
    });

    test('an album, a soundtrack, a concert, a same-named second single', () {
      final album = wall.releases[7002]!;
      expect(album.kind, BgmMusicKind.album);
      expect(album.within, isEmpty);
      expect(album.editions.single.quality, 'CD · 24bit/48kHz');
      expect(album.editions.single.sources, ['bgm', 'mb', 'discogs', 'mora']);
      // Release names are the plugin's own (Bangumi's, a store's): not escaped by the forum, so `&amp;` in one was
      // typed so and must stay.
      expect(album.ja, 'サンプルアルバム A&amp;B');
      final ost = wall.releases[7003]!;
      expect(ost.kind, BgmMusicKind.ost);
      expect(ost.image, '');
      expect(ost.works.single.relation, '原声集');
      final live = wall.releases[7004]!;
      expect(live.type, 6);
      expect(live.kind, BgmMusicKind.live);
      expect(live.platform, '演出');
      expect(live.editions, isEmpty);
      expect(live.artists, [9001, 9002]);
      expect(live.works, isEmpty);
      final second = wall.releases[7006]!;
      expect(second.ja, wall.releases[7001]!.ja);
      expect(second.artists, wall.releases[7001]!.artists);
      expect(second.cn, '');
      expect(second.date, '2024-06-05');
      // The plugin's "held in" rule goes by name and artist, so the album holds both singles of that name.
      expect(second.within, [7002]);
    });

    test('a release imported from a store: its ten-digit id, source and page', () {
      final r = wall.releases[3000000001]!;
      expect(r.id, 3000000001);
      expect(r.id, greaterThan(0x7fffffff), reason: 'no 32-bit field on the way');
      expect(r.source, 'ototoy');
      expect(r.onBangumi, isFalse);
      expect(r.url, 'https://example.com/ototoy/_/default/p/100001');
      expect(r.artists, [3000000002]);
      expect(r.editions.single.download, isTrue);
      // The plugin takes the edition's count from the stores' `tracks`: the same as release_ototoy.json's.
      expect(r.editions.single.tracks, 2);
      expect(
        r.editions.single.tracks,
        BgmMusicReleaseDetail.fromJson(_json('release_ototoy'))!.stores['ototoy']!.tracks,
      );
    });

    test('artists', () {
      expect(wall.artists.keys, [9001, 9002, 3000000002]);
      final a = wall.artists[9001]!;
      expect((a.id, a.name, a.cn, a.image), (9001, 'サンプル歌手', '示例歌手', 'https://example.com/person/9001.jpg'));
      final b = wall.artists[9002]!;
      expect((b.name, b.cn, b.image), ('Sample Composer', '', ''));
      expect(wall.artists[3000000002]!.name, '示例乐队');
    });

    test('works of the four families', () {
      expect(wall.works.keys, [5001, 5002, 5003, 5004]);
      final anime = wall.works[5001]!;
      expect(anime.id, 5001);
      expect(anime.type, 2);
      expect(anime.ja, 'サンプル作品');
      expect(anime.cn, '示例作品');
      expect(anime.tw, '示例作品（台）');
      expect(anime.hk, '示例作品（港）');
      expect(anime.en, 'Sample Work');
      expect(anime.romaji, 'Sanpuru Sakuhin');
      expect(anime.platform, 'TV');
      expect(anime.date, '2024-01-06');
      expect(anime.image, 'https://example.com/cover/5001.jpg');
      expect(anime.animeFid, 11, reason: 'idx: a board of the anime index has its threads');
      final game = wall.works[5002]!;
      expect((game.type, game.platform, game.animeFid, game.tw), (4, '游戏', 0, ''));
      final drama = wall.works[5003]!;
      expect((drama.type, drama.platform, drama.image), (6, '日剧', ''));
      final film = wall.works[5004]!;
      expect((film.type, film.platform, film.cn), (6, '电影', '示例电影'));
    });

    test('decoded from its text, as the other isolate does', () {
      final decoded = decodeBgmMusicWall(_text('list_member'))!;
      expect(decoded.threads, hasLength(7));
      expect(decoded.releases[3000000001]!.id, 3000000001);
    });
  });

  group("B. an editor's wall and an empty one", () {
    test('edit, pending, unmatched threads, the name of the one board', () {
      final wall = BgmMusicWall.fromJson(_json('list_editor'))!;
      expect(wall.info.fid, 21);
      expect(wall.info.name, '音乐分享');
      expect(wall.info.forums, isEmpty);
      expect(wall.info.admin, isTrue);
      expect(wall.info.edit!.url, 'plugin.php?id=bgmmusic:mod');
      expect(wall.info.edit!.fids, [21]);
      expect(wall.info.canEdit, isTrue);
      expect(wall.pending, 2);
      expect(wall.threads.map((e) => (e.tid, e.sids.length)), [(1010, 0), (1001, 1), (1011, 0)]);
      expect(wall.works[5001]!.animeFid, 0, reason: 'no idx');
      expect(wall.dataVersion, '38.249');
    });

    // api.inc.php casts every map to an object, so 1.7.0 sends `{}` for an empty one; `[]` is what PHP sends
    // without the cast (and what the plugin sent for `info` and `stores` of a release before): both are read.
    for (final name in ['list_empty', 'list_empty_arrays']) {
      test('$name: a wall with nothing', () {
        final wall = BgmMusicWall.fromJson(_json(name))!;
        expect(wall.info.fid, 0);
        expect(wall.info.name, '');
        expect(wall.info.forums, isEmpty);
        expect(wall.types, isEmpty);
        expect(wall.threads, isEmpty);
        expect(wall.releases, isEmpty);
        expect(wall.artists, isEmpty);
        expect(wall.works, isEmpty);
        expect(wall.dataVersion, '0.249');
        expect(wall.generated, 1700000200);
      });
    }

    test('admin without boards to edit cannot edit', () {
      final info = BgmMusicWallInfo.fromJson(const {
        'forum': <String, dynamic>{'fid': 21},
        'admin': 1,
        'edit': <String, dynamic>{'url': 'x', 'fids': <Object?>[]},
      })!;
      expect(info.admin, isTrue);
      expect(info.canEdit, isFalse);
    });
  });

  group('C. the lenient reading of a wall', () {
    test('no wall: no object, or no forum', () {
      expect(BgmMusicWall.fromJson(null), isNull);
      expect(BgmMusicWall.fromJson('<html>'), isNull);
      expect(BgmMusicWall.fromJson(const <Object?>[]), isNull);
      expect(BgmMusicWall.fromJson(const {'error': 'forum_disabled'}), isNull);
      expect(BgmMusicWall.fromJson(const {'forum': 'x'}), isNull);
      expect(BgmMusicWall.fromJson(const {'forum': <Object?>[]}), isNull);
      expect(decodeBgmMusicWall('not json'), isNull);
      expect(decodeBgmMusicWall('[1,2]'), isNull);
      expect(decodeBgmMusicWall(''), isNull);
    });

    test('wrong types and missing keys: defaults, nothing thrown', () {
      final wall = decodeBgmMusicWall(
        jsonEncode({
          'v': '1',
          'gen': 'soon',
          'admin': 'yes',
          'pending': '3',
          'edit': 'plugin.php',
          'forum': {'fid': '21', 'name': 7},
          'forums': 'none',
          'types': {'1': '无损', 'x': '不是编号', '2': 5, '3': null},
          'threads': [
            null,
            'a thread',
            {'s': 'no id'},
            {'id': 0, 's': 'id 0'},
            {
              'id': '1001',
              'f': '21',
              't': null,
              's': 12,
              'a': 5,
              'd': '1700000000',
              'lp': 1700000001.0,
              'r': '4',
              'v': <String, Object?>{},
              'p': true,
              'rp': 'x',
              'm': 'radio',
              'hr': '1',
              'fm': ['FLAC', 24, null, <Object?>[]],
              'sids': ['7001', 0, 'x', 7002.0, '3000000001', null],
              'rd': 20240110,
              'mb': '138',
            },
            {'id': 1002},
          ],
          'releases': 5,
          'artists': 'x',
          'ver': 37,
        }),
      )!;
      expect(wall.version, 1);
      expect(wall.generated, 0);
      expect(wall.pending, 3);
      expect(wall.dataVersion, '37');
      expect(wall.info.fid, 21);
      expect(wall.info.name, '7');
      expect(wall.info.forums, isEmpty);
      expect(wall.info.admin, isFalse, reason: 'a text that is no number is no flag');
      expect(wall.info.edit, isNull);
      expect(wall.types, {1: '无损', 2: '5'});
      expect(wall.threads.map((e) => e.tid), [1001, 1002]);
      final t = wall.threads.first;
      expect((t.fid, t.typeId, t.subject, t.author), (21, 0, '12', '5'));
      expect((t.dateline, t.lastPost, t.replies, t.views, t.price, t.readPerm), (1700000000, 1700000001, 4, 0, 1, 0));
      expect(t.media, BgmMusicMedia.audio, reason: 'an unknown medium is audio, as on the page');
      expect(t.hiRes, isTrue);
      expect(t.formats, ['FLAC', '24']);
      expect(t.sids, [7001, 7002, 3000000001]);
      expect(t.releaseDate, '20240110');
      expect(t.sizeMb, 138);
      final bare = wall.threads.last;
      expect(
        [bare.fid, bare.subject, bare.author, bare.sids, bare.formats, bare.hiRes],
        [0, '', '', isEmpty, isEmpty, false],
      );
      expect(bare.media, BgmMusicMedia.audio);
      expect(wall.releases, isEmpty);
      expect(wall.artists, isEmpty);
      expect(wall.works, isEmpty);
    });

    test('objects by id: the id from the key or the object, an id as a text, what cannot be read left out', () {
      final wall = BgmMusicWall.fromJson(
        jsonDecode(
              jsonEncode({
                'forum': {'fid': 0, 'name': ''},
                'releases': {
                  '7001': {'ja': 'from the key'},
                  '7002': {'id': '3000000009', 'ja': 'the id of the object wins'},
                  'x': {'ja': 'no id'},
                  '7003': 'a text',
                  '7004': null,
                  '7005': <Object?>[],
                  '3000000005': {
                    'id': 3000000005,
                    'src': '',
                    'k': 'ep',
                    'tg': 'x',
                    'ar': 5,
                    'w': 'x',
                    'eds': <String, Object?>{},
                    'in': 7,
                  },
                },
                'artists': {
                  '9001': {'name': 'A'},
                  '9002': 7,
                  ' 9003 ': {'id': '9003', 'name': 9},
                },
                'works': {
                  '5001': {'idx': '11', 'tp': '2'},
                  '0': {'ja': 'no id'},
                  '5002': <Object?>[],
                },
              }),
            )
            as Map<String, dynamic>,
      )!;
      expect(wall.releases.keys, [7001, 3000000009, 3000000005]);
      expect(wall.releases[7001]!.ja, 'from the key');
      expect(wall.releases[3000000009]!.ja, 'the id of the object wins');
      final odd = wall.releases[3000000005]!;
      expect(odd.source, 'bgm', reason: 'an empty source is Bangumi, as api.inc.php fills it');
      expect(odd.kind, BgmMusicKind.none);
      expect([odd.tags, odd.artists, odd.works, odd.editions, odd.within], everyElement(isEmpty));
      expect((odd.type, odd.ja, odd.cn, odd.date, odd.image, odd.url, odd.platform), (0, '', '', '', '', '', ''));
      expect(wall.artists.keys, [9001, 9003]);
      expect(wall.artists[9003]!.name, '9');
      expect(wall.works.keys, [5001]);
      expect((wall.works[5001]!.animeFid, wall.works[5001]!.type), (11, 2));
    });

    test('a list for an object: read by index, as PHP encodes keys 0, 1, 2…', () {
      final wall = BgmMusicWall.fromJson(
        jsonDecode(
              jsonEncode({
                'forum': {'fid': 0},
                'forums': ['第零版', '第一版'],
                'types': ['无', '有'],
                'releases': [
                  {'ja': 'index 0, no id'},
                  {'ja': 'index 1'},
                  {'id': 7001, 'ja': 'its own id'},
                ],
                'artists': [
                  null,
                  {'id': 9001, 'name': 'A'},
                ],
                'works': [
                  {'id': '5001', 'ja': 'W'},
                ],
              }),
            )
            as Map<String, dynamic>,
      )!;
      expect(wall.info.forums, {0: '第零版', 1: '第一版'});
      expect(wall.types, {0: '无', 1: '有'});
      expect(wall.releases.keys, [1, 7001]);
      expect(wall.artists.keys, [9001]);
      expect(wall.works.keys, [5001]);
    });

    test('editions, work links, kinds and media: each element by itself', () {
      final r = BgmMusicRelease.fromJson(
        jsonDecode(
          jsonEncode({
            'id': 7001,
            'k': 'ost',
            'w': [
              [5001, '片头曲'],
              ['5002'],
              <Object?>[],
              [0, 'no work'],
              'x',
              [5003, 9],
              {'0': 5004},
            ],
            'eds': [
              {'k': 'cd', 'd': 20240110, 'tn': '4', 'q': 'CD', 'src': 'bgm'},
              {'k': 'dl'},
              {'k': 'lp', 'd': '2024-01-10'},
              'x',
              null,
            ],
          }),
        ),
      )!;
      expect(r.kind, BgmMusicKind.ost);
      expect(r.works.map((e) => (e.sid, e.relation)), [(5001, '片头曲'), (5002, ''), (5003, '9')]);
      expect(r.editions.map((e) => (e.download, e.date, e.tracks, e.quality, e.sources.length)), [
        (false, '20240110', 4, 'CD', 0),
        (true, '', 0, '', 0),
      ]);
      expect(BgmMusicRelease.fromJson(null), isNull);
      expect(BgmMusicRelease.fromJson(const <String, dynamic>{}), isNull);
      expect(BgmMusicRelease.fromJson('x', key: 7001), isNull);
      expect(BgmMusicArtist.fromJson(null, key: 9001), isNull);
      expect(BgmMusicWork.fromJson(const <Object?>[], key: 5001), isNull);
      expect(BgmMusicThread.fromJson(null), isNull);
      expect(BgmMusicEdit.fromJson(const <Object?>[]), isNull);
      expect(BgmMusicKind.values.map((e) => BgmMusicKind.of(e.name)), [
        BgmMusicKind.single,
        BgmMusicKind.album,
        BgmMusicKind.ost,
        BgmMusicKind.live,
        BgmMusicKind.none,
      ]);
      expect(BgmMusicKind.of(''), BgmMusicKind.none);
      expect(BgmMusicKind.of(null), BgmMusicKind.none);
      expect(BgmMusicMedia.values.map((e) => BgmMusicMedia.of(e.name)), BgmMusicMedia.values);
      expect(BgmMusicMedia.of(1), BgmMusicMedia.audio);
    });

    test('a ten-digit id is kept exact, as a number, a text or a key', () {
      const big = 3999999999;
      final wall = decodeBgmMusicWall(
        '{"forum":{"fid":0},"threads":[{"id":1001,"sids":[3999999999,"3000000001"]}],'
        '"releases":{"3999999999":{"id":3999999999,"in":["3999999998"],"ar":[3000000002]},'
        '"3000000001":{"id":"3000000001"},"3000000007":{}}}',
      )!;
      expect(wall.threads.single.sids, [big, 3000000001]);
      expect(wall.releases.keys, [big, 3000000001, 3000000007]);
      expect(wall.releases[big]!.id, big);
      expect(wall.releases[big]!.within, [3999999998]);
      expect(wall.releases[big]!.artists, [3000000002]);
    });
  });

  group('D. HTML entities', () {
    test('what the forum writes, and numeric ones', () {
      expect(bgmIndexUnescape('A &amp; B'), 'A & B');
      expect(bgmIndexUnescape('&quot;x&quot; &lt;y&gt; it&#039;s &#39;z&#x27; &apos;'), '"x" <y> it\'s \'z\' \'');
      expect(bgmIndexUnescape('a&nbsp;b'), 'a b');
      expect(bgmIndexUnescape('&#12354;&#x3042;&#X3042;'), 'あああ');
      expect(bgmIndexUnescape('&#128512;'), '😀');
      expect(bgmIndexUnescape('no entity'), 'no entity');
      expect(bgmIndexUnescape(''), '');
    });

    test('decoded once, never twice', () {
      expect(bgmIndexUnescape('&amp;lt;b&amp;gt;'), '&lt;b&gt;');
      expect(bgmIndexUnescape('&amp;amp;'), '&amp;');
      expect(bgmIndexUnescape('&amp;#039;'), '&#039;');
      expect(bgmIndexUnescape('&amp;quot;'), '&quot;');
    });

    test('anything else stays as written', () {
      expect(bgmIndexUnescape('Tom & Jerry'), 'Tom & Jerry');
      expect(bgmIndexUnescape('&copy; &hearts; &unknown;'), '&copy; &hearts; &unknown;');
      expect(bgmIndexUnescape('&amp &lt'), '&amp &lt', reason: 'no semicolon');
      expect(bgmIndexUnescape('&#0; &#xD800; &#x110000; &#;'), '&#0; &#xD800; &#x110000; &#;');
      expect(bgmIndexUnescape('&AMP;'), '&AMP;', reason: 'the forum writes lower case');
    });

    test('where it is applied: titles, board names, type names; not the names of the index', () {
      final wall = BgmMusicWall.fromJson(
        jsonDecode(
          jsonEncode({
            'forum': {'fid': 21, 'name': 'R&amp;B'},
            'forums': {'21': 'R&amp;B', '22': '&quot;Live&quot;'},
            'types': {'1': 'A&amp;B'},
            'threads': [
              {
                'id': 1001,
                's': 'A&amp;B',
                'a': 'A&amp;B',
                'fm': ['A&amp;B'],
                'rd': '&amp;',
              },
            ],
            'releases': {
              '7001': {
                'ja': 'A&amp;B',
                'cn': 'C&lt;D',
                'pf': '&amp;',
                'tg': ['R&amp;B'],
                'w': [
                  [5001, '&amp;'],
                ],
              },
            },
            'artists': {
              '9001': {'name': 'A&amp;B', 'cn': '&quot;'},
            },
            'works': {
              '5001': {'ja': 'A&amp;B', 'cn': '&amp;', 'tw': '&amp;', 'hk': '&amp;', 'en': '&amp;', 'ro': '&amp;'},
            },
          }),
        ),
      )!;
      expect(wall.info.name, 'R&B');
      expect(wall.info.forums, {21: 'R&B', 22: '"Live"'});
      expect(wall.types, {1: 'A&B'});
      final t = wall.threads.single;
      expect(t.subject, 'A&B');
      expect(
        [t.author, t.formats, t.releaseDate],
        [
          'A&amp;B',
          ['A&amp;B'],
          '&amp;',
        ],
      );
      final r = wall.releases[7001]!;
      expect(
        [r.ja, r.cn, r.platform, r.tags, r.works.single.relation],
        [
          'A&amp;B',
          'C&lt;D',
          '&amp;',
          ['R&amp;B'],
          '&amp;',
        ],
      );
      expect((wall.artists[9001]!.name, wall.artists[9001]!.cn), ('A&amp;B', '&quot;'));
      final w = wall.works[5001]!;
      expect((w.ja, w.cn, w.tw, w.hk, w.en, w.romaji), ('A&amp;B', '&amp;', '&amp;', '&amp;', '&amp;', '&amp;'));
    });
  });

  group("E. a release's details", () {
    test('every field: summary, info, credits, tracks on two discs, aliases', () {
      final d = BgmMusicReleaseDetail.fromJson(_json('release'))!;
      expect(d.id, 7002);
      expect(d.summary, '示例歌手的第一张专辑。\n收录了示例单曲。');
      expect(d.aliases, ['Sample Album', '示例专辑']);
      expect(d.info.keys, ['艺术家', '厂牌', '发售日期', '价格', '版本特性', '播放时长', '碟片数量', '品番', '会场']);
      expect(d.info['厂牌'], ['示例唱片', 'Sample Records']);
      expect(d.info['版本特性'], ['CD, Album']);
      expect(d.info['价格'], ['¥3,300']);
      expect(d.info['播放时长'], ['48:12']);
      expect(d.info['会场'], ['示例会馆']);
      expect(d.credits.keys, ['艺术家', '作曲', '作词', '编曲'], reason: "the plugin's order");
      expect(d.credits['艺术家']!.map((e) => (e.id, e.name, e.cn)), [(9001, 'サンプル歌手', '示例歌手')]);
      expect(d.credits['作曲']!.map((e) => (e.id, e.name, e.cn)), [
        (9002, 'Sample Composer', ''),
        (9004, 'サンプル作曲家', '示例作曲家'),
      ]);
      // Bangumi's `sort` is a fraction in PHP, so the number of a track comes as `1.0`.
      expect(d.tracks.map((e) => (e.disc, e.number, e.name, e.cn, e.duration)), [
        (1, 1, 'サンプルシングル', '示例单曲', '4:05'),
        (1, 2, 'サンプルソング B', '', '3:58'),
        (2, 1, 'サンプルシングル (Instrumental)', '', '4:05'),
        (2, 2, 'ボーナストラック', '附赠曲', ''),
      ]);
    });

    test('every store', () {
      final s = BgmMusicReleaseDetail.fromJson(_json('release'))!.stores;
      expect(s.keys, ['apple', 'mb', 'discogs', 'mora', 'ototoy', 'bandcamp', 'sonyselect']);
      final apple = s['apple']!;
      expect(
        (apple.url, apple.price, apple.tracks, apple.date),
        (
          'https://example.com/apple/album/100002',
          '2139 JPY',
          12,
          '2024-03-20',
        ),
      );
      final mb = s['mb']!;
      expect(
        (mb.url, mb.catalogNo, mb.barcode, mb.media, mb.tracks, mb.date),
        (
          'https://example.com/mb/release/00000000-0000-4000-8000-000000000002',
          'EXAM-0001',
          '4500000000022',
          'CD',
          12,
          '2024-03-20',
        ),
      );
      final discogs = s['discogs']!;
      expect(
        (discogs.url, discogs.media, discogs.tracks, discogs.date, discogs.catalogNo),
        (
          'https://example.com/discogs/release/100003',
          'CD',
          0,
          '2024',
          'EXAM-0001',
        ),
      );
      final mora = s['mora']!;
      expect(mora.url, 'https://example.com/mora/package/100004_F/');
      expect(mora.tracks, 12);
      expect(mora.offers.map((e) => (e.quality, e.price)), [('AAC', '2139'), ('Hi-Res 24bit/48kHz', '3300')]);
      final ototoy = s['ototoy']!;
      expect(
        [ototoy.url, ototoy.quality, ototoy.codecs, ototoy.tracks, ototoy.date, ototoy.trackNames],
        [
          'https://example.com/ototoy/_/default/p/100005',
          '24bit/48kHz',
          ['FLAC', 'ALAC', 'WAV', 'AAC'],
          12,
          '2024-03-20',
          ['サンプルシングル', 'サンプルソング B'],
        ],
      );
      final bandcamp = s['bandcamp']!;
      expect(
        (bandcamp.url, bandcamp.price, bandcamp.tracks, bandcamp.date),
        (
          'https://example.com/bandcamp/album/sample-album',
          '1500 JPY',
          12,
          '2024-03-21',
        ),
      );
      final sony = s['sonyselect']!;
      expect(
        (sony.url, sony.quality, sony.price, sony.tracks),
        (
          'https://example.com/sonyselect/page/album.html?id=100007',
          'Hi-Res 24bit/48kHz',
          '¥98.00',
          12,
        ),
      );
      // What a store does not give is empty.
      expect(
        [apple.quality, apple.codecs, apple.offers, apple.trackNames, apple.catalogNo, apple.barcode, apple.media],
        everyElement(isEmpty),
      );
    });

    test("imported from a store: a ten-digit id, the store's list as its tracks, its artist's credit", () {
      final d = BgmMusicReleaseDetail.fromJson(_json('release_ototoy'))!;
      expect(d.id, 3000000001);
      expect(d.summary, '');
      // lib/ext.php: an import from OTOTOY stores the store's list as tracks of disc 1 with no duration, and one
      // credit of the role 艺术家 for its artist (an id of the plugin's own, above 3000000000).
      expect(d.tracks.map((e) => (e.disc, e.number, e.name, e.cn, e.duration)), [
        (1, 1, 'Sample Digital Single', '', ''),
        (1, 2, 'Sample Digital Single (Instrumental)', '', ''),
      ]);
      expect(d.credits.keys, ['艺术家']);
      expect(d.credits['艺术家']!.map((e) => (e.id, e.name, e.cn)), [(3000000002, '示例乐队', '')]);
      expect(d.aliases, isEmpty);
      expect(d.info, {
        '艺术家': ['示例乐队'],
        '版本特性': ['Digital, Single'],
      });
      expect(d.stores.keys, ['ototoy']);
      expect(d.stores['ototoy']!.trackNames, ['Sample Digital Single', 'Sample Digital Single (Instrumental)']);
      expect(d.stores['ototoy']!.tracks, 2);
    });

    test("a Bangumi release with no tracks but OTOTOY's list; the stores its editions on the wall come from", () {
      final d = BgmMusicReleaseDetail.fromJson(_json('release_no_tracks'))!;
      expect(d.id, 7001);
      expect(d.summary, '示例歌手的出道单曲。');
      expect(d.tracks, isEmpty);
      expect(d.aliases, isEmpty);
      expect(d.credits['艺术家']!.single.id, 9001);
      expect(d.stores.keys, ['ototoy', 'mora', 'mb']);
      final ototoy = d.stores['ototoy']!;
      expect(ototoy.trackNames, ['サンプルシングル']);
      expect((ototoy.tracks, ototoy.date, ototoy.quality), (1, '2023-12-20', '24bit/96kHz'));
      expect(d.stores['mora']!.offers.map((e) => (e.quality, e.price)), [
        ('AAC', '261'),
        ('Hi-Res 24bit/96kHz', '550'),
      ]);
      expect((d.stores['mb']!.media, d.stores['mb']!.tracks, d.stores['mb']!.date), ('CD', 4, '2024-01-10'));
      // The same release on the wall: the download edition counts the stores' tracks, the CD MusicBrainz's.
      final eds = BgmMusicWall.fromJson(_json('list_member'))!.releases[7001]!.editions;
      expect(eds.map((e) => (e.download, e.date, e.tracks)), [(true, '2023-12-20', 1), (false, '2024-01-10', 4)]);
    });

    test('lenient: lists for the objects, wrong types, the id asked when the answer has none', () {
      expect(BgmMusicReleaseDetail.fromJson(null), isNull);
      expect(BgmMusicReleaseDetail.fromJson('x'), isNull);
      expect(BgmMusicReleaseDetail.fromJson(const <Object?>[]), isNull);
      final empty = BgmMusicReleaseDetail.fromJson(
        jsonDecode('{"info":[],"credits":[],"stores":[],"tracks":{},"aliases":"x","summary":null}'),
        sid: 3000000001,
      )!;
      expect(empty.id, 3000000001);
      expect(
        [empty.summary, empty.info, empty.credits, empty.tracks, empty.stores, empty.aliases],
        everyElement(isEmpty),
      );
      final odd = BgmMusicReleaseDetail.fromJson(
        jsonDecode(
          jsonEncode({
            'id': '3000000001',
            'summary': 5,
            'info': {
              '厂牌': '一个文本',
              '价格': [3300, null, '含税'],
              '会场': <Object?>[],
              '品番': <String, Object?>{},
            },
            'credits': {
              '作曲': [
                {'id': '9002', 'name': 'A'},
                {'name': 'only a name'},
                {'id': 9005},
                <String, Object?>{},
                'x',
              ],
              '作词': 'x',
              '编曲': <Object?>[],
            },
            'tracks': [
              ['2', '3', 'name'],
              [1, 1, ''],
              [1, 2],
              'x',
              [null, null, 7, 8, 9],
            ],
            'stores': {
              'mb': {'url': 5, 'tracks': '12', 'catno': 77, 'editions': 'x', 'list': 'x', 'codecs': 5},
              'apple': 'x',
              'mora': {
                'editions': [
                  {'q': 'AAC'},
                  <String, Object?>{},
                  'x',
                  {'price': 250},
                ],
              },
            },
            'aliases': ['A', 5, null],
          }),
        ),
      )!;
      expect(odd.id, 3000000001);
      expect(odd.summary, '5');
      expect(odd.info, {
        '厂牌': ['一个文本'],
        '价格': ['3300', '含税'],
      });
      expect(odd.credits.keys, ['作曲']);
      expect(odd.credits['作曲']!.map((e) => (e.id, e.name)), [(9002, 'A'), (0, 'only a name'), (9005, '')]);
      // A track without a name is kept (the plugin's page lists and counts it); what is no track is dropped.
      expect(odd.tracks.map((e) => (e.disc, e.number, e.name, e.cn, e.duration)), [
        (2, 3, 'name', '', ''),
        (1, 1, '', '', ''),
        (0, 0, '7', '8', '9'),
      ]);
      expect(odd.stores.keys, ['mb', 'mora']);
      final mb = odd.stores['mb']!;
      expect(
        [mb.url, mb.tracks, mb.catalogNo, mb.offers, mb.trackNames, mb.codecs],
        ['5', 12, '77', isEmpty, isEmpty, isEmpty],
      );
      expect(odd.stores['mora']!.offers.map((e) => (e.quality, e.price)), [('AAC', ''), ('', '250')]);
      expect(odd.aliases, ['A', '5']);
    });
  });

  group("F. an artist's details", () {
    test('the summary', () {
      final d = BgmMusicArtistDetail.fromJson(_json('artist'))!;
      expect(d.id, 9001);
      expect(d.summary, '示例歌手，2020 年出道。\n代表作是示例单曲。');
    });

    test('lenient', () {
      expect(BgmMusicArtistDetail.fromJson(null), isNull);
      expect(BgmMusicArtistDetail.fromJson(const <Object?>[]), isNull);
      final d = BgmMusicArtistDetail.fromJson(const <String, dynamic>{'summary': null}, aid: 3000000002)!;
      expect((d.id, d.summary), (3000000002, ''));
      expect(BgmMusicArtistDetail.fromJson(const <String, dynamic>{'id': '9001'}, aid: 5)!.id, 9001);
    });
  });
}
