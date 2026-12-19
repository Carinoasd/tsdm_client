/// The names and the pages of the music index, ported from the plugin's page (`static/music.js` of bgmmusic 1.7.0):
///
/// - The names by language, before the member's 简繁 conversion: a release (the Chinese name for a Chinese reader, else
///   the original), a work (zh-CN cn → tw → ja, zh-TW tw → cn → ja, English en → romaji → ja), an artist (own name; the
///   Chinese one beside it for a Chinese reader), the artist line (the first three), the other names under each.
/// - The edition summary as data, the quality shown, and the edition a thread probably is (`guessEdition`).
/// - A release's page: its artists, works with roles, versions, the albums holding it; from its details the track list
///   (OTOTOY's when Bangumi has none, disc headings, the tracks that are singles of the wall), the info lines in order,
///   the store links (direct or a search, Amazon by barcode), what the download stores sell; its link to Bangumi or to
///   its source.
/// - An artist's page: its releases with threads, the latest first, and their threads. A work's page: its music grouped
///   by role in the plugin's order, the rest last. Threads newest first by posting date.
/// - The replay of the golden file: the pop-ups of the plugin's own script, built under node on a stand-in for the
///   page, over a made-up wall with made-up details (`test/data/bgmmusic/logic_pages.json`).
/// - Who may edit what (music.js `canEdit`, `editUrl`).
library;

import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:tsdm_client/features/bgmmusic/models/bgmmusic.dart';
import 'package:tsdm_client/features/bgmmusic/utils/music_logic.dart';
import 'package:tsdm_client/i18n/strings.g.dart';

BgmMusicThread _t(
  int tid,
  List<int> sids, {
  int d = 0,
  int lp = 0,
  int f = 2,
  BgmMusicMedia m = BgmMusicMedia.audio,
  String rd = '',
  int mb = 0,
  bool hr = false,
  List<String> fm = const [],
}) => BgmMusicThread(
  tid: tid,
  fid: f,
  dateline: d,
  lastPost: lp,
  media: m,
  sids: sids,
  releaseDate: rd,
  sizeMb: mb,
  hiRes: hr,
  formats: fm,
);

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
  List<BgmMusicEdition> eds = const [],
  List<int> within = const [],
  String src = 'bgm',
  String url = '',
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
  editions: eds,
  within: within,
  source: src,
  url: url,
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

BgmMusicReleaseDetail _detail(Map<String, dynamic> json) => BgmMusicReleaseDetail.fromJson(json)!;

const _cd = BgmMusicEdition(download: false, date: '2020-01-10', tracks: 4, quality: 'CD');
const _dl = BgmMusicEdition(download: true, date: '2019-12-01', tracks: 1, quality: '24bit/96kHz');

// ---------------------------------------------------------------- the replay of the pop-ups

const Map<BgmMusicRole, String> _roleKeys = {
  BgmMusicRole.op: 'OP',
  BgmMusicRole.ed: 'ED',
  BgmMusicRole.insert: 'IN',
  BgmMusicRole.theme: 'THEME',
  BgmMusicRole.ost: 'OST',
  BgmMusicRole.character: 'CHAR',
  BgmMusicRole.image: 'IMAGE',
  BgmMusicRole.drama: 'DRAMA',
  BgmMusicRole.live: 'LIVE',
  BgmMusicRole.album: 'ALBUM',
  BgmMusicRole.single: 'SINGLE',
};

const Map<String, AppLocale> _locales = {'zh-CN': AppLocale.zhCn, 'zh-TW': AppLocale.zhTw, 'en': AppLocale.en};

/// The oracle's stand-in for the page's texts: the key and its arguments.
String _tracks(int n) => 'n_tracks{$n}';

String _dot(Iterable<String> parts) => parts.where((e) => e.isNotEmpty).join(' · ');

String _edSummary(BgmMusicRelease r) => [
  for (final (:download, :tracks) in bgmMusicEditionSummary(r))
    '${download ? 'ed_dl' : 'ed_cd'}${tracks != 0 ? ' ${_tracks(tracks)}' : ''}',
].join(' + ');

/// The names the plugin's page writes for the stores and sources the app's pages word themselves.
String _storeName(BgmMusicStoreSite site) => site.brand.isEmpty ? '索尼精选' : site.brand;

String _sourceName(BgmMusicRelease r, String brand) => brand.isNotEmpty
    ? brand
    : switch (r.source) {
        'manual' => 'src_manual',
        'sonyselect' => '索尼精选',
        'shop' => '官方商店',
        final other => other,
      };

/// A track as the plugin's page writes it: its Chinese name in brackets for a Chinese reader, a mark when it opens a
/// single.
String _trackLabel(BgmMusicTrackRow row, AppLocale locale) {
  final alt = bgmMusicTrackAlt(row.track, locale);
  return '${row.track.name}${alt.isEmpty ? '' : '（$alt）'}${row.single == null ? '' : ' ›'}';
}

List<List<Object>> _threads(BgmMusicIndex index, Iterable<BgmMusicThread> threads, [BgmMusicEntry? of]) => [
  for (final t in bgmMusicThreadsNewestFirst(threads))
    [
      t.tid,
      if (of != null && index.editionOfThread(of, t) != null)
        'this_ed{${index.editionOfThread(of, t)!.download ? 'ed_dl' : 'ed_cd'}}'
      else
        '',
    ],
];

/// The pop-up of release [sid] as the oracle reads it back (`pageRelease` of oracle.js), from the port.
Map<String, dynamic> _releasePage(BgmMusicIndex index, int sid, AppLocale locale, BgmMusicReleaseDetail? detail) {
  final e = index.entry(sid)!;
  final r = e.release;
  final link = bgmMusicReleaseLink(r);
  final tracks = detail == null ? null : index.trackList(e, detail);
  return {
    'title': bgmMusicReleaseName(r, locale),
    'alts': bgmMusicReleaseAltNames(r, locale),
    'meta': [
      if (r.date.isNotEmpty) r.date,
      if (e.roles.isNotEmpty) e.rolesInOrder.map((role) => 'r_${_roleKeys[role]}').join(' / '),
      if (link != null) link.bangumi ? 'bgm ↗|${link.url}' : '${_sourceName(r, link.brand)} ↗|${link.url}',
    ],
    'artists': [
      for (final a in index.artistsOf(e)) [a.id, bgmMusicArtistName(a)],
    ],
    'works': [
      for (final (:work, :role) in index.worksOf(e))
        [work.id, '${role == null ? '' : 'r_${_roleKeys[role]} · '}${bgmMusicWorkName(work, locale)}'],
    ],
    'eds': [
      for (final ed in r.editions)
        [
          if (ed.download) 'ed_dl' else 'ed_cd',
          _dot([ed.date, if (ed.tracks != 0) _tracks(ed.tracks), bgmMusicEditionQuality(ed)]),
        ],
    ],
    'strips': [
      if (index.versionsOf(e) case final versions when versions.isNotEmpty)
        {
          'title': 'versions',
          'items': [
            for (final v in versions)
              [
                v.id,
                bgmMusicReleaseName(v.release, locale),
                _dot([v.release.date, _edSummary(v.release)]),
                v.threads.length,
              ],
          ],
        },
      if (index.withinOf(e) case final albums when albums.isNotEmpty)
        {
          'title': 'appears_on',
          'items': [
            for (final a in albums)
              [
                a.id,
                bgmMusicReleaseName(a.release, locale),
                'k_${a.release.kind == BgmMusicKind.none ? '' : a.release.kind.name} · ${bgmMusicYear(a.release.date)}',
                a.threads.length,
              ],
          ],
        },
    ],
    'info': [
      if (detail != null)
        for (final line in index.infoLines(detail))
          switch (line.kind) {
            BgmMusicInfoKind.credit => [
              line.title,
              // The plugin's page writes a person who is no artist of the wall by the name alone.
              [for (final p in line.people) p.artist ? bgmMusicCreditName(p.credit) : p.credit.name].join('、'),
              [
                for (final p in line.people)
                  if (p.artist) p.credit.id,
              ],
            ],
            BgmMusicInfoKind.label => ['label', line.values.join('、'), <int>[]],
            BgmMusicInfoKind.info => [line.title, line.values.join('、'), <int>[]],
            BgmMusicInfoKind.catalogNo => ['Cat. No.', line.values.join('、'), <int>[]],
            BgmMusicInfoKind.barcode => ['Barcode', line.values.join('、'), <int>[]],
          },
    ],
    'tracks': tracks == null || tracks.rows.isEmpty
        ? null
        : [
            for (final row in tracks.rows) ...[
              if (row.discHeader != 0) 'disc{${row.discHeader}}',
              [
                '${row.track.number}',
                _trackLabel(row, locale),
                row.track.duration,
                row.single?.id ?? 0,
              ],
            ],
          ],
    'tracksTitle': tracks == null || tracks.rows.isEmpty ? '' : 'tracks (${tracks.rows.length})',
    'stores': detail == null
        ? null
        : [
            for (final s in index.storeLinks(e, detail))
              ['${_storeName(s.site)}${s.direct ? ' ↗' : ' ⌕'}', s.url, s.direct],
          ],
    'offers': [
      if (detail != null)
        for (final o in bgmMusicOffers(detail)) '${_storeName(o.site)} ${o.parts(tracksText: _tracks).join(' · ')}',
    ],
    'summary': detail?.summary ?? '',
    'threads': _threads(index, e.threads, e),
  };
}

List<Object> _strip(
  BgmMusicIndex index,
  Iterable<BgmMusicEntry> releases,
  AppLocale locale,
  String Function(BgmMusicEntry) sub,
) => [
  for (final e in releases) [e.id, bgmMusicReleaseName(e.release, locale), sub(e), e.threads.length],
];

Map<String, dynamic> _artistPage(BgmMusicIndex index, int aid, AppLocale locale) {
  final a = index.wall.artists[aid]!;
  final releases = index.artistReleases(aid);
  return {
    'title': bgmMusicArtistName(a),
    'alts': [if (bgmMusicArtistAlt(a, locale).isNotEmpty) bgmMusicArtistAlt(a, locale)],
    'meta': ['bgm ↗|${bgmMusicArtistUrl(aid)}'],
    'strips': [
      {
        'title': 'releases (${releases.length})',
        'items': _strip(
          index,
          releases,
          locale,
          (e) => _dot([if (e.firstRole != null) 'r_${_roleKeys[e.firstRole]}', bgmMusicYear(e.release.date)]),
        ),
      },
    ],
    'threads': _threads(index, index.artistThreads(aid)),
  };
}

Map<String, dynamic> _workPage(BgmMusicIndex index, int sid, AppLocale locale) {
  final w = index.wall.works[sid]!;
  return {
    'title': bgmMusicWorkName(w, locale),
    'alts': bgmMusicWorkAltNames(w, locale),
    'meta': ['src_${index.familyOf(sid).name}', if (w.date.isNotEmpty) w.date, 'bgm ↗|https://bgm.tv/subject/$sid'],
    'jump': w.animeFid == 0 ? '' : 'plugin.php?id=bgmindex&fid=${w.animeFid}#s=$sid',
    'strips': [
      for (final (:role, :releases) in index.workGroups(sid))
        {
          'title': role == null ? 'music' : 'r_${_roleKeys[role]}',
          'items': _strip(index, releases, locale, (e) => _dot([index.artistLine(e), bgmMusicYear(e.release.date)])),
        },
    ],
  };
}

void main() {
  group('the names', () {
    const both = BgmMusicRelease(id: 1, ja: 'オリジナル', cn: '中文名');
    const jaOnly = BgmMusicRelease(id: 2, ja: 'オリジナル');
    const cnOnly = BgmMusicRelease(id: 3, cn: '中文名');

    test('a release: the Chinese name for a Chinese reader, else the original', () {
      expect(bgmMusicReleaseName(both, AppLocale.zhCn), '中文名');
      expect(bgmMusicReleaseName(both, AppLocale.zhTw), '中文名', reason: 'the display setting converts the script');
      expect(bgmMusicReleaseName(both, AppLocale.en), 'オリジナル');
      for (final locale in AppLocale.values) {
        expect(bgmMusicReleaseName(jaOnly, locale), 'オリジナル');
        expect(bgmMusicReleaseName(cnOnly, locale), '中文名', reason: 'a name rather than none');
      }
    });

    test('the other names of a release: the original under the Chinese one, the Chinese one in English', () {
      expect(bgmMusicReleaseAltNames(both, AppLocale.zhCn), ['オリジナル']);
      expect(bgmMusicReleaseAltNames(both, AppLocale.zhTw), ['オリジナル']);
      expect(bgmMusicReleaseAltNames(both, AppLocale.en), ['中文名']);
      expect(bgmMusicReleaseAltNames(jaOnly, AppLocale.zhCn), isEmpty);
      expect(bgmMusicReleaseAltNames(jaOnly, AppLocale.en), isEmpty);
      expect(bgmMusicReleaseAltNames(cnOnly, AppLocale.en), isEmpty, reason: 'never the name itself');
    });

    test('a work: by language, each falling back as the anime index does', () {
      const all = BgmMusicWork(id: 1, ja: 'JA', cn: '简', tw: '繁', en: 'EN', romaji: 'RO');
      expect(bgmMusicWorkName(all, AppLocale.zhCn), '简');
      expect(bgmMusicWorkName(all, AppLocale.zhTw), '繁');
      expect(bgmMusicWorkName(all, AppLocale.en), 'EN');
      const noCn = BgmMusicWork(id: 2, ja: 'JA', tw: '繁', romaji: 'RO');
      expect(bgmMusicWorkName(noCn, AppLocale.zhCn), '繁');
      expect(bgmMusicWorkName(noCn, AppLocale.en), 'RO');
      const noTw = BgmMusicWork(id: 3, ja: 'JA', cn: '简');
      expect(bgmMusicWorkName(noTw, AppLocale.zhTw), '简');
      expect(bgmMusicWorkName(noTw, AppLocale.en), 'JA');
      const jaOnly = BgmMusicWork(id: 4, ja: 'JA');
      for (final locale in AppLocale.values) {
        expect(bgmMusicWorkName(jaOnly, locale), 'JA');
      }
      expect(bgmMusicWorkName(const BgmMusicWork(id: 5, cn: '简'), AppLocale.en), '简');
    });

    test('the other names of a work: the original and the Simplified one, never the name, each once', () {
      const w = BgmMusicWork(id: 1, ja: 'JA', cn: '简', tw: '繁', en: 'EN');
      expect(bgmMusicWorkAltNames(w, AppLocale.zhCn), ['JA']);
      expect(bgmMusicWorkAltNames(w, AppLocale.zhTw), ['JA', '简']);
      expect(bgmMusicWorkAltNames(w, AppLocale.en), ['JA', '简']);
      expect(bgmMusicWorkAltNames(const BgmMusicWork(id: 2, ja: 'Same', cn: 'Same', en: 'EN'), AppLocale.en), ['Same']);
      expect(bgmMusicWorkAltNames(const BgmMusicWork(id: 3, ja: 'JA'), AppLocale.zhCn), isEmpty);
    });

    test('an artist keeps its own name; the Chinese one beside it for a Chinese reader only', () {
      const a = BgmMusicArtist(id: 1, name: 'Alice', cn: '爱丽丝');
      expect(bgmMusicArtistName(a), 'Alice');
      expect(bgmMusicArtistAlt(a, AppLocale.zhCn), '爱丽丝');
      expect(bgmMusicArtistAlt(a, AppLocale.zhTw), '爱丽丝');
      expect(bgmMusicArtistAlt(a, AppLocale.en), isEmpty);
      const cnOnly = BgmMusicArtist(id: 2, cn: '鲍勃');
      expect(bgmMusicArtistName(cnOnly), '鲍勃');
      expect(bgmMusicArtistAlt(cnOnly, AppLocale.zhCn), isEmpty, reason: 'not the name a second time');
      expect(bgmMusicArtistAlt(const BgmMusicArtist(id: 3, name: 'Carol', cn: 'Carol'), AppLocale.zhCn), isEmpty);
      expect(bgmMusicArtistAlt(const BgmMusicArtist(id: 4, name: 'Carol'), AppLocale.zhCn), isEmpty);
    });

    test('the artist line: the first three the wall knows', () {
      final index = _index(
        artists: const [
          BgmMusicArtist(id: 1, name: 'Alice'),
          BgmMusicArtist(id: 2, cn: '鲍勃'),
          BgmMusicArtist(id: 3, name: 'Carol'),
          BgmMusicArtist(id: 4, name: 'Dave'),
        ],
        releases: [
          _r(10, ar: [9, 1, 2, 3, 4]),
          _r(20),
        ],
        threads: [
          _t(1, [10]),
        ],
      );
      expect(index.artistLine(index.entry(10)!), 'Alice / 鲍勃 / Carol');
      expect(index.artistLine(index.entry(20)!), isEmpty);
      expect(index.artistsOf(index.entry(10)!).map((a) => a.id), [1, 2, 3, 4]);
    });
  });

  group('the editions', () {
    test("the summary: whether a download and the track count of each, in the plugin's order", () {
      expect(bgmMusicEditionSummary(_r(1, eds: const [_cd, BgmMusicEdition(download: true)])), [
        (download: false, tracks: 4),
        (download: true, tracks: 0),
      ]);
      expect(bgmMusicEditionSummary(_r(2)), isEmpty);
    });

    test('the quality shown: not the word CD', () {
      expect(bgmMusicEditionQuality(_cd), isEmpty);
      expect(
        bgmMusicEditionQuality(const BgmMusicEdition(download: false, quality: 'CD · 24bit/96kHz')),
        '24bit/96kHz',
      );
      expect(bgmMusicEditionQuality(_dl), '24bit/96kHz');
      expect(bgmMusicEditionQuality(const BgmMusicEdition(download: true)), isEmpty);
      expect(bgmMusicEditionQuality(const BgmMusicEdition(download: true, quality: 'AAC · CD · x')), 'AAC · CD · x');
    });

    group('which edition a thread is', () {
      final two = _r(1, eds: const [_dl, _cd]);

      test('nothing to tell apart with fewer than two editions', () {
        expect(bgmMusicGuessEdition(_r(1, eds: const [_cd]), _t(1, [1], rd: '2020-01-10')), isNull);
        expect(bgmMusicGuessEdition(_r(1), _t(1, [1])), isNull);
      });

      test('the nearest release date in the title', () {
        expect(bgmMusicGuessEdition(two, _t(1, [1], rd: '2020-01-09')), same(_cd));
        expect(bgmMusicGuessEdition(two, _t(1, [1], rd: '2019-12-03')), same(_dl));
        expect(
          bgmMusicGuessEdition(two, _t(1, [1], rd: '2019-12-21')),
          same(_dl),
          reason: '20 days against 20: the earlier one',
        );
        expect(bgmMusicGuessEdition(two, _t(1, [1], rd: '2019-12-22')), same(_cd));
      });

      test('without a date in the title, the size against the track count', () {
        // 140 MB of lossless is 4 tracks of 35 MB.
        expect(bgmMusicGuessEdition(two, _t(1, [1], mb: 140)), same(_cd));
        expect(bgmMusicGuessEdition(two, _t(1, [1], mb: 30)), same(_dl));
        // 9 MB a track for MP3 or AAC: 36 MB is 4 tracks.
        expect(bgmMusicGuessEdition(two, _t(1, [1], mb: 36, fm: ['MP3', '320K'])), same(_cd));
        expect(bgmMusicGuessEdition(two, _t(1, [1], mb: 36, fm: ['AAC'])), same(_cd));
        expect(bgmMusicGuessEdition(two, _t(1, [1], mb: 36, fm: ['FLAC'])), same(_dl));
        // 120 MB a track for high-resolution audio: 140 MB is one track.
        expect(bgmMusicGuessEdition(two, _t(1, [1], mb: 140, hr: true)), same(_dl));
        // The estimate is rounded: 88 MB is 2.51 tracks, three; 87 MB is 2.49, two.
        expect(bgmMusicGuessEdition(two, _t(1, [1], mb: 88)), same(_cd), reason: '2.51 tracks is 3: nearer 4 than 1');
        expect(bgmMusicGuessEdition(two, _t(1, [1], mb: 87)), same(_dl), reason: '2.49 tracks is 2: nearer 1');
        expect(bgmMusicGuessEdition(two, _t(1, [1], mb: 1)), same(_dl), reason: 'at least one track');
        // 10 MB rounds to no track and counts as one: the one-track edition 20 days away costs nothing more and stays
        // nearer than the one 30 days away whose track count is not known (with no track it would cost 15 more).
        const small = [
          BgmMusicEdition(download: false, date: '2020-01-31'),
          BgmMusicEdition(download: true, date: '2020-01-21', tracks: 1),
        ];
        expect(bgmMusicGuessEdition(_r(1, eds: small), _t(1, [1], rd: '2020-01-01', mb: 10)), same(small[1]));
      });

      test('the date and the size add up: 15 days a track', () {
        // 10 days from the CD, 30 from the download; the size says one track: 45 against 0 more.
        expect(bgmMusicGuessEdition(two, _t(1, [1], rd: '2019-12-31', mb: 30)), same(_dl));
        // The size says three tracks: 15 more for the CD (25), 30 more for the download (60).
        expect(bgmMusicGuessEdition(two, _t(1, [1], rd: '2019-12-31', mb: 105)), same(_cd));
      });

      test('nothing known: the first edition', () {
        expect(bgmMusicGuessEdition(two, _t(1, [1])), same(_dl));
        const noDates = [BgmMusicEdition(download: false, tracks: 2), BgmMusicEdition(download: true, tracks: 2)];
        expect(bgmMusicGuessEdition(_r(1, eds: noDates), _t(1, [1], rd: '2020-01-01', mb: 70)), same(noDates[0]));
      });

      test('a date that cannot be read is never the nearest; months and years alone are read', () {
        const odd = [
          BgmMusicEdition(download: false, date: 'soon', tracks: 4),
          BgmMusicEdition(download: true, date: '2019-12', tracks: 1),
        ];
        expect(bgmMusicGuessEdition(_r(1, eds: odd), _t(1, [1], rd: '2020-01-10', mb: 140)), same(odd[1]));
        expect(bgmMusicGuessEdition(_r(1, eds: odd), _t(1, [1], mb: 140)), same(odd[0]), reason: 'no date to compare');
        expect(bgmMusicGuessEdition(two, _t(1, [1], rd: '2020-13-01')), isNull, reason: 'as the web page: no edition');
        const years = [BgmMusicEdition(download: false, date: '2018'), BgmMusicEdition(download: true, date: '2020')];
        expect(bgmMusicGuessEdition(_r(1, eds: years), _t(1, [1], rd: '2019-08-01')), same(years[1]));
        expect(bgmMusicGuessEdition(_r(1, eds: years), _t(1, [1], rd: '2018-11-01')), same(years[0]));
        // A year alone is its first of January, a month alone its first day, as the browser reads them: from May, a
        // year's start is 121 days away and the first of August 92; from the 11th of April, the month's start is 10 days
        // away and the 20th 9.
        const start = [
          BgmMusicEdition(download: false, date: '2020'),
          BgmMusicEdition(download: true, date: '2020-08-01'),
        ];
        expect(bgmMusicGuessEdition(_r(1, eds: start), _t(1, [1], rd: '2020-05-01')), same(start[1]));
        expect(bgmMusicGuessEdition(_r(1, eds: start), _t(1, [1], rd: '2020-04-01')), same(start[0]));
        const month = [
          BgmMusicEdition(download: false, date: '2020-04'),
          BgmMusicEdition(download: true, date: '2020-04-20'),
        ];
        expect(bgmMusicGuessEdition(_r(1, eds: month), _t(1, [1], rd: '2020-04-11')), same(month[1]));
        expect(bgmMusicGuessEdition(_r(1, eds: month), _t(1, [1], rd: '2020-04-10')), same(month[0]));
      });

      test('asked for audio threads only', () {
        final index = _index(
          releases: [two],
          threads: [
            _t(1, [1], rd: '2020-01-09'),
            _t(2, [1], rd: '2020-01-09', m: BgmMusicMedia.mv),
            _t(3, [1], rd: '2020-01-09', m: BgmMusicMedia.live),
          ],
        );
        final e = index.entry(1)!;
        expect(index.editionOfThread(e, e.threads[0]), same(_cd));
        expect(index.editionOfThread(e, e.threads[1]), isNull);
        expect(index.editionOfThread(e, e.threads[2]), isNull);
      });
    });
  });

  group('the pages', () {
    final index = _index(
      artists: const [
        BgmMusicArtist(id: 1, name: 'Alice'),
        BgmMusicArtist(id: 2, name: 'Bob'),
      ],
      works: const [
        BgmMusicWork(id: 100, type: 2, ja: 'Work'),
        BgmMusicWork(id: 200, type: 6, ja: 'Empty'),
      ],
      releases: [
        _r(10, ja: 'Song A', d: '2020-05-01', ar: [1], w: [(100, '片头曲')], k: BgmMusicKind.single, within: [50, 99]),
        _r(11, ja: 'song a!', d: '2020-04-01', ar: [1, 2], w: [(100, '片尾曲')], k: BgmMusicKind.single),
        _r(20, ja: 'Song B', d: '2021-01-01', ar: [2], w: [(100, '片头曲')], k: BgmMusicKind.single),
        _r(30, ja: 'Song C', ar: [1], w: [(100, '其他')]),
        _r(40, ja: 'No threads', d: '2022-01-01', ar: [1], w: [(100, '片头曲')]),
        _r(50, ja: 'Album', d: '2019-01-01', ar: [1], w: [(100, '原声集'), (200, '')], k: BgmMusicKind.album, tg: ['OP']),
        _r(60, ja: 'Early OP', d: '2018-01-01', w: [(100, '片头曲')]),
      ],
      threads: [
        _t(1, [10], d: 100, lp: 900),
        _t(2, [10], d: 300, lp: 800),
        _t(3, [11], d: 200, lp: 700),
        _t(4, [20], d: 400, lp: 600),
        _t(5, [30, 50], d: 50, lp: 500),
        _t(6, [50], d: 300, lp: 400),
        _t(7, [60], d: 10, lp: 300),
      ],
    );

    test('threads newest first by posting date, those of one second as they were', () {
      final e = index.entry(10)!;
      expect(e.threads.map((t) => t.tid), [1, 2, 3], reason: "the main release has its version's thread too");
      expect(bgmMusicThreadsNewestFirst(e.threads).map((t) => t.tid), [2, 3, 1]);
      expect(bgmMusicThreadsNewestFirst(index.wall.threads).map((t) => t.tid), [4, 2, 6, 3, 1, 5, 7]);
    });

    test('a release: its works with roles, its versions, the albums holding it', () {
      final e = index.entry(10)!;
      expect([for (final (:work, :role) in index.worksOf(e)) (work.id, role)], [(100, BgmMusicRole.op)]);
      expect(index.worksOf(index.entry(30)!).single.role, isNull, reason: 'a relation that is no role');
      expect(index.versionsOf(e).map((v) => v.id), [10, 11]);
      expect(index.versionsOf(index.entry(11)!), isEmpty, reason: 'only the main release lists the versions');
      expect(index.versionsOf(index.entry(20)!), isEmpty);
      expect(index.withinOf(e).map((a) => a.id), [50], reason: 'an album the wall does not have is left out');
      expect(index.entry(50)!.rolesInOrder, [BgmMusicRole.op, BgmMusicRole.ost]);
      expect(index.entry(50)!.firstRole, BgmMusicRole.op);
      expect(index.entry(30)!.firstRole, isNull);
      expect(index.entry(30)!.rolesInOrder, isEmpty);
    });

    test('an artist: the releases with threads, the latest first; every thread of them once', () {
      expect(index.artistReleases(1).map((e) => e.id), [10, 11, 50, 30]);
      expect(index.artistThreads(1).map((t) => t.tid), [1, 2, 3, 5, 6]);
      expect(index.artistReleases(2).map((e) => e.id), [
        20,
        11,
      ], reason: 'a hidden version is listed, with its own thread');
      expect(index.artistReleases(9), isEmpty);
      expect(index.artistThreads(9), isEmpty);
    });

    test("a work: its music by role in the plugin's order, the rest last; the earliest first in a group", () {
      final groups = index.workGroups(100);
      expect(
        [
          for (final (:role, :releases) in groups) [role, ...releases.map((e) => e.id)],
        ],
        [
          [BgmMusicRole.op, 60, 10, 20],
          [BgmMusicRole.ed, 11],
          [BgmMusicRole.ost, 50],
          [null, 30],
        ],
      );
      expect(index.workGroups(200).single.role, isNull);
      expect(index.workGroups(200).single.releases.single.id, 50);
      expect(index.workGroups(999), isEmpty);
    });

    test("the link under a release: Bangumi, or the source's page when it can be linked", () {
      expect(bgmMusicReleaseLink(_r(1234)), (url: 'https://bgm.tv/subject/1234', bangumi: true, brand: ''));
      expect(
        bgmMusicReleaseLink(_r(3000000001, src: 'ototoy', url: 'https://example.com/r/1')),
        (url: 'https://example.com/r/1', bangumi: false, brand: 'OTOTOY'),
      );
      expect(bgmMusicReleaseLink(_r(3000000002, src: 'manual', url: 'https://example.com/r/2'))!.brand, isEmpty);
      expect(bgmMusicReleaseLink(_r(3000000003, src: 'mb')), isNull);
      expect(bgmMusicReleaseLink(_r(3000000004, src: 'mb', url: 'javascript:alert(1)')), isNull);
      expect(bgmMusicArtistUrl(1000), 'https://bgm.tv/person/1000');
    });

    test('an address is linked only when it is plain http or https', () {
      expect(bgmMusicSafeUrl('https://example.com/a?b=c&d=%20#e'), isTrue);
      expect(bgmMusicSafeUrl('http://example.com'), isTrue);
      for (final bad in [
        '',
        'ftp://example.com',
        'javascript:alert(1)',
        'https://example.com/a b',
        'https://example.com/"x',
        "https://example.com/'x",
        'https://example.com/(x)',
        r'https://example.com/\x',
        'https://',
        ' https://example.com',
        'https://example.com\n',
      ]) {
        expect(bgmMusicSafeUrl(bad), isFalse, reason: bad);
      }
    });
  });

  group("a release's details", () {
    final index = _index(
      artists: const [
        BgmMusicArtist(id: 1, name: 'Alice'),
        BgmMusicArtist(id: 2, name: 'Bob'),
        BgmMusicArtist(id: 3, name: 'Carol'),
      ],
      releases: [
        _r(10, ja: 'The Album', ar: [1], k: BgmMusicKind.album),
        _r(20, ja: 'Song One', ar: [1, 2], k: BgmMusicKind.single),
        _r(21, ja: 'Song Two', ar: [2], k: BgmMusicKind.single),
        _r(22, ja: 'Song Three', k: BgmMusicKind.single),
        _r(23, ja: 'Song Four', ar: [1], k: BgmMusicKind.single),
        _r(24, ja: 'Song Five', ar: [1], k: BgmMusicKind.album),
        _r(25, ja: 'Twice', ar: [1], k: BgmMusicKind.single),
        _r(26, ja: 'TWICE!', ar: [3, 1], k: BgmMusicKind.single),
        _r(30, ja: 'Song Six', ar: [1], k: BgmMusicKind.single),
        _r(31, ja: 'song six', ar: [1], k: BgmMusicKind.single),
        _r(40, ja: 'No artist album', k: BgmMusicKind.album),
      ],
      threads: [
        _t(1, [10]),
        _t(2, [20]),
        _t(3, [21]),
        _t(4, [22]),
        _t(5, [24]),
        _t(6, [25]),
        _t(7, [26]),
        _t(8, [30]),
        _t(9, [30]),
        _t(10, [31]),
        _t(11, [40]),
      ],
    );
    final album = index.entry(10)!;

    test('the singles a track may open: with a card, sharing an artist, the higher id of one name', () {
      final singles = index.singlesByName(album);
      expect(
        {for (final e in singles.entries) e.key: e.value.id},
        {'songone': 20, 'songthree': 22, 'twice': 26, 'songsix': 30},
        reason:
            'not Song Two (another artist), Song Four (no thread), Song Five (an album), release 31 (hidden behind 30); '
            'Song Three has no artist and fits any',
      );
      expect(index.singlesByName(index.entry(40)!).keys, containsAll(['songone', 'songtwo', 'songthree']));
      expect(index.singlesByName(index.entry(20)!).containsKey('songone'), isFalse, reason: 'never itself');
    });

    test('the tracks of Bangumi, each with the single of its name', () {
      final list = index.trackList(
        album,
        _detail({
          'id': 10,
          'tracks': [
            [1, 1, 'SONG ONE!', '歌一', '4:05'],
            [1, 2, 'Interlude', '', ''],
            [1, 3, 'Song Two', '', '3:00'],
            [1, 4, '「Twice」', '', ''],
          ],
        }),
      );
      expect(list.multiDisc, isFalse);
      expect(list.fromOtotoy, isFalse);
      expect([for (final row in list.rows) row.single?.id], [20, null, null, 26]);
      expect([for (final row in list.rows) row.discHeader], [0, 0, 0, 0]);
      expect(list.rows.first.track.duration, '4:05');
      expect(bgmMusicTrackAlt(list.rows.first.track, AppLocale.zhCn), '歌一');
      expect(bgmMusicTrackAlt(list.rows.first.track, AppLocale.zhTw), '歌一');
      expect(bgmMusicTrackAlt(list.rows.first.track, AppLocale.en), isEmpty);
      expect(bgmMusicTrackAlt(list.rows[1].track, AppLocale.zhCn), isEmpty);
    });

    test('several discs: a heading before each change of disc', () {
      final list = bgmMusicTrackList(
        _detail({
          'tracks': [
            [1, 1, 'a', '', ''],
            [1, 2, 'b', '', ''],
            [2, 1, 'c', '', ''],
            [3, 1, 'd', '', ''],
            [3, 2, 'e', '', ''],
          ],
        }),
      );
      expect(list.multiDisc, isTrue);
      expect([for (final row in list.rows) row.discHeader], [1, 0, 2, 3, 0]);
      expect([for (final row in list.rows) row.single], everyElement(isNull));
      final one = bgmMusicTrackList(
        _detail({
          'tracks': [
            [2, 1, 'a', '', ''],
            [2, 2, 'b', '', ''],
          ],
        }),
      );
      expect(one.multiDisc, isFalse);
      expect([for (final row in one.rows) row.discHeader], [0, 0], reason: 'one disc, whatever its number');
    });

    test("OTOTOY's list when Bangumi has no track: one disc, numbered", () {
      final list = index.trackList(
        album,
        _detail({
          'tracks': <Object>[],
          'stores': {
            'ototoy': {
              'url': 'https://example.com/o',
              'list': ['Song One', 'Other'],
            },
          },
        }),
      );
      expect(list.fromOtotoy, isTrue);
      expect(list.multiDisc, isFalse);
      expect(
        [for (final row in list.rows) (row.track.disc, row.track.number, row.track.name)],
        [
          (1, 1, 'Song One'),
          (1, 2, 'Other'),
        ],
      );
      expect(list.rows.first.single!.id, 20);
      final own = bgmMusicTrackList(
        _detail({
          'tracks': [
            [1, 1, 'Bangumi track', '', ''],
          ],
          'stores': {
            'ototoy': {
              'list': ['Store track'],
            },
          },
        }),
      );
      expect(own.fromOtotoy, isFalse);
      expect(own.rows.single.track.name, 'Bangumi track');
      final none = bgmMusicTrackList(_detail({'tracks': <Object>[], 'stores': <Object>[]}));
      expect(none.rows, isEmpty);
      expect(none.fromOtotoy, isFalse);
    });

    test("the info lines in the page's order: credits, Bangumi's five, the catalogue number, the barcode", () {
      final lines = index.infoLines(
        _detail({
          'credits': {
            '艺术家': [
              {'id': 1, 'name': 'Alice', 'cn': '爱丽丝'},
              {'id': 77, 'name': 'Nobody'},
              {'id': 0, 'name': '', 'cn': '只有中文名'},
            ],
            '作曲': [
              {'id': 2, 'name': 'Bob'},
            ],
          },
          'info': {
            '发售日': ['2020-01-01'],
            '会场': ['Example Hall'],
            '播放时长': ['12:34'],
            '价格': ['¥1,200'],
            '版本特性': ['CD', 'DVD'],
            '厂牌': ['Example Records'],
          },
          'stores': {
            'mb': {'url': 'https://example.com/mb', 'catno': 'EXMP-1', 'barcode': '4900000000000'},
          },
        }),
      );
      expect(
        [for (final l in lines) l.kind],
        [
          BgmMusicInfoKind.credit,
          BgmMusicInfoKind.credit,
          BgmMusicInfoKind.label,
          BgmMusicInfoKind.info,
          BgmMusicInfoKind.info,
          BgmMusicInfoKind.info,
          BgmMusicInfoKind.info,
          BgmMusicInfoKind.catalogNo,
          BgmMusicInfoKind.barcode,
        ],
      );
      expect([for (final l in lines) l.title], ['艺术家', '作曲', '', '版本特性', '价格', '播放时长', '会场', '', '']);
      expect([for (final p in lines[0].people) (p.credit.id, p.artist)], [(1, true), (77, false), (0, false)]);
      expect([for (final p in lines[0].people) bgmMusicCreditName(p.credit)], ['Alice', 'Nobody', '只有中文名']);
      expect(lines[1].people.single.artist, isTrue);
      expect(lines[2].values, ['Example Records']);
      expect(lines[3].values, ['CD', 'DVD']);
      expect(lines[7].values, ['EXMP-1']);
      expect(lines[8].values, ['4900000000000']);
    });

    test('a line the credits already have is not repeated; nothing for what is not known', () {
      final lines = bgmMusicInfoLines(
        _detail({
          'credits': {
            '厂牌': [
              {'id': 500, 'name': 'Example Records'},
            ],
          },
          'info': {
            '厂牌': ['Example Records'],
            '价格': <String>[],
          },
          'stores': {
            'mb': {'catno': '', 'barcode': ''},
          },
        }),
      );
      expect([for (final l in lines) (l.kind, l.title)], [(BgmMusicInfoKind.credit, '厂牌')]);
      expect(lines.single.people.single.artist, isFalse, reason: 'no wall given: nobody is a link');
      expect(bgmMusicInfoLines(_detail({'info': <Object>[], 'credits': <Object>[], 'stores': <Object>[]})), isEmpty);
    });

    test('the store links: every store in the plugin\'s order, a search for "artist name" unless resolved', () {
      final links = index.storeLinks(index.entry(20)!, _detail({'stores': <Object>[]}));
      expect([for (final l in links) l.site], BgmMusicStoreSite.values);
      expect([for (final l in links) l.direct], everyElement(isFalse));
      expect(
        [for (final l in links) l.url],
        [
          'https://mora.jp/search/top?keyWord=Alice%20Song%20One',
          'https://ototoy.jp/find/?q=Alice%20Song%20One',
          'https://www.amazon.co.jp/s?i=popular&k=Alice%20Song%20One',
          'https://bandcamp.com/search?q=Alice%20Song%20One',
          'https://music.apple.com/jp/search?term=Alice%20Song%20One',
          'https://musicbrainz.org/search?type=release&query=Alice%20Song%20One',
          'https://www.discogs.com/search/?type=release&q=Alice%20Song%20One',
          'https://music.sonyselect.net/search.html?keyword=Alice%20Song%20One',
        ],
      );
      expect(
        [for (final s in BgmMusicStoreSite.values) s.brand],
        [
          'mora',
          'OTOTOY',
          'Amazon',
          'Bandcamp',
          'Apple Music',
          'MusicBrainz',
          'Discogs',
          '',
        ],
      );
      expect(
        index.storeLinks(index.entry(20)!, null).map((l) => l.url),
        links.map((l) => l.url),
        reason: 'the details not there yet: searches',
      );
      expect(
        index.storeLinks(index.entry(22)!, null).first.url,
        'https://mora.jp/search/top?keyWord=%20Song%20Three',
        reason: 'no artist: the blank stays, as on the web page',
      );
      expect(
        bgmMusicStoreLinks(null, artist: 'A&B', name: '歌 #1/2?').first.url,
        'https://mora.jp/search/top?keyWord=A%26B%20%E6%AD%8C%20%231%2F2%3F',
      );
    });

    test('a resolved store is its own page; Amazon searches the barcode', () {
      final links = bgmMusicStoreLinks(
        _detail({
          'stores': {
            'mora': {'url': 'https://example.com/mora'},
            'ototoy': {'url': 'https://example.com/ototoy'},
            'bandcamp': {'url': 'https://example.com/bandcamp'},
            'apple': {'url': 'https://example.com/apple'},
            'mb': {'url': 'https://example.com/mb', 'barcode': '49 000'},
            'discogs': {'url': 'https://example.com/discogs'},
            'sonyselect': {'url': 'https://example.com/sony'},
          },
        }),
        artist: 'Alice',
        name: 'Song',
      );
      expect(
        [for (final l in links) (l.site, l.url, l.direct)],
        [
          (BgmMusicStoreSite.mora, 'https://example.com/mora', true),
          (BgmMusicStoreSite.ototoy, 'https://example.com/ototoy', true),
          (BgmMusicStoreSite.amazon, 'https://www.amazon.co.jp/s?i=popular&k=49%20000', false),
          (BgmMusicStoreSite.bandcamp, 'https://example.com/bandcamp', true),
          (BgmMusicStoreSite.apple, 'https://example.com/apple', true),
          (BgmMusicStoreSite.musicBrainz, 'https://example.com/mb', true),
          (BgmMusicStoreSite.discogs, 'https://example.com/discogs', true),
          (BgmMusicStoreSite.sonySelect, 'https://example.com/sony', true),
        ],
      );
    });

    test('an address that cannot be linked is a search', () {
      final links = bgmMusicStoreLinks(
        _detail({
          'stores': {
            'mora': {'url': 'javascript:alert(1)'},
            'ototoy': {'url': ''},
            'apple': {'url': 'https://example.com/a b'},
            'mb': {'url': 'https://example.com/mb'},
          },
        }),
        artist: 'Alice',
        name: 'Song',
      );
      expect([for (final l in links) l.direct], [false, false, false, false, false, true, false, false]);
      expect(links[0].url, 'https://mora.jp/search/top?keyWord=Alice%20Song');
      expect(links[2].url, 'https://www.amazon.co.jp/s?i=popular&k=Alice%20Song', reason: 'no barcode');
    });

    test("what the download stores sell, in the plugin's order, worded by the page", () {
      final offers = bgmMusicOffers(
        _detail({
          'stores': {
            'apple': {'price': '¥1,528', 'tracks': 4, 'date': '2020-01-02'},
            'sonyselect': {'q': 'Hi-Res', 'price': '¥30', 'tracks': 6},
            'bandcamp': {'price': r'$7', 'tracks': 5, 'date': '2021-03-04'},
            'ototoy': {
              'q': '24bit/96kHz',
              'codecs': ['FLAC', 'ALAC'],
              'tracks': 3,
              'date': '2020-02-02',
            },
            'mora': {
              'tracks': 4,
              'editions': [
                {'q': 'AAC', 'price': 250},
                {'q': 'Hi-Res 24bit/96kHz', 'price': '540'},
              ],
            },
            'mb': {'tracks': 9, 'date': '2020-01-01'},
          },
        }),
      );
      expect(
        [for (final o in offers) o.site],
        [
          BgmMusicStoreSite.mora,
          BgmMusicStoreSite.ototoy,
          BgmMusicStoreSite.bandcamp,
          BgmMusicStoreSite.sonySelect,
          BgmMusicStoreSite.apple,
        ],
      );
      String text(BgmMusicOfferLine o) => o.parts(tracksText: (n) => '$n tracks').join(' · ');
      expect(
        [for (final o in offers) text(o)],
        [
          'AAC ¥250 / Hi-Res 24bit/96kHz ¥540 · 4 tracks',
          '24bit/96kHz · FLAC / ALAC · 3 tracks · 2020-02-02',
          r'$7 · 5 tracks · 2021-03-04',
          'Hi-Res · ¥30 · 6 tracks',
          '¥1,528 · 4 tracks · 2020-01-02',
        ],
      );
      expect(offers.first.offers.map((o) => (o.quality, o.price)), [('AAC', '250'), ('Hi-Res 24bit/96kHz', '540')]);
    });

    test('a store that says nothing has no line; mora only with its qualities', () {
      final offers = bgmMusicOffers(
        _detail({
          'stores': {
            'mora': {'url': 'https://example.com/mora', 'tracks': 3},
            'ototoy': {'url': 'https://example.com/o', 'q': '', 'codecs': <String>[], 'tracks': 0, 'date': ''},
            'apple': {'url': 'https://example.com/a', 'tracks': 2},
          },
        }),
      );
      expect([for (final o in offers) o.site], [BgmMusicStoreSite.apple]);
      expect(offers.single.parts(tracksText: (n) => '$n'), ['2']);
      expect(bgmMusicOffers(_detail({'stores': <Object>[]})), isEmpty);
    });
  });

  group('the editors', () {
    const editor = BgmMusicWallInfo(
      edit: BgmMusicEdit(url: 'plugin.php?id=bgmmusic:mod', fids: [2, 5]),
    );
    const member = BgmMusicWallInfo();

    test('who edits a board, and a release by the boards of its threads', () {
      expect(bgmMusicEditsForum(editor, 2), isTrue);
      expect(bgmMusicEditsForum(editor, 3), isFalse);
      expect(bgmMusicEditsForum(member, 2), isFalse);
      expect(bgmMusicEditsForum(null, 2), isFalse);
      final index = _index(
        releases: [_r(10), _r(20), _r(30)],
        threads: [
          _t(1, [10], f: 3),
          _t(2, [10], f: 5),
          _t(3, [20], f: 3),
        ],
      );
      expect(bgmMusicEditsRelease(editor, index.entry(10)!), isTrue);
      expect(bgmMusicEditsRelease(editor, index.entry(20)!), isFalse);
      expect(bgmMusicEditsRelease(editor, index.entry(30)!), isFalse);
      expect(bgmMusicEditsRelease(member, index.entry(10)!), isFalse);
    });

    test('the board an edit page is opened for', () {
      expect(bgmMusicEditQuery(editor, threadFid: 3, wallFid: 2), {'fid': '3'});
      expect(bgmMusicEditQuery(editor, wallFid: 2), {'fid': '2'});
      expect(bgmMusicEditQuery(editor, wallFid: 9), isEmpty, reason: 'a wall above the boards: every board edited');
      expect(bgmMusicEditQuery(editor), isEmpty);
      expect(bgmMusicEditQuery(member, wallFid: 2), isEmpty);
    });
  });

  group("the plugin's own script, replayed", () {
    final wall = decodeBgmMusicWall(File('test/data/bgmmusic/logic_wall_main.json').readAsStringSync())!;
    final index = BgmMusicIndex(wall);
    final golden = jsonDecode(File('test/data/bgmmusic/logic_pages.json').readAsStringSync()) as Map<String, dynamic>;
    final details = golden['details'] as Map<String, dynamic>;

    test('the pop-ups of 13 releases, with and without details', () {
      final rows = (golden['releases'] as List).cast<List<dynamic>>();
      expect(rows, hasLength(13));
      var withTracks = 0;
      var singles = 0;
      var guessed = 0;
      for (final row in rows) {
        final sid = row[0] as int;
        final expected = Map<String, dynamic>.of(row[2] as Map<String, dynamic>);
        // A store that says nothing: the plugin's page writes its name alone, the app no line.
        expected['offers'] = [
          for (final line in expected['offers'] as List)
            if (!(line as String).endsWith(' ')) line,
        ];
        final json = details['release$sid'];
        final detail = json == null ? null : BgmMusicReleaseDetail.fromJson(json, sid: sid);
        final got = _releasePage(index, sid, _locales[row[1]]!, detail);
        for (final key in expected.keys) {
          expect(got[key], expected[key], reason: 'release $sid in ${row[1]}: $key');
        }
        expect(got.keys.toSet(), expected.keys.toSet());
        final tracks = got['tracks'] as List?;
        if (tracks != null) {
          withTracks++;
          singles += tracks.where((t) => t is List && t[3] != 0).length;
        }
        guessed += (got['threads'] as List).where((t) => (t as List)[1] != '').length;
      }
      expect(withTracks, greaterThan(8));
      expect(singles, greaterThan(15), reason: 'the golden file has tracks that open singles');
      expect(guessed, greaterThan(10), reason: 'and threads with a guessed edition');
    });

    test('the pop-ups of 8 artists', () {
      final rows = (golden['artists'] as List).cast<List<dynamic>>();
      expect(rows, hasLength(8));
      for (final row in rows) {
        final aid = row[0] as int;
        final expected = Map<String, dynamic>.of(row[2] as Map<String, dynamic>);
        final artist = wall.artists[aid]!;
        // The plugin's page repeats the Chinese name of an artist who has no other; the app shows it once.
        if (artist.name.isEmpty) {
          expect(expected['alts'], [artist.cn]);
          expected['alts'] = <String>[];
        }
        final got = _artistPage(index, aid, _locales[row[1]]!);
        for (final key in expected.keys) {
          expect(got[key], expected[key], reason: 'artist $aid in ${row[1]}: $key');
        }
        expect(got.keys.toSet(), expected.keys.toSet());
      }
    });

    test('the pop-ups of 5 works', () {
      final rows = (golden['works'] as List).cast<List<dynamic>>();
      expect(rows, hasLength(5));
      for (final row in rows) {
        final sid = row[0] as int;
        final expected = row[2] as Map<String, dynamic>;
        final got = _workPage(index, sid, _locales[row[1]]!);
        for (final key in expected.keys) {
          expect(got[key], expected[key], reason: 'work $sid in ${row[1]}: $key');
        }
        expect(got.keys.toSet(), expected.keys.toSet());
      }
    });
  });
}
