/// The release page of the music index, what it asks of the plugin once shown (`do=release`, music.js
/// `releaseExtra`):
///
/// - The credits role by role, a person who is an artist of the index opening that artist; the label, the edition's
///   features, the price, the playing time, the venue; MusicBrainz's catalogue number and barcode; values joined
///   with the list mark of the language.
/// - The tracks: counted in the heading, a heading per disc when there are several, the Chinese name in brackets for
///   a Chinese reader (in the member's script), the duration; OTOTOY's names with a note when Bangumi lists none; a
///   track that is a single of the index opens it; a nameless track is named by its number.
/// - The store links: the release's page where the plugin found it, a search otherwise, told apart for the eye and
///   for a screen reader, handed to the browser; what the download stores sell; the summary, folded when long.
/// - While asked: a text. A failure: said with a retry, the rest of the page stays, the stores as searches; pulling
///   the page down asks again. No details: the stores as searches, nothing else. At most 200 are kept.
/// - Kept for the run per account and release; asked again when shown after the index changed through the app, what
///   was shown staying until the answer; a page under another asks nothing. An answer for another account is
///   dropped.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:talker_flutter/talker_flutter.dart';
import 'package:tsdm_client/features/bgmmusic/repository/bgmmusic_shared.dart';
import 'package:tsdm_client/features/bgmmusic/widgets/music_release_details.dart';
import 'package:tsdm_client/i18n/strings.g.dart';
import 'package:tsdm_client/instance.dart';
import 'package:tsdm_client/utils/chinese_display/chinese_converter.dart';
import 'package:tsdm_client/utils/chinese_display/chinese_display.dart';

import 'fixtures/bgmmusic_pages.dart';
import 'fixtures/bgmmusic_r_release.dart';

Finder _key(String key) => find.byKey(ValueKey(key));

/// The sample details, decoded to change.
Map<String, dynamic> _detail([String name = 'release.json']) => jsonDecode(musicSample(name)) as Map<String, dynamic>;

void main() {
  setUpAll(() async {
    talker = TalkerFlutter.init(settings: TalkerSettings(enabled: false));
    await musicLoadLocales();
  });
  setUp(musicReleaseSetUp);
  tearDown(() {
    musicReleaseTearDown();
    ChineseDisplay.instance.useConverters();
  });

  String at(MusicTestApp app) => app.router.state.uri.toString();

  /// Pull the page down: the index is read again, and the page is built again with it.
  Future<void> pullToRefresh(WidgetTester tester) async {
    // A quarter of the window's height is the pull that counts.
    final pull = tester.getSize(find.byType(CustomScrollView)).height * 0.3;
    await tester.fling(find.byType(CustomScrollView), Offset(0, pull), 1200);
    await tester.pumpAndSettle();
  }

  /// A forum whose releases all have the details [detail].
  MusicFakeForum forumWith(Map<String, dynamic> detail) =>
      MusicFakeForum(wall: musicMemberWall, release: (_) => musicAnswer(detail));

  group('the credits and the info lines', () {
    testWidgets("role by role in the plugin's order, then Bangumi's lines, then MusicBrainz's", (tester) async {
      await musicShowRelease(tester, MusicFakeForum(wall: musicMemberWall), sid: 7002);
      expect(find.text('制作人员'), findsOneWidget);
      expect(
        [for (var i = 0; i < 11; i++) musicTextsIn(tester, 'bgmmusic-release-info-$i')],
        [
          ['艺术家', 'サンプル歌手'],
          ['作曲', 'Sample Composer', '、', 'サンプル作曲家'],
          ['作词', 'サンプル歌手'],
          ['编曲', 'Sample Composer'],
          ['厂牌', '示例唱片、Sample Records'],
          ['版本特性', 'CD, Album'],
          ['价格', '¥3,300'],
          ['播放时长', '48:12'],
          ['会场', '示例会馆'],
          ['Cat. No.', 'EXAM-0001'],
          ['Barcode', '4500000000022'],
        ],
      );
      expect(_key('bgmmusic-release-info-11'), findsNothing);
    });

    testWidgets('a person who is an artist of the index opens that artist; another is plain text', (tester) async {
      final forum = MusicFakeForum(wall: musicMemberWall);
      final app = await musicShowRelease(tester, forum, sid: 7002);
      // 9004 is credited but no artist of the wall.
      expect(_key('bgmmusic-release-credit-1-9004'), findsNothing);
      expect(_key('bgmmusic-release-credit-0-9001'), findsOneWidget);
      await tester.tap(_key('bgmmusic-release-credit-1-9002'));
      await tester.pumpAndSettle();
      expect(at(app), '/bgmMusicArtist/9002?fid=20');
      expect(forum.walls, 1);
    });

    testWidgets("English: the app's words for the label, the list mark of the language", (tester) async {
      await musicShowRelease(tester, MusicFakeForum(wall: musicMemberWall), sid: 7002, locale: AppLocale.en);
      expect(find.text('Credits'), findsOneWidget);
      expect(musicTextsIn(tester, 'bgmmusic-release-info-1'), ['作曲', 'Sample Composer', ', ', 'サンプル作曲家']);
      expect(musicTextsIn(tester, 'bgmmusic-release-info-4'), ['Label', '示例唱片, Sample Records']);
    });

    testWidgets("Bangumi's words follow the member's script; a name, a label or a venue does not", (tester) async {
      ChineseDisplay.instance.useConverters(
        s2t: ChineseConverter.parse(File(chineseDisplayS2tAsset).readAsStringSync()),
        t2s: ChineseConverter.parse(File(chineseDisplayT2sAsset).readAsStringSync()),
      );
      await musicShowRelease(
        tester,
        MusicFakeForum(wall: musicMemberWall),
        sid: 7002,
        locale: AppLocale.zhTw,
        chineseDisplay: ChineseDisplayMode.traditional,
      );
      expect(musicTextsIn(tester, 'bgmmusic-release-info-3'), ['編曲', 'Sample Composer']);
      // The values as the plugin writes them (music.js puts `info[k]` in as it is): proper names.
      expect(musicTextsIn(tester, 'bgmmusic-release-info-4'), ['廠牌', '示例唱片、Sample Records']);
      expect(musicTextsIn(tester, 'bgmmusic-release-info-8'), ['會場', '示例会馆']);
      await tester.pumpWidget(const SizedBox());
      musicReleaseSetUp();
      // A Japanese venue keeps its kanji in the Simplified script.
      final detail = _detail()
        ..['info'] = {
          '会场': ['日本武道館'],
        };
      await musicShowRelease(
        tester,
        forumWith(detail),
        sid: 7002,
        chineseDisplay: ChineseDisplayMode.simplified,
      );
      final venue = [for (var i = 0; i < 12; i++) musicTextsIn(tester, 'bgmmusic-release-info-$i')].firstWhere(
        (line) => line.isNotEmpty && line.first == '会场',
      );
      expect(venue, ['会场', '日本武道館']);
    });
  });

  group('the tracks', () {
    testWidgets('counted, a heading per disc, the Chinese name in brackets, the duration', (tester) async {
      await musicShowRelease(tester, MusicFakeForum(wall: musicMemberWall), sid: 7002);
      expect(find.text('曲目（4）'), findsOneWidget);
      expect(find.text('碟 1'), findsOneWidget);
      expect(find.text('碟 2'), findsOneWidget);
      expect(
        [for (var i = 0; i < 4; i++) musicTextsIn(tester, 'bgmmusic-release-track-$i')],
        [
          ['1', 'サンプルシングル（示例单曲）', '4:05'],
          ['2', 'サンプルソング B', '3:58'],
          ['1', 'サンプルシングル (Instrumental)', '4:05'],
          ['2', 'ボーナストラック（附赠曲）'],
        ],
      );
      // Disc 2's heading sits between the tracks of the two discs.
      final heading = tester.getTopLeft(find.text('碟 2')).dy;
      expect(heading, greaterThan(tester.getTopLeft(_key('bgmmusic-release-track-1')).dy));
      expect(heading, lessThan(tester.getTopLeft(find.text('サンプルシングル (Instrumental)')).dy));
      expect(_key('bgmmusic-release-tracks-ototoy'), findsNothing);
    });

    testWidgets('one disc: no disc heading', (tester) async {
      final detail = _detail();
      for (final t in detail['tracks'] as List) {
        (t as List)[0] = 1;
      }
      await musicShowRelease(tester, forumWith(detail), sid: 7002);
      expect(find.text('曲目（4）'), findsOneWidget);
      expect(find.text('碟 1'), findsNothing);
    });

    testWidgets('an English reader gets no Chinese name; the Chinese name follows the script', (tester) async {
      await musicShowRelease(tester, MusicFakeForum(wall: musicMemberWall), sid: 7002, locale: AppLocale.en);
      expect(find.text('Tracks (4)'), findsOneWidget);
      expect(find.text('Disc 2'), findsOneWidget);
      expect(musicTextsIn(tester, 'bgmmusic-release-track-3'), ['2', 'ボーナストラック']);
      await tester.pumpWidget(const SizedBox());
      musicReleaseSetUp();
      ChineseDisplay.instance.useConverters(
        s2t: ChineseConverter.parse(File(chineseDisplayS2tAsset).readAsStringSync()),
      );
      await musicShowRelease(
        tester,
        MusicFakeForum(wall: musicMemberWall),
        sid: 7002,
        locale: AppLocale.zhTw,
        chineseDisplay: ChineseDisplayMode.traditional,
      );
      expect(musicTextsIn(tester, 'bgmmusic-release-track-3'), ['2', 'ボーナストラック（附贈曲）']);
    });

    testWidgets("OTOTOY's names when Bangumi lists none, with a note", (tester) async {
      await musicShowRelease(tester, forumWith(_detail('release_no_tracks.json')));
      expect(find.text('曲目（1）'), findsOneWidget);
      expect(tester.widget<Text>(_key('bgmmusic-release-tracks-ototoy')).data, '曲目来自 OTOTOY');
      expect(musicTextsIn(tester, 'bgmmusic-release-track-0'), ['1', 'サンプルシングル']);
    });

    testWidgets('no track anywhere: no heading', (tester) async {
      final detail = _detail('release_no_tracks.json');
      (detail['stores'] as Map).remove('ototoy');
      await musicShowRelease(tester, forumWith(detail));
      expect(find.text('制作人员'), findsOneWidget);
      expect(_key('bgmmusic-release-tracks-title'), findsNothing);
    });

    testWidgets('a track that is a single of the index opens that release; the others do nothing', (tester) async {
      final forum = MusicFakeForum(wall: musicMemberWall);
      final app = await musicShowRelease(tester, forum, sid: 7002);
      final handle = tester.ensureSemantics();
      expect(
        find.descendant(of: _key('bgmmusic-release-track-0'), matching: find.byType(InkWell)),
        findsOneWidget,
      );
      expect(find.bySemanticsLabel('查看单曲：サンプルシングル（示例单曲）'), findsOneWidget);
      // A button of its own, not read together with the heading of its disc.
      final node = tester.getSemantics(find.bySemanticsLabel('查看单曲：サンプルシングル（示例单曲）'));
      expect(node.label, '查看单曲：サンプルシングル（示例单曲）');
      expect(tester.getSemantics(find.text('碟 1')).label, '碟 1');
      expect(find.descendant(of: _key('bgmmusic-release-track-1'), matching: find.byType(InkWell)), findsNothing);
      handle.dispose();
      await tester.tap(_key('bgmmusic-release-track-0'));
      await tester.pumpAndSettle();
      // The single with a card of its own (7006 of the same name is hidden behind it).
      expect(at(app), '/bgmMusicRelease/7001?fid=20');
      expect(forum.walls, 1);
    });

    testWidgets('on the page of the single itself its track is no link', (tester) async {
      await musicShowRelease(tester, MusicFakeForum(wall: musicMemberWall));
      expect(musicTextsIn(tester, 'bgmmusic-release-track-0'), ['1', 'サンプルシングル（示例单曲）', '4:05']);
      expect(find.descendant(of: _key('bgmmusic-release-track-0'), matching: find.byType(InkWell)), findsNothing);
    });

    testWidgets('a nameless track is named by its number', (tester) async {
      final detail = _detail()
        ..['tracks'] = [
          [1, 1, 'Song', '', '3:00'],
          [1, 2, '', '', '2:00'],
        ];
      await musicShowRelease(tester, forumWith(detail), sid: 7002);
      expect(find.text('曲目（2）'), findsOneWidget);
      expect(musicTextsIn(tester, 'bgmmusic-release-track-1'), ['2', '第 2 轨', '2:00']);
    });
  });

  group('the stores', () {
    testWidgets('a page the plugin found is opened directly, a store it did not is searched', (tester) async {
      final launched = musicCatchLaunches();
      await musicShowRelease(tester, MusicFakeForum(wall: musicMemberWall), sid: 7002);
      expect(find.text('购买 / 资料'), findsOneWidget);
      expect(musicTextsIn(tester, 'bgmmusic-release-stores'), [
        'mora',
        'OTOTOY',
        'Amazon',
        'Bandcamp',
        'Apple Music',
        'MusicBrainz',
        'Discogs',
        '索尼精选',
      ]);
      Finder icon(String site, IconData icon) =>
          find.descendant(of: _key('bgmmusic-release-store-$site'), matching: find.byIcon(icon));
      expect(icon('mora', Icons.open_in_new), findsOneWidget);
      expect(icon('amazon', Icons.search), findsOneWidget);
      expect(icon('amazon', Icons.open_in_new), findsNothing);
      // Told apart by their fill too.
      expect(tester.widget<ActionChip>(_key('bgmmusic-release-store-mora')).backgroundColor, isNotNull);
      expect(tester.widget<ActionChip>(_key('bgmmusic-release-store-amazon')).backgroundColor, isNull);
      final handle = tester.ensureSemantics();
      expect(find.bySemanticsLabel('在 mora 打开'), findsOneWidget);
      expect(find.bySemanticsLabel('在 Amazon 搜索'), findsOneWidget);
      expect(find.bySemanticsLabel('在 索尼精选 打开'), findsOneWidget);
      handle.dispose();
      await tester.tap(_key('bgmmusic-release-store-mora'));
      await tester.pumpAndSettle();
      // Amazon is searched by MusicBrainz's barcode.
      await tester.tap(_key('bgmmusic-release-store-amazon'));
      await tester.pumpAndSettle();
      await tester.tap(_key('bgmmusic-release-store-sonySelect'));
      await tester.pumpAndSettle();
      expect(launched, [
        'https://example.com/mora/package/100004_F/',
        'https://www.amazon.co.jp/s?i=popular&k=4500000000022',
        'https://example.com/sonyselect/page/album.html?id=100007',
      ]);
    });

    testWidgets('a store the details do not have: a search for the first artist and the original name', (
      tester,
    ) async {
      final launched = musicCatchLaunches();
      await musicShowRelease(tester, forumWith(_detail('release_no_tracks.json')));
      await tester.tap(_key('bgmmusic-release-store-bandcamp'));
      await tester.pumpAndSettle();
      expect(launched, ['https://bandcamp.com/search?q=${Uri.encodeComponent('サンプル歌手 サンプルシングル')}']);
    });

    testWidgets('what the download stores sell', (tester) async {
      await musicShowRelease(tester, MusicFakeForum(wall: musicMemberWall), sid: 7002);
      expect(musicTextsIn(tester, 'bgmmusic-release-offers'), [
        'mora  AAC ¥2139 / Hi-Res 24bit/48kHz ¥3300 · 12曲',
        'OTOTOY  24bit/48kHz · FLAC / ALAC / WAV / AAC · 12曲 · 2024-03-20',
        'Bandcamp  1500 JPY · 12曲 · 2024-03-21',
        '索尼精选  Hi-Res 24bit/48kHz · ¥98.00 · 12曲',
        'Apple Music  2139 JPY · 12曲 · 2024-03-20',
      ]);
      await tester.pumpWidget(const SizedBox());
      musicReleaseSetUp();
      final detail = _detail()..['stores'] = <String, dynamic>{};
      await musicShowRelease(tester, forumWith(detail), sid: 7002);
      expect(_key('bgmmusic-release-offers'), findsNothing);
      // Every store is a search then.
      expect(find.byIcon(Icons.open_in_new), findsOneWidget, reason: 'only the link to Bangumi');
    });
  });

  group('the summary', () {
    testWidgets("shown in the member's script; short: no fold", (tester) async {
      ChineseDisplay.instance.useConverters(
        s2t: ChineseConverter.parse(File(chineseDisplayS2tAsset).readAsStringSync()),
      );
      await musicShowRelease(
        tester,
        MusicFakeForum(wall: musicMemberWall),
        sid: 7002,
        locale: AppLocale.zhTw,
        chineseDisplay: ChineseDisplayMode.traditional,
      );
      expect(find.text('簡介'), findsOneWidget);
      expect(musicTextsIn(tester, 'bgmmusic-release-summary'), ['示例歌手的第一張專輯。\n收錄了示例單曲。']);
      expect(_key('bgmmusic-folded-toggle'), findsNothing);
    });

    testWidgets('long: folded, with more and less', (tester) async {
      final detail = _detail()..['summary'] = [for (var i = 1; i <= 30; i++) '第 $i 行简介'].join('\n');
      await musicShowRelease(tester, forumWith(detail), sid: 7002);
      final text = find.descendant(of: _key('bgmmusic-release-summary'), matching: find.byType(SelectableText));
      final folded = tester.getSize(text).height;
      expect(tester.widget<SelectableText>(text).maxLines, 6);
      await tester.tap(_key('bgmmusic-folded-toggle'));
      await tester.pumpAndSettle();
      expect(tester.getSize(text).height, greaterThan(folded * 3));
      expect(find.text('收起'), findsOneWidget);
    });

    testWidgets('none: no heading', (tester) async {
      await musicShowRelease(tester, forumWith(_detail('release_ototoy.json')), sid: 3000000001);
      expect(find.text('制作人员'), findsOneWidget);
      expect(find.text('简介'), findsNothing);
    });
  });

  group('asking', () {
    testWidgets('asked once the page shows; a text meanwhile, the rest of the page there', (tester) async {
      final held = Completer<BgmMusicHttp?>();
      final forum = MusicFakeForum(wall: musicMemberWall, release: (_) => held.future);
      await musicShowRelease(tester, forum);
      expect(forum.gets.last, '$bgmMusicApiUrl&do=release&sid=7001');
      expect(tester.widget<Text>(_key('bgmmusic-release-loading')).data, '加载中…');
      expect(musicTextOf(tester, 'bgmmusic-release-name'), '示例单曲');
      expect(_key('bgmmusic-thread-1001'), findsOneWidget);
      // No link that the answer would move or change under a finger.
      expect(_key('bgmmusic-release-stores'), findsNothing);
      held.complete(musicAnswer(_detail()));
      await tester.pumpAndSettle();
      expect(_key('bgmmusic-release-loading'), findsNothing);
      expect(find.text('制作人员'), findsOneWidget);
      expect(_key('bgmmusic-release-stores'), findsOneWidget);
      expect(musicDetailsAsked(forum), [7001]);
    });

    testWidgets('a failure says so with a retry; the page stays, the stores are searches', (tester) async {
      final forum = MusicFakeForum(wall: musicMemberWall, release: (_) => null);
      await musicShowRelease(tester, forum);
      expect(find.descendant(of: _key('bgmmusic-release-failed'), matching: find.text('发行资料加载失败')), findsOneWidget);
      expect(_key('bgmmusic-release-loading'), findsNothing);
      expect(find.text('制作人员'), findsNothing);
      expect(_key('bgmmusic-thread-1001'), findsOneWidget);
      expect(find.text('同名发行'), findsOneWidget);
      expect(
        find.descendant(of: _key('bgmmusic-release-stores'), matching: find.byIcon(Icons.search)),
        findsNWidgets(8),
      );
      // The page built again without the index read again does not ask again by itself.
      await tester.pump();
      expect(musicDetailsAsked(forum), [7001]);
      // The retry: its button stays while the answer is out.
      final held = Completer<BgmMusicHttp?>();
      forum.release = (_) => held.future;
      await tester.tap(_key('bgmmusic-release-retry'));
      await tester.pump();
      expect(_key('bgmmusic-release-retry'), findsOneWidget);
      await tester.tap(_key('bgmmusic-release-retry'));
      await tester.pump();
      expect(musicDetailsAsked(forum), [7001, 7001], reason: 'a press while the retry is out does nothing');
      held.complete(musicAnswer(_detail()));
      await tester.pumpAndSettle();
      expect(_key('bgmmusic-release-failed'), findsNothing);
      expect(find.text('制作人员'), findsOneWidget);
      expect(
        find.descendant(of: _key('bgmmusic-release-stores'), matching: find.byIcon(Icons.open_in_new)),
        findsNWidgets(7),
      );
    });

    testWidgets('pulling the page down after a failure asks the details again, once', (tester) async {
      final forum = MusicFakeForum(wall: musicMemberWall, release: (_) => null);
      await musicShowRelease(tester, forum);
      expect(_key('bgmmusic-release-failed'), findsOneWidget);
      forum.release = (_) => musicAnswer(_detail());
      await pullToRefresh(tester);
      expect(forum.walls, 2);
      expect(musicDetailsAsked(forum), [7001, 7001]);
      expect(_key('bgmmusic-release-failed'), findsNothing);
      expect(find.text('制作人员'), findsOneWidget);
      // Details that came are not asked again by the next pull.
      await pullToRefresh(tester);
      expect(forum.walls, 3);
      expect(musicDetailsAsked(forum), [7001, 7001]);
    });

    testWidgets('a release too short to fill the window can still be pulled down', (tester) async {
      final wall = musicMemberWall();
      (wall['releases'] as Map<String, dynamic>)['7100'] = {'id': 7100, 'ja': 'Only a name'};
      ((wall['threads'] as List).first as Map<String, dynamic>)['sids'] = [7100];
      final forum = MusicFakeForum(wall: () => wall, release: (_) => musicAnswer({'id': 7100}));
      await musicShowRelease(tester, forum, sid: 7100);
      final position = tester
          .state<ScrollableState>(
            find.descendant(of: find.byType(CustomScrollView), matching: find.byType(Scrollable)).first,
          )
          .position;
      expect(position.maxScrollExtent, 0, reason: 'the page is shorter than the window');
      expect(forum.walls, 1);
      await pullToRefresh(tester);
      expect(forum.walls, 2);
    });

    testWidgets('an answer that cannot be read or another error is a failure too', (tester) async {
      final forum = MusicFakeForum(wall: musicMemberWall, release: (_) => (status: 200, data: '<html>'));
      await musicShowRelease(tester, forum);
      expect(_key('bgmmusic-release-failed'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('the plugin has no details: the stores as searches, nothing else, no retry', (tester) async {
      final launched = musicCatchLaunches();
      final forum = MusicFakeForum(wall: musicMemberWall, release: (_) => musicNotFound());
      await musicShowRelease(tester, forum);
      expect(_key('bgmmusic-release-loading'), findsNothing);
      expect(_key('bgmmusic-release-failed'), findsNothing);
      expect(find.text('制作人员'), findsNothing);
      expect(_key('bgmmusic-release-tracks-title'), findsNothing);
      expect(find.text('简介'), findsNothing);
      expect(_key('bgmmusic-thread-1001'), findsOneWidget);
      await tester.tap(_key('bgmmusic-release-store-mora'));
      await tester.pumpAndSettle();
      expect(launched, ['https://mora.jp/search/top?keyWord=${Uri.encodeComponent('サンプル歌手 サンプルシングル')}']);
      // Kept: not asked again by a rebuild.
      await tester.pump();
      expect(musicDetailsAsked(forum), [7001]);
    });
  });

  group('kept for the run', () {
    testWidgets('a page opened again shows them without asking, also the lack of them', (tester) async {
      final first = MusicFakeForum(wall: musicMemberWall);
      await musicShowRelease(tester, first, sid: 7002);
      expect(musicDetailsAsked(first), [7002]);
      await tester.pumpWidget(const SizedBox());
      final again = MusicFakeForum(wall: musicMemberWall, release: (_) => fail('asked again'));
      await musicShowRelease(tester, again, sid: 7002);
      expect(find.text('制作人员'), findsOneWidget);
      expect(_key('bgmmusic-release-loading'), findsNothing);
      // Another release is another question.
      await tester.pumpWidget(const SizedBox());
      final other = MusicFakeForum(wall: musicMemberWall, release: (_) => musicNotFound());
      await musicShowRelease(tester, other);
      expect(musicDetailsAsked(other), [7001]);
      await tester.pumpWidget(const SizedBox());
      await musicShowRelease(tester, again);
      expect(_key('bgmmusic-release-stores'), findsOneWidget);
    });

    testWidgets('per account: another account asks for itself', (tester) async {
      await musicShowRelease(tester, MusicFakeForum(wall: musicMemberWall), sid: 7002);
      await tester.pumpWidget(const SizedBox());
      final forum = MusicFakeForum(wall: musicMemberWall)..uid = 1001;
      await musicShowRelease(tester, forum, sid: 7002);
      expect(musicDetailsAsked(forum), [7002]);
    });

    testWidgets('asked again after the index changed through the app, what was shown staying meanwhile', (
      tester,
    ) async {
      final forum = MusicFakeForum(wall: musicMemberWall);
      await musicShowRelease(tester, forum, sid: 7002);
      expect(find.textContaining('第一张专辑'), findsOneWidget);
      // An editor's write (a summary overridden): the page on top reads the index and the details again.
      final held = Completer<BgmMusicHttp?>();
      forum.release = (_) => held.future;
      bgmMusicChanges.value++;
      await tester.pumpAndSettle();
      expect(forum.walls, 2);
      expect(musicDetailsAsked(forum), [7002, 7002]);
      expect(find.textContaining('第一张专辑'), findsOneWidget, reason: 'the details of before stay');
      expect(_key('bgmmusic-release-loading'), findsNothing);
      held.complete(musicAnswer(_detail()..['summary'] = '改写后的简介'));
      await tester.pumpAndSettle();
      expect(find.text('改写后的简介'), findsOneWidget);
      expect(find.textContaining('第一张专辑'), findsNothing);
      // Nothing changed since: nothing asked.
      await tester.pump();
      expect(musicDetailsAsked(forum), [7002, 7002]);
    });

    testWidgets('asked again without an answer: what was shown stays, nothing is asked over and over', (
      tester,
    ) async {
      final forum = MusicFakeForum(wall: musicMemberWall);
      await musicShowRelease(tester, forum, sid: 7002);
      forum.release = (_) => null;
      bgmMusicChanges.value++;
      await tester.pumpAndSettle();
      await pullToRefresh(tester);
      expect(forum.walls, 3);
      expect(musicDetailsAsked(forum), [7002, 7002]);
      expect(find.text('制作人员'), findsOneWidget);
      expect(_key('bgmmusic-release-failed'), findsNothing);
    });

    testWidgets('a page under another one asks nothing until it shows again', (tester) async {
      final forum = MusicFakeForum(wall: musicMemberWall);
      final app = await musicShowRelease(tester, forum);
      await tester.tap(_key('bgmmusic-strip-7002'));
      await tester.pumpAndSettle();
      expect(musicDetailsAsked(forum), [7001, 7002]);
      bgmMusicChanges.value++;
      await tester.pumpAndSettle();
      expect(musicDetailsAsked(forum), [7001, 7002, 7002], reason: 'only the page on top');
      await app.back(tester);
      expect(musicDetailsAsked(forum), [7001, 7002, 7002, 7001]);
      expect(forum.walls, 2, reason: 'the pages share one read of the index');
    });

    testWidgets('a page under another, built again by the window changing, still asks nothing', (tester) async {
      final forum = MusicFakeForum(wall: musicMemberWall);
      final app = await musicShowRelease(tester, forum);
      await tester.tap(_key('bgmmusic-strip-7002'));
      await tester.pumpAndSettle();
      bgmMusicChanges.value++;
      await tester.pumpAndSettle();
      expect(musicDetailsAsked(forum), [7001, 7002, 7002]);
      // The window turns: every page of the navigator is laid out and built again, the one under included.
      tester.view.physicalSize = const Size(5000, 800);
      await tester.pumpAndSettle();
      expect(musicDetailsAsked(forum), [7001, 7002, 7002], reason: 'only the page on top');
      await app.back(tester);
      expect(musicDetailsAsked(forum), [7001, 7002, 7002, 7001]);
    });

    testWidgets('opened again after a change: asked again', (tester) async {
      await musicShowRelease(tester, MusicFakeForum(wall: musicMemberWall), sid: 7002);
      await tester.pumpWidget(const SizedBox());
      bgmMusicChanges.value++;
      final forum = MusicFakeForum(wall: musicMemberWall);
      await musicShowRelease(tester, forum, sid: 7002);
      expect(musicDetailsAsked(forum), [7002]);
    });
  });

  group('the details kept', () {
    test('at most 200: the ones asked first are forgotten', () async {
      final forum = MusicFakeForum(wall: musicMemberWall, release: (_) => musicAnswer(_detail()));
      final repository = forum.repo();
      BgmMusicReleaseDetailsLoader loader(int sid) =>
          BgmMusicReleaseDetailsLoader(repository: repository, sid: sid, onChanged: () {});
      for (var sid = 1; sid <= 200; sid++) {
        await loader(sid).load();
      }
      expect(loader(1).known, isTrue);
      await loader(201).load();
      expect(loader(1).known, isFalse);
      expect(loader(2).known, isTrue);
      expect(loader(201).known, isTrue);
    });
  });

  group('the account changing while the details are asked', () {
    testWidgets('the answer is dropped: nothing of it shows, no wait for good; the page starts over', (
      tester,
    ) async {
      final held = Completer<BgmMusicHttp?>();
      final forum = MusicFakeForum(wall: musicMemberWall, release: (_) => held.future);
      final app = await musicShowRelease(tester, forum, sid: 7002);
      expect(_key('bgmmusic-release-loading'), findsOneWidget);
      // A cookie changed under the app: the repository finds another account at the answer.
      forum.uid = 1001;
      held.complete(musicAnswer(_detail()));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      expect(_key('bgmmusic-release-loading'), findsNothing);
      expect(_key('bgmmusic-release-failed'), findsNothing);
      expect(find.text('制作人员'), findsNothing);
      expect(_key('bgmmusic-release-stores'), findsNothing);
      expect(musicDetailsAsked(forum), [7002]);
      // The account stream tells: the scope starts the page over, which asks for the new account.
      forum.release = null;
      app.auth.switchTo(1001);
      await tester.pumpAndSettle();
      expect(forum.walls, 2);
      expect(musicDetailsAsked(forum), [7002, 7002]);
      expect(find.text('制作人员'), findsOneWidget);
      expect(musicTextOf(tester, 'bgmmusic-release-name'), '示例专辑');
    });
  });
}
