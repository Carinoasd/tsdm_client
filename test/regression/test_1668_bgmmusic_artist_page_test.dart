/// The page of an artist of the music index (music.js `artistView`):
///
/// - The head: the round picture, the artist's own name (never run through the script conversion), the Chinese name
///   under it for a Chinese reader, the link to the person's page on Bangumi; an artist the plugin made up for an
///   imported release has no such page and gets no link.
/// - The releases that have threads, newest first, each with what it is, its year and its number of threads; a
///   release opens its page with the index handed over (no request).
/// - Every thread of those releases, each once, newest first; a thread opens the thread page.
/// - An editor's manage switch: the edit buttons of the threads in the boards they edit.
/// - An artist the index does not have: a plain line with a way to the wall, no failure.
/// - Opened from a link: the page reads the index of its board itself.
library;

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tsdm_client/features/bgmmusic/repository/bgmmusic_shared.dart';
import 'package:tsdm_client/features/bgmmusic/utils/music_choices_store.dart';
import 'package:tsdm_client/features/bgmmusic/view/bgmmusic_artist_page.dart';
import 'package:tsdm_client/features/bgmmusic/widgets/music_index_source.dart';
import 'package:tsdm_client/features/bgmmusic/widgets/music_scope.dart';
import 'package:tsdm_client/features/bgmmusic/widgets/music_tiles.dart';
import 'package:tsdm_client/i18n/strings.g.dart';
import 'package:tsdm_client/routes/screen_paths.dart';
import 'package:tsdm_client/shared/models/data_saver_mode.dart';
import 'package:tsdm_client/utils/chinese_display/chinese_converter.dart';
import 'package:tsdm_client/widgets/failure_view.dart';

import 'fixtures/bgmmusic_p_pages.dart';
import 'fixtures/bgmmusic_pages.dart';

void main() {
  musicPagesSetUp();

  late MusicFakeForum forum;
  late MusicTestApp app;

  /// Show the page of artist [aid] of [wall], opened from a link.
  Future<void> show(
    WidgetTester tester, {
    int aid = 9001,
    Map<String, dynamic> Function() wall = musicMemberWall,
    int? fid = 20,
    AppLocale locale = AppLocale.zhCn,
    ChineseDisplayMode mode = ChineseDisplayMode.off,
  }) async {
    forum = MusicFakeForum(wall: wall);
    app = MusicTestApp(forum);
    await app.pump(
      tester,
      (repo) => BgmMusicArtistPage(
        aid: aid,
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

  group('the head', () {
    testWidgets('the round picture, the name, the Chinese name under it', (tester) async {
      await show(tester);
      final cover = tester.widget<BgmMusicCover>(find.byKey(const ValueKey('bgmmusic-artist-cover')));
      expect(cover.shape, BgmMusicCoverShape.round);
      expect(cover.url, 'https://example.com/person/9001.jpg');
      expect(cover.tapToLoad, isTrue, reason: 'a picture held back by the data saver can be asked for');
      expect(cover.placeholder, 'サンプル歌手');
      expect(musicTextOf(tester, 'bgmmusic-hero-title'), 'サンプル歌手');
      expect(musicHeroAlts(tester), ['示例歌手']);
      expect(find.descendant(of: find.byType(AppBar), matching: find.text('サンプル歌手')), findsOneWidget);
    });

    testWidgets('an English reader gets no Chinese name; an artist without one shows none', (tester) async {
      await show(tester, locale: AppLocale.en);
      expect(musicTextOf(tester, 'bgmmusic-hero-title'), 'サンプル歌手');
      expect(musicHeroAlts(tester), isEmpty);
      await tester.pumpWidget(const SizedBox());
      await show(tester, aid: 9002);
      expect(musicTextOf(tester, 'bgmmusic-hero-title'), 'Sample Composer');
      expect(musicHeroAlts(tester), isEmpty);
    });

    testWidgets("the own name is never converted to the member's script, the Chinese name is", (tester) async {
      musicUseConverters();
      Map<String, dynamic> wall() {
        final w = musicMemberWall();
        // A Japanese name in kanji that the conversion would rewrite, and a Simplified Chinese name.
        ((w['artists'] as Map)['9001'] as Map)
          ..['name'] = '沢野楽団'
          ..['cn'] = '泽野乐团';
        return w;
      }

      await show(tester, wall: wall, mode: ChineseDisplayMode.traditional);
      expect(musicTextOf(tester, 'bgmmusic-hero-title'), '沢野楽団');
      expect(musicHeroAlts(tester), ['澤野樂團']);
      // The app bar too.
      expect(find.descendant(of: find.byType(AppBar), matching: find.text('沢野楽団')), findsOneWidget);
      await tester.pumpWidget(const SizedBox());
      await show(tester, wall: wall, mode: ChineseDisplayMode.simplified);
      expect(musicTextOf(tester, 'bgmmusic-hero-title'), '沢野楽団');
      expect(musicHeroAlts(tester), ['泽野乐团']);
    });

    testWidgets("the link opens the person's page on Bangumi in the browser", (tester) async {
      final launched = musicLaunches();
      await show(tester);
      await tester.tap(find.byKey(const ValueKey('bgmmusic-artist-bangumi')));
      await tester.pumpAndSettle();
      expect(launched, ['https://bgm.tv/person/9001']);
      expect(app.opened, isEmpty, reason: 'no page of the app is opened for it');
    });

    testWidgets('an artist of an imported release has no page on Bangumi: no link', (tester) async {
      await show(tester, aid: 3000000002);
      expect(musicTextOf(tester, 'bgmmusic-hero-title'), '示例乐队');
      expect(find.byKey(const ValueKey('bgmmusic-artist-bangumi')), findsNothing);
      // The rest of the page is there.
      expect(musicStripOf(tester, 'bgmmusic-artist-releases').map((t) => t.id), [3000000001]);
      expect(bgmMusicArtistOnBangumi(2999999999), isTrue);
      expect(bgmMusicArtistOnBangumi(3000000000), isFalse);
    });
  });

  group('the releases', () {
    testWidgets('those with threads, newest first, with its year, what each is and its threads', (tester) async {
      await show(tester);
      expect(musicTextOf(tester, 'bgmmusic-artist-releases-title'), '发行（4）');
      expect(musicStripOf(tester, 'bgmmusic-artist-releases'), [
        (id: 7006, title: 'サンプルシングル', subtitle: '2024 · 插入曲', badge: 1),
        (id: 7002, title: '示例专辑', subtitle: '2024 · 主题曲', badge: 1),
        // The main release of the two singles of one name: its own three threads and the other version's.
        (id: 7001, title: '示例单曲', subtitle: '2024 · 片头曲', badge: 4),
        (id: 7004, title: '示例演唱会 2023', subtitle: '2023 · 演出', badge: 1),
      ]);
    });

    testWidgets('a release without threads is not listed, and the number says so', (tester) async {
      await show(
        tester,
        wall: () {
          final w = musicMemberWall();
          (w['threads'] as List).removeWhere((t) => (t as Map)['id'] == 1004);
          return w;
        },
      );
      expect(musicTextOf(tester, 'bgmmusic-artist-releases-title'), '发行（3）');
      expect(musicStripOf(tester, 'bgmmusic-artist-releases').map((t) => t.id), [7006, 7002, 7001]);
    });

    testWidgets('in English', (tester) async {
      await show(tester, locale: AppLocale.en);
      expect(musicTextOf(tester, 'bgmmusic-artist-releases-title'), 'Releases (4)');
      expect(musicStripOf(tester, 'bgmmusic-artist-releases').first.subtitle, '2024 · Insert song');
    });

    testWidgets('a release opens its page with the index handed over: nothing is asked again', (tester) async {
      await show(tester);
      expect(forum.walls, 1);
      await tester.tap(find.byKey(const ValueKey('bgmmusic-strip-7002')));
      await tester.pumpAndSettle();
      expect(app.router.state.uri.toString(), '/bgmMusicRelease/7002?fid=20');
      expect(forum.walls, 1);
    });
  });

  group('the threads', () {
    testWidgets('every thread of the releases, each once, newest first', (tester) async {
      await show(tester);
      // 1002 is linked to two of the artist's releases, 1007 belongs to the second single.
      expect(musicThreadsShown(tester), [1001, 1002, 1003, 1004, 1007]);
      expect(musicTextOf(tester, 'bgmmusic-artist-threads-title'), '相关帖子（5）');
      expect(musicThreadsEditable(tester), isEmpty);
    });

    testWidgets('a thread opens the thread page', (tester) async {
      await show(tester);
      await tester.tap(find.byKey(const ValueKey('bgmmusic-thread-1003')));
      await tester.pumpAndSettle();
      expect(app.opened, ['${ScreenPaths.threadV1}?tid=1003']);
    });

    testWidgets('an artist whose releases have no thread says so', (tester) async {
      await show(
        tester,
        aid: 9002,
        wall: () {
          final w = musicMemberWall();
          (w['threads'] as List).removeWhere((t) => const [1004, 1005].contains((t as Map)['id']));
          return w;
        },
      );
      expect(find.byKey(const ValueKey('bgmmusic-artist-releases')), findsNothing);
      expect(musicTextOf(tester, 'bgmmusic-artist-threads-title'), '相关帖子（0）');
      expect(find.byKey(const ValueKey('bgmmusic-artist-no-threads')), findsOneWidget);
    });
  });

  group('the manage mode', () {
    testWidgets('a member who edits nothing has no switch and no edit button', (tester) async {
      BgmMusicMemory.manage = true;
      await show(tester);
      expect(find.byKey(const ValueKey('bgmmusic-artist-manage')), findsNothing);
      expect(musicThreadsEditable(tester), isEmpty);
    });

    testWidgets('an editor turns it on: every thread of a board they edit gets its button', (tester) async {
      await show(tester, wall: musicEditorWall);
      final manage = find.byKey(const ValueKey('bgmmusic-artist-manage'));
      expect(tester.widget<IconButton>(manage).isSelected, isFalse);
      expect(musicThreadsEditable(tester), isEmpty);
      expect(tester.widget<IconButton>(manage).style, isNull);
      await tester.tap(manage);
      await tester.pumpAndSettle();
      expect(tester.widget<IconButton>(manage).isSelected, isTrue);
      // On it shows at the button itself, on a tonal background: the app bar's icon colour hides the selected one.
      final context = tester.element(manage);
      final style = tester.widget<IconButton>(manage).style;
      expect(
        style?.backgroundColor?.resolve({WidgetState.selected}),
        Theme.of(context).colorScheme.secondaryContainer,
      );
      expect(BgmMusicMemory.manage, isTrue, reason: 'kept for the account, as on the wall');
      expect(musicThreadsEditable(tester), [1001, 1002, 1003, 1004, 1007]);
      // The editor is opened for the thread's board, with the index.
      await tester.tap(find.byKey(const ValueKey('bgmmusic-thread-edit-1003')));
      await tester.pumpAndSettle();
      expect(app.opened, ['/bgmMusicAssign/1003?fid=22']);
      expect(app.extras.single, isA<BgmMusicIndexSource>());
      await app.back(tester);
      await tester.tap(manage);
      await tester.pumpAndSettle();
      expect(musicThreadsEditable(tester), isEmpty);
    });

    testWidgets('only the threads of the boards they edit', (tester) async {
      BgmMusicMemory.manage = true;
      await show(
        tester,
        wall: () => musicEditorWall()
          ..['edit'] = {
            'url': 'plugin.php?id=bgmmusic:mod',
            'fids': [21],
          },
      );
      // 1003 and 1004 are in board 22.
      expect(musicThreadsEditable(tester), [1001, 1002, 1007]);
    });
  });

  group('reading again', () {
    testWidgets('a pull reads the index again', (tester) async {
      await show(tester);
      expect(forum.walls, 1);
      await musicPull(tester, find.byKey(const ValueKey('bgmmusic-artist-list')));
      expect(forum.walls, 2);
    });

    testWidgets('F5 reads the index again', (tester) async {
      forum = MusicFakeForum(wall: musicMemberWall);
      app = MusicTestApp(forum);
      await app.pump(
        tester,
        (repo) => BgmMusicArtistPage(aid: 9001, fid: 20, repository: repo, dataSaver: DataSaverMode.always),
        currentUid: () => forum.uid,
        shortcuts: true,
      );
      expect(forum.walls, 1);
      await tester.sendKeyEvent(LogicalKeyboardKey.f5);
      await tester.pumpAndSettle();
      expect(forum.walls, 2);
    });

    testWidgets('the not-found line is pulled too: an artist matched meanwhile shows', (tester) async {
      var matched = false;
      forum = MusicFakeForum(
        wall: () {
          final w = musicMemberWall();
          if (!matched) (w['artists'] as Map).remove('9001');
          return w;
        },
      );
      app = MusicTestApp(forum);
      await app.pump(
        tester,
        (repo) => BgmMusicArtistPage(
          aid: 9001,
          fid: 20,
          repository: repo,
          dataSaver: DataSaverMode.always,
          currentUid: () => forum.uid,
        ),
        currentUid: () => forum.uid,
      );
      expect(find.byKey(const ValueKey('bgmmusic-artist-not-found')), findsOneWidget);
      matched = true;
      await musicPull(tester, find.byKey(const ValueKey('bgmmusic-artist-not-found')));
      expect(forum.walls, 2);
      expect(musicTextOf(tester, 'bgmmusic-hero-title'), 'サンプル歌手');
    });
  });

  group('an artist the index does not have', () {
    testWidgets('a plain line and a way to the wall of the board, no failure', (tester) async {
      await show(tester, aid: 4);
      expect(find.byKey(const ValueKey('bgmmusic-artist-not-found')), findsOneWidget);
      expect(find.text('索引里没有这位艺术家'), findsOneWidget);
      expect(find.byType(FailureView), findsNothing);
      expect(find.byKey(const ValueKey('bgmmusic-artist-manage')), findsNothing);
      expect(forum.gets.where((u) => u.contains('do=artist')), isEmpty, reason: 'no summary is asked for nobody');
      await tester.tap(find.text('前往音乐墙'));
      await tester.pumpAndSettle();
      expect(app.router.state.uri.toString(), '${ScreenPaths.bgmMusicWall}?fid=20');
      expect(forum.walls, 1, reason: 'the wall is handed the index');
    });

    testWidgets('opened from a wall, the button goes back down to that wall', (tester) async {
      forum = MusicFakeForum(wall: musicMemberWall);
      app = MusicTestApp(forum);
      late BgmMusicSession wall;
      await app.pump(
        tester,
        (repo) => BgmMusicScope(
          fid: 20,
          wall: true,
          repository: repo,
          dataSaver: DataSaverMode.always,
          currentUid: () => forum.uid,
          builder: (context, session) {
            wall = session;
            return Scaffold(body: session.body((_) => const Text('the wall')));
          },
        ),
      );
      unawaited(wall.open<void>(ScreenPaths.bgmMusicArtist, pathParameters: {'aid': '4'}));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('bgmmusic-artist-not-found')), findsOneWidget);
      await tester.tap(find.text('前往音乐墙'));
      await tester.pumpAndSettle();
      expect(app.router.state.uri.toString(), '/');
      expect(find.text('the wall'), findsOneWidget);
      expect(forum.walls, 1);
    });
  });

  group('opened from a link', () {
    testWidgets('it reads the index of its board, waits, then shows', (tester) async {
      final held = Completer<Object?>();
      forum = MusicFakeForum(wall: () => held.future);
      app = MusicTestApp(forum);
      await app.pump(
        tester,
        (repo) => BgmMusicArtistPage(aid: 9001, fid: 21, repository: repo, dataSaver: DataSaverMode.always),
        currentUid: () => forum.uid,
        settle: false,
      );
      expect(forum.gets, ['$bgmMusicApiUrl&do=list&fid=21']);
      expect(find.byType(CircularProgressIndicator), findsOneWidget);
      expect(find.text('艺术家'), findsOneWidget, reason: 'the title before the name is known');
      held.complete(musicMemberWall());
      await tester.pumpAndSettle();
      expect(musicTextOf(tester, 'bgmmusic-hero-title'), 'サンプル歌手');
      expect(musicThreadsShown(tester), hasLength(5));
    });

    testWidgets('without a board: every music board, and the pages it opens have none either', (tester) async {
      await show(tester, fid: null);
      expect(forum.gets.first, '$bgmMusicApiUrl&do=list');
      await tester.tap(find.byKey(const ValueKey('bgmmusic-strip-7001')));
      await tester.pumpAndSettle();
      expect(app.router.state.uri.toString(), '/bgmMusicRelease/7001');
    });

    testWidgets('an index that cannot be shown is a failure of the scope, not the not-found line', (tester) async {
      forum = MusicFakeForum(wall: () => (status: 404, data: '{"error":"forum_disabled"}'));
      app = MusicTestApp(forum);
      await app.pump(
        tester,
        (repo) => BgmMusicArtistPage(aid: 9001, fid: 20, repository: repo, dataSaver: DataSaverMode.always),
        currentUid: () => forum.uid,
      );
      expect(find.byType(FailureView), findsOneWidget);
      expect(find.byKey(const ValueKey('bgmmusic-artist-not-found')), findsNothing);
    });
  });
}
