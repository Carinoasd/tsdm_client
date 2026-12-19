/// The page of a work of the music index (music.js `workView`):
///
/// - The head: the poster, the name in the reader's language, the other names, what kind of work it is, its date,
///   the link to Bangumi, and a button to the anime index's page of the work only when a board of it has the work.
/// - Its music grouped by what it is to the work, the groups in the plugin's order with "related music" last, in a
///   group the earliest release first; each release with its artists and year, opening its page with the index
///   handed over.
/// - No thread is listed here (they are on each release's page).
/// - A work the index does not have: a plain line with a way to the wall.
library;

import 'dart:async';

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tsdm_client/features/bgmmusic/repository/bgmmusic_shared.dart';
import 'package:tsdm_client/features/bgmmusic/view/bgmmusic_work_page.dart';
import 'package:tsdm_client/features/bgmmusic/widgets/music_index_source.dart';
import 'package:tsdm_client/features/bgmmusic/widgets/music_tiles.dart';
import 'package:tsdm_client/i18n/strings.g.dart';
import 'package:tsdm_client/routes/screen_paths.dart';
import 'package:tsdm_client/shared/models/data_saver_mode.dart';
import 'package:tsdm_client/utils/chinese_display/chinese_converter.dart';
import 'package:tsdm_client/widgets/failure_view.dart';

import 'fixtures/bgmmusic_p_pages.dart';
import 'fixtures/bgmmusic_pages.dart';

/// The sample wall with most releases made music of work 5001: two openings, an ending, a soundtrack, and a concert
/// that is related without saying how.
Map<String, dynamic> _groupedWall() {
  final w = musicMemberWall();
  final r = w['releases'] as Map;
  void of(String sid, String relation) => (r[sid] as Map)['w'] = [
    [5001, relation],
  ];
  // 7001 stays an opening (片头曲, 2024-01-10).
  of('3000000001', '片头曲'); // 2024-02-14
  of('7002', '片尾曲');
  of('7003', '原声集');
  of('7004', '');
  return w;
}

void main() {
  musicPagesSetUp();

  late MusicFakeForum forum;
  late MusicTestApp app;

  Future<void> show(
    WidgetTester tester, {
    int sid = 5001,
    Map<String, dynamic> Function() wall = musicMemberWall,
    int? fid = 20,
    AppLocale locale = AppLocale.zhCn,
    ChineseDisplayMode mode = ChineseDisplayMode.off,
  }) async {
    forum = MusicFakeForum(wall: wall);
    app = MusicTestApp(forum);
    await app.pump(
      tester,
      (repo) => BgmMusicWorkPage(
        sid: sid,
        fid: fid,
        repository: repo,
        dataSaver: DataSaverMode.always,
        currentUid: () => forum.uid,
      ),
      locale: locale,
      chineseDisplay: mode,
      currentUid: () => forum.uid,
    );
  }

  /// The groups shown, in order: `op`, `ed`, … and `other`.
  List<String> groups(WidgetTester tester) => [
    for (final e in find.byWidgetPredicate((w) => w.key.toString().contains('bgmmusic-work-group-')).evaluate())
      (e.widget.key! as ValueKey<String>).value.split('-').last,
  ];

  group('the head', () {
    testWidgets('the poster, the name, the other name, the family, the date', (tester) async {
      await show(tester);
      final cover = tester.widget<BgmMusicCover>(find.byKey(const ValueKey('bgmmusic-work-cover')));
      expect(cover.shape, BgmMusicCoverShape.portrait);
      expect(cover.url, 'https://example.com/cover/5001.jpg');
      expect(cover.tapToLoad, isTrue);
      expect(musicTextOf(tester, 'bgmmusic-hero-title'), '示例作品');
      expect(musicHeroAlts(tester), ['サンプル作品']);
      expect(musicTextOf(tester, 'bgmmusic-work-family'), '动画');
      expect(musicTextOf(tester, 'bgmmusic-work-date'), '2024-01-06');
      expect(find.descendant(of: find.byType(AppBar), matching: find.text('示例作品')), findsOneWidget);
    });

    testWidgets('the names by language', (tester) async {
      await show(tester, locale: AppLocale.en);
      expect(musicTextOf(tester, 'bgmmusic-hero-title'), 'Sample Work');
      expect(musicHeroAlts(tester), ['サンプル作品', '示例作品']);
      expect(musicTextOf(tester, 'bgmmusic-work-family'), 'Anime');
      // The app bar names it as the head does.
      expect(find.descendant(of: find.byType(AppBar), matching: find.text('Sample Work')), findsOneWidget);
      await tester.pumpWidget(const SizedBox());
      await show(tester, locale: AppLocale.zhTw);
      expect(musicTextOf(tester, 'bgmmusic-hero-title'), '示例作品（台）');
      expect(musicHeroAlts(tester), ['サンプル作品', '示例作品']);
      expect(find.descendant(of: find.byType(AppBar), matching: find.text('示例作品（台）')), findsOneWidget);
    });

    testWidgets("the original name is never converted to the member's script, the Chinese one is", (tester) async {
      musicUseConverters();
      await show(
        tester,
        sid: 5002,
        wall: () {
          final w = musicMemberWall();
          ((w['works'] as Map)['5002'] as Map)
            ..['ja'] = '沢野楽団'
            ..['cn'] = '泽野乐团';
          return w;
        },
        mode: ChineseDisplayMode.traditional,
      );
      expect(musicTextOf(tester, 'bgmmusic-hero-title'), '澤野樂團');
      expect(musicHeroAlts(tester), ['沢野楽団']);
      expect(find.descendant(of: find.byType(AppBar), matching: find.text('澤野樂團')), findsOneWidget);
    });

    testWidgets('the family of a game, a drama and a film; a work without a date shows none', (tester) async {
      for (final (sid, family) in [(5002, '游戏'), (5003, '日剧'), (5004, '电影')]) {
        await show(tester, sid: sid);
        expect(musicTextOf(tester, 'bgmmusic-work-family'), family, reason: '$sid');
        await tester.pumpWidget(const SizedBox());
      }
      await show(
        tester,
        sid: 5002,
        wall: () {
          final w = musicMemberWall();
          ((w['works'] as Map)['5002'] as Map)['d'] = '';
          return w;
        },
      );
      expect(find.byKey(const ValueKey('bgmmusic-work-date')), findsNothing);
    });

    testWidgets("the link opens the work's page on Bangumi in the browser", (tester) async {
      final launched = musicLaunches();
      await show(tester, sid: 5002);
      await tester.tap(find.byKey(const ValueKey('bgmmusic-work-bangumi')));
      await tester.pumpAndSettle();
      expect(launched, ['https://bgm.tv/subject/5002']);
      expect(app.opened, isEmpty);
    });

    testWidgets('a work the anime index has: the button opens its page there, of that board', (tester) async {
      await show(tester);
      expect(find.text('在番剧索引中查看'), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('bgmmusic-work-open-anime')));
      await tester.pumpAndSettle();
      // The anime index's board (11), not the music board the page was opened for (20).
      expect(app.opened, ['/bgmIndexWork/5001?fid=11']);
    });

    testWidgets('a work the anime index does not have: no button', (tester) async {
      await show(tester, sid: 5002);
      expect(find.byKey(const ValueKey('bgmmusic-work-open-anime')), findsNothing);
    });
  });

  group('the music', () {
    testWidgets("the groups in the plugin's order with their titles, related music last", (tester) async {
      await show(tester, wall: _groupedWall);
      expect(groups(tester), ['op', 'ed', 'ost', 'other']);
      expect(
        [for (final g in groups(tester)) musicTextOf(tester, 'bgmmusic-work-group-$g')],
        ['片头曲', '片尾曲', '原声', '相关音乐'],
      );
      // The titles stand in that order down the page.
      final tops = [
        for (final g in groups(tester)) tester.getTopLeft(find.byKey(ValueKey('bgmmusic-work-group-$g'))).dy,
      ];
      expect(tops, [...tops]..sort());
    });

    testWidgets('in a group the earliest release first, each with its year, artists and threads', (tester) async {
      await show(tester, wall: _groupedWall);
      expect(musicStripOf(tester, 'bgmmusic-work-releases-op'), [
        (id: 7001, title: '示例单曲', subtitle: '2024 · サンプル歌手', badge: 4),
        (id: 3000000001, title: 'Sample Digital Single', subtitle: '2024 · 示例乐队', badge: 1),
      ]);
      expect(musicStripOf(tester, 'bgmmusic-work-releases-ed'), [
        (id: 7002, title: '示例专辑', subtitle: '2024 · サンプル歌手', badge: 1),
      ]);
      expect(musicStripOf(tester, 'bgmmusic-work-releases-ost').single.subtitle, '2022 · Sample Composer');
      // Two artists.
      expect(
        musicStripOf(tester, 'bgmmusic-work-releases-other').single.subtitle,
        '2023 · サンプル歌手 / Sample Composer',
      );
    });

    testWidgets('in English', (tester) async {
      await show(tester, wall: _groupedWall, locale: AppLocale.en);
      expect(
        [for (final g in groups(tester)) musicTextOf(tester, 'bgmmusic-work-group-$g')],
        ['Opening', 'Ending', 'Soundtrack', 'Music'],
      );
    });

    testWidgets('no thread is listed on the page', (tester) async {
      await show(tester, wall: _groupedWall);
      expect(find.byType(BgmMusicThreadRow), findsNothing);
      expect(find.byType(BgmMusicThreadsSliver), findsNothing);
    });

    testWidgets('a release without threads is in no group; a work left with none says so', (tester) async {
      await show(
        tester,
        sid: 5002,
        wall: () {
          final w = musicMemberWall();
          (w['threads'] as List).removeWhere((t) => (t as Map)['id'] == 1005);
          return w;
        },
      );
      expect(groups(tester), isEmpty);
      expect(find.text('没有相关音乐'), findsOneWidget);
      await tester.pumpWidget(const SizedBox());
      await show(tester, sid: 5002);
      expect(groups(tester), ['ost']);
      expect(find.byKey(const ValueKey('bgmmusic-work-no-music')), findsNothing);
    });

    testWidgets('a release opens its page with the index handed over: nothing is asked again', (tester) async {
      await show(tester, wall: _groupedWall);
      await tester.tap(find.byKey(const ValueKey('bgmmusic-strip-3000000001')));
      await tester.pumpAndSettle();
      expect(app.router.state.uri.toString(), '/bgmMusicRelease/3000000001?fid=20');
      expect(forum.walls, 1);
      expect(forum.gets.where((u) => u.contains('do=list')).single, '$bgmMusicApiUrl&do=list&fid=20');
    });
  });

  group('reading again and the mouse', () {
    testWidgets('a pull reads the index again', (tester) async {
      await show(tester);
      expect(forum.walls, 1);
      await musicPull(tester, find.byKey(const ValueKey('bgmmusic-work-list')));
      expect(forum.walls, 2);
    });

    testWidgets(
      'on a desktop a mouse drags a row of releases, and a scrollbar shows there is more',
      variant: TargetPlatformVariant.only(TargetPlatform.linux),
      (tester) async {
        Map<String, dynamic> wall() {
          final w = _groupedWall();
          final releases = w['releases'] as Map;
          final threads = w['threads'] as List;
          // Twenty more openings: far wider than the window.
          for (var i = 0; i < 20; i++) {
            final sid = 7100 + i;
            releases['$sid'] = {
              ...(releases['7001'] as Map),
              'id': sid,
              'ja': 'Single $i',
              'cn': 'Single $i',
              'in': <int>[],
            };
            threads.add({
              ...(threads.first as Map),
              'id': 1100 + i,
              'sids': [sid],
            });
          }
          return w;
        }

        await show(tester, wall: wall);
        final strip = find.byKey(const ValueKey('bgmmusic-work-releases-op'));
        expect(find.descendant(of: strip, matching: find.byType(Scrollbar)), findsOneWidget);
        final row = tester.state<ScrollableState>(find.descendant(of: strip, matching: find.byType(Scrollable)));
        expect(row.position.pixels, 0);
        await tester.dragFrom(
          tester.getCenter(strip),
          const Offset(-300, 0),
          kind: PointerDeviceKind.mouse,
        );
        await tester.pumpAndSettle();
        expect(row.position.pixels, greaterThan(100));
      },
    );
  });

  group('a work the index does not have', () {
    testWidgets('a plain line and a way to the wall, no failure', (tester) async {
      await show(tester, sid: 4);
      expect(find.byKey(const ValueKey('bgmmusic-work-not-found')), findsOneWidget);
      expect(find.text('索引里没有这部作品'), findsOneWidget);
      expect(find.byType(FailureView), findsNothing);
      expect(find.descendant(of: find.byType(AppBar), matching: find.text('作品')), findsOneWidget);
      await tester.tap(find.text('前往音乐墙'));
      await tester.pumpAndSettle();
      expect(app.router.state.uri.toString(), '${ScreenPaths.bgmMusicWall}?fid=20');
      expect(forum.walls, 1);
      expect(app.extras, isEmpty);
    });

    testWidgets('opened with the index of a wall handed over, it asks nothing', (tester) async {
      // A release page is opened from the work page; going on from there to another work shares the same index.
      await show(tester);
      final source = BgmMusicIndexSource(repository: forum.repo(), fid: 20)..retain();
      addTearDown(source.release);
      await source.load();
      expect(forum.walls, 2);
      unawaited(
        app.router.pushNamed(
          ScreenPaths.bgmMusicWork,
          pathParameters: {'sid': '5004'},
          queryParameters: {'fid': '20'},
          extra: source,
        ),
      );
      await tester.pumpAndSettle();
      expect(musicTextOf(tester, 'bgmmusic-hero-title'), '示例电影');
      expect(forum.walls, 2);
    });
  });
}
