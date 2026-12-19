/// The release page of the music index, what it shows from the index alone (music.js `releaseView`):
///
/// - The head: the name by language (the Chinese one for a Chinese reader, the original otherwise) with the other
///   name under it; a Chinese name follows the member's script, an original name never does; the date; what the
///   release is (its roles, its kind once); the link to Bangumi, or to the source's page with a note when Bangumi
///   does not have the release, the source worded where it has no brand; no link without an address.
/// - Its artists and its works ("role · work"), each opening its page; its editions; the releases of the same name
///   and the albums that hold it, each opening that release. Every page opened is handed the index: the wall is
///   asked once.
/// - Opened from a link the page reads the index of its board itself, with the scope's wait and failures.
/// - A release the index does not have is said so with a way to the wall, and no details are asked.
/// - A version hidden behind a same-name release has its own page with its own threads.
library;

import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:talker_flutter/talker_flutter.dart';
import 'package:tsdm_client/features/bgmmusic/repository/bgmmusic_shared.dart';
import 'package:tsdm_client/features/bgmmusic/view/bgmmusic_release_page.dart';
import 'package:tsdm_client/features/bgmmusic/view/bgmmusic_wall_page.dart';
import 'package:tsdm_client/features/bgmmusic/widgets/music_scope.dart';
import 'package:tsdm_client/i18n/strings.g.dart';
import 'package:tsdm_client/instance.dart';
import 'package:tsdm_client/routes/screen_paths.dart';
import 'package:tsdm_client/shared/models/data_saver_mode.dart';
import 'package:tsdm_client/utils/chinese_display/chinese_converter.dart';
import 'package:tsdm_client/utils/chinese_display/chinese_display.dart';

import 'fixtures/bgmmusic_pages.dart';
import 'fixtures/bgmmusic_r_release.dart';

Finder _key(String key) => find.byKey(ValueKey(key));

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

  /// Where the router is.
  String at(MusicTestApp app) => app.router.state.uri.toString();

  group('the head', () {
    testWidgets('a Chinese reader: the Chinese name, the original under it, the date, what it is', (tester) async {
      await musicShowRelease(tester, MusicFakeForum(wall: musicMemberWall));
      expect(musicTextOf(tester, 'bgmmusic-release-name'), '示例单曲');
      expect(find.widgetWithText(AppBar, '示例单曲'), findsOneWidget);
      final head = _key('bgmmusic-release-name').evaluate().single.widget;
      expect(head, isA<SelectableText>());
      // The other name right under the name.
      final alt = find.text('サンプルシングル').first;
      expect(tester.getTopLeft(alt).dy, greaterThan(tester.getTopLeft(_key('bgmmusic-release-name')).dy));
      expect(tester.getTopLeft(alt).dy, lessThan(tester.getTopLeft(_key('bgmmusic-release-tags')).dy));
      expect(tester.widget<Text>(_key('bgmmusic-release-date')).data, '2024-01-10');
      // Tagged OP and Single, of kind single: the role of its work, and "single" once.
      final tags = _key('bgmmusic-release-tags');
      expect(find.descendant(of: tags, matching: find.text('片头曲')), findsOneWidget);
      expect(find.descendant(of: tags, matching: find.text('单曲')), findsOneWidget);
      final texts = tester.widgetList<Text>(find.descendant(of: tags, matching: find.byType(Text))).map((t) => t.data);
      expect(texts, ['2024-01-10', '片头曲', '单曲'], reason: "the date, the roles in the plugin's order, the kind");
    });

    testWidgets('a kind no role says is added after the roles; a concert is Live', (tester) async {
      final wall = musicMemberWall();
      // An album that is the theme song of a drama.
      await musicShowRelease(tester, MusicFakeForum(wall: () => wall), sid: 7002);
      final tags = _key('bgmmusic-release-tags');
      final texts = tester.widgetList<Text>(find.descendant(of: tags, matching: find.byType(Text))).map((t) => t.data);
      expect(texts, ['2024-03-20', '主题曲', '专辑']);
    });

    testWidgets('an English reader: the original name, the Chinese one under it', (tester) async {
      await musicShowRelease(tester, MusicFakeForum(wall: musicMemberWall), locale: AppLocale.en);
      expect(musicTextOf(tester, 'bgmmusic-release-name'), 'サンプルシングル');
      expect(find.text('示例单曲'), findsWidgets);
      expect(find.text('Opening'), findsOneWidget);
      expect(find.text('Opening · Sample Work'), findsOneWidget);
    });

    testWidgets("the member's script: a Chinese name is converted, an original name never", (tester) async {
      final wall = musicMemberWall();
      musicReleaseIn(wall, 7001)
        ..['ja'] = '紅蓮華の歌'
        ..['cn'] = '红莲华';
      ChineseDisplay.instance.useConverters(
        t2s: ChineseConverter.parse(File(chineseDisplayT2sAsset).readAsStringSync()),
        s2t: ChineseConverter.parse(File(chineseDisplayS2tAsset).readAsStringSync()),
      );
      await musicShowRelease(
        tester,
        MusicFakeForum(wall: () => wall),
        locale: AppLocale.zhTw,
        chineseDisplay: ChineseDisplayMode.traditional,
      );
      expect(musicTextOf(tester, 'bgmmusic-release-name'), '紅蓮華');
      expect(find.text('紅蓮華の歌'), findsWidgets);
      await tester.pumpWidget(const SizedBox());
      musicReleaseSetUp();
      // To Simplified: the Japanese name keeps its kanji.
      await musicShowRelease(
        tester,
        MusicFakeForum(wall: () => wall),
        chineseDisplay: ChineseDisplayMode.simplified,
      );
      expect(musicTextOf(tester, 'bgmmusic-release-name'), '红莲华');
      expect(find.text('紅蓮華の歌'), findsWidgets);
      expect(find.text('红莲华の歌'), findsNothing);
    });

    testWidgets('the link goes to Bangumi for a release Bangumi has', (tester) async {
      final launched = musicCatchLaunches();
      await musicShowRelease(tester, MusicFakeForum(wall: musicMemberWall));
      expect(find.descendant(of: _key('bgmmusic-release-link'), matching: find.text('Bangumi')), findsOneWidget);
      expect(_key('bgmmusic-release-source-note'), findsNothing);
      await tester.tap(_key('bgmmusic-release-link'));
      await tester.pumpAndSettle();
      expect(launched, ['https://bgm.tv/subject/7001']);
    });

    testWidgets("a release Bangumi does not have: the source's page, with the note", (tester) async {
      final launched = musicCatchLaunches();
      await musicShowRelease(tester, MusicFakeForum(wall: musicMemberWall), sid: 3000000001);
      expect(find.descendant(of: _key('bgmmusic-release-link'), matching: find.text('OTOTOY')), findsOneWidget);
      expect(tester.widget<Text>(_key('bgmmusic-release-source-note')).data, 'Bangumi 未收录，资料来自此处');
      await tester.tap(_key('bgmmusic-release-link'));
      await tester.pumpAndSettle();
      expect(launched, ['https://example.com/ototoy/_/default/p/100001']);
    });

    for (final (source, label) in [
      ('shop', '官方商店'),
      ('sonyselect', '索尼精选'),
      ('asobistore', 'アソビストア'),
      ('manual', '资料来源'),
      ('newstore', 'newstore'),
    ]) {
      testWidgets('a source without a brand is worded: $source', (tester) async {
        final wall = musicMemberWall();
        musicReleaseIn(wall, 3000000001)
          ..['src'] = source
          ..['url'] = 'https://example.com/shop/1';
        await musicShowRelease(tester, MusicFakeForum(wall: () => wall), sid: 3000000001);
        expect(find.descendant(of: _key('bgmmusic-release-link'), matching: find.text(label)), findsOneWidget);
      });
    }

    testWidgets('no link, and no note, without an address that can be linked', (tester) async {
      final wall = musicMemberWall();
      musicReleaseIn(wall, 3000000001)
        ..['src'] = 'manual'
        ..['url'] = 'javascript:alert(1)';
      await musicShowRelease(tester, MusicFakeForum(wall: () => wall), sid: 3000000001);
      expect(musicTextOf(tester, 'bgmmusic-release-name'), 'Sample Digital Single');
      expect(_key('bgmmusic-release-link'), findsNothing);
      expect(_key('bgmmusic-release-source-note'), findsNothing);
    });
  });

  group('the lists from the index', () {
    testWidgets('the artists, each opening its page with the index handed over', (tester) async {
      final forum = MusicFakeForum(wall: musicMemberWall);
      final app = await musicShowRelease(tester, forum, sid: 7004);
      final chips = _key('bgmmusic-release-artists');
      expect(
        tester.widgetList<Text>(find.descendant(of: chips, matching: find.byType(Text))).map((t) => t.data),
        ['サンプル歌手', 'Sample Composer'],
      );
      await tester.tap(_key('bgmmusic-release-artist-9002'));
      await tester.pumpAndSettle();
      expect(at(app), '/bgmMusicArtist/9002?fid=20');
      expect(forum.walls, 1, reason: 'the index is handed over');
    });

    testWidgets('the works with what the release is to each, each opening its page', (tester) async {
      final forum = MusicFakeForum(wall: musicMemberWall);
      final app = await musicShowRelease(tester, forum);
      expect(
        find.descendant(of: _key('bgmmusic-release-work-5001'), matching: find.text('片头曲 · 示例作品')),
        findsOneWidget,
      );
      await tester.tap(_key('bgmmusic-release-work-5001'));
      await tester.pumpAndSettle();
      expect(at(app), '/bgmMusicWork/5001?fid=20');
      expect(forum.walls, 1);
    });

    testWidgets('a relation that is no role: the work alone; no artists, no works: no chips', (tester) async {
      final wall = musicMemberWall();
      musicReleaseIn(wall, 7003)['w'] = [
        [5002, '关联'],
      ];
      musicReleaseIn(wall, 7001)
        ..['ar'] = <int>[]
        ..['w'] = <Object>[];
      await musicShowRelease(tester, MusicFakeForum(wall: () => wall), sid: 7003);
      expect(find.descendant(of: _key('bgmmusic-release-work-5002'), matching: find.text('示例游戏')), findsOneWidget);
      await tester.pumpWidget(const SizedBox());
      musicReleaseSetUp();
      await musicShowRelease(tester, MusicFakeForum(wall: () => wall));
      expect(_key('bgmmusic-release-artists'), findsNothing);
      expect(_key('bgmmusic-release-works'), findsNothing);
    });

    testWidgets('the editions: CD or download, date, tracks, and what a CD comes with', (tester) async {
      await musicShowRelease(tester, MusicFakeForum(wall: musicMemberWall));
      expect(find.text('版本'), findsOneWidget);
      expect(musicTextOf(tester, 'bgmmusic-release-edition-0'), '配信  2023-12-20 · 1曲 · 24bit/96kHz');
      // A plain CD says nothing more.
      expect(musicTextOf(tester, 'bgmmusic-release-edition-1'), 'CD  2024-01-10 · 4曲');
      await tester.pumpWidget(const SizedBox());
      musicReleaseSetUp();
      await musicShowRelease(tester, MusicFakeForum(wall: musicMemberWall), sid: 7002);
      expect(musicTextOf(tester, 'bgmmusic-release-edition-0'), 'CD  2024-03-20 · 12曲 · 24bit/48kHz');
      await tester.pumpWidget(const SizedBox());
      musicReleaseSetUp();
      // A concert of the sample has none: no heading either.
      await musicShowRelease(tester, MusicFakeForum(wall: musicMemberWall), sid: 7004);
      expect(find.text('版本'), findsNothing);
    });

    testWidgets('the releases of the same name, itself first; another opens over this page', (tester) async {
      final forum = MusicFakeForum(wall: musicMemberWall);
      final app = await musicShowRelease(tester, forum);
      expect(find.text('同名发行'), findsOneWidget);
      final strip = _key('bgmmusic-release-versions');
      final own = find.descendant(of: strip, matching: _key('bgmmusic-strip-7001'));
      final other = find.descendant(of: strip, matching: _key('bgmmusic-strip-7006'));
      expect(tester.getTopLeft(own).dx, lessThan(tester.getTopLeft(other).dx));
      expect(find.descendant(of: own, matching: find.text('配信 1曲 + CD 4曲 · 2024-01-10')), findsOneWidget);
      expect(find.descendant(of: other, matching: find.text('CD 2曲 · 2024-06-05')), findsOneWidget);
      // Its own tile leads nowhere.
      await tester.tap(own);
      await tester.pumpAndSettle();
      expect(at(app), '/');
      await tester.tap(other);
      await tester.pumpAndSettle();
      expect(at(app), '/bgmMusicRelease/7006?fid=20');
      expect(forum.walls, 1, reason: 'the index is handed over');
      expect(musicDetailsAsked(forum), [7001, 7006]);
      // Back: the page under it is still there (a page pushed, as the plugin stacks its layers).
      await app.back(tester);
      expect(musicTextOf(tester, 'bgmmusic-release-name'), '示例单曲');
    });

    testWidgets('the albums that hold it, each with its kind and year, opening that release', (tester) async {
      final forum = MusicFakeForum(wall: musicMemberWall);
      final app = await musicShowRelease(tester, forum);
      expect(find.text('收录于'), findsOneWidget);
      final album = find.descendant(of: _key('bgmmusic-release-within'), matching: _key('bgmmusic-strip-7002'));
      expect(find.descendant(of: album, matching: find.text('专辑 · 2024')), findsOneWidget);
      await tester.tap(album);
      await tester.pumpAndSettle();
      expect(at(app), '/bgmMusicRelease/7002?fid=20');
      expect(forum.walls, 1);
      // The album's own page: neither list.
      expect(find.text('收录于'), findsNothing);
      expect(find.text('同名发行'), findsNothing);
    });
  });

  testWidgets('the editions of each same-name release have two lines, before the date', (tester) async {
    await musicShowRelease(tester, MusicFakeForum(wall: musicMemberWall), size: const Size(400, 800));
    Text lineOf(String strip, int sid) => tester.widget<Text>(
      find
          .descendant(
            of: find.descendant(of: _key(strip), matching: _key('bgmmusic-strip-$sid')),
            matching: find.byType(Text),
            skipOffstage: false,
          )
          .last,
    );
    expect(lineOf('bgmmusic-release-versions', 7001).data, '配信 1曲 + CD 4曲 · 2024-01-10');
    expect(lineOf('bgmmusic-release-versions', 7001).maxLines, 2);
    expect(lineOf('bgmmusic-release-versions', 7006).maxLines, 2);
    // A strip whose second line is short keeps one.
    expect(lineOf('bgmmusic-release-within', 7002).maxLines, 1);
    expect(tester.takeException(), isNull);
  });

  testWidgets('a cover held back by the data saver: its load button, no cut name behind it', (tester) async {
    await musicShowRelease(tester, MusicFakeForum(wall: musicMemberWall), size: const Size(400, 800));
    final cover = _key('bgmmusic-release-cover');
    expect(find.descendant(of: cover, matching: find.byType(IconButton)), findsOneWidget);
    expect(find.descendant(of: cover, matching: find.text('示例单曲')), findsNothing);
    await tester.pumpWidget(const SizedBox());
    musicReleaseSetUp();
    // No picture at all: the name stands in for it.
    final wall = musicMemberWall();
    musicReleaseIn(wall, 7001)['img'] = '';
    await musicShowRelease(tester, MusicFakeForum(wall: () => wall), size: const Size(400, 800));
    expect(find.descendant(of: cover, matching: find.text('示例单曲')), findsOneWidget);
  });

  group('opened from a link', () {
    testWidgets('it reads the index of its board itself, waiting meanwhile', (tester) async {
      final held = Completer<Object?>();
      final forum = MusicFakeForum(wall: () => held.future);
      await musicShowRelease(tester, forum, settle: false);
      expect(forum.gets, ['$bgmMusicApiUrl&do=list&fid=20']);
      expect(find.byType(CircularProgressIndicator), findsOneWidget);
      expect(find.widgetWithText(AppBar, '发行'), findsOneWidget);
      held.complete(musicMemberWall());
      await tester.pumpAndSettle();
      expect(musicTextOf(tester, 'bgmmusic-release-name'), '示例单曲');
      expect(forum.walls, 1);
    });

    testWidgets('without a board: every music board', (tester) async {
      final forum = MusicFakeForum(wall: musicMemberWall);
      await musicShowRelease(tester, forum, fid: null);
      expect(forum.gets.first, '$bgmMusicApiUrl&do=list');
      expect(musicTextOf(tester, 'bgmmusic-release-name'), '示例单曲');
    });

    testWidgets("an index that cannot be shown: the scope's failure, no details asked", (tester) async {
      final forum = MusicFakeForum(wall: () => musicAnswer({'error': 'forum_disabled'}, status: 404));
      await musicShowRelease(tester, forum);
      expect(find.text('该版块未启用音乐索引'), findsOneWidget);
      expect(musicDetailsAsked(forum), isEmpty);
      expect(_key('bgmmusic-release-missing'), findsNothing);
    });
  });

  group('a release the index does not have', () {
    testWidgets('is said so, with a way to the wall; nothing is asked about it', (tester) async {
      final forum = MusicFakeForum(wall: musicMemberWall);
      final app = await musicShowRelease(tester, forum, sid: 4242);
      expect(_key('bgmmusic-release-missing'), findsOneWidget);
      expect(find.text('找不到这张发行'), findsOneWidget);
      expect(find.byType(CircularProgressIndicator), findsNothing);
      expect(musicDetailsAsked(forum), isEmpty);
      expect(tester.takeException(), isNull);
      await tester.tap(_key('bgmmusic-release-to-wall'));
      await tester.pumpAndSettle();
      expect(at(app), '/bgmMusicWall?fid=20');
      expect(forum.walls, 1, reason: 'the wall is handed the index');
    });

    testWidgets('opened from a wall: back down to that wall, not a second wall over the page', (tester) async {
      final forum = MusicFakeForum(wall: musicMemberWall);
      final app = MusicTestApp(forum);
      await app.pump(
        tester,
        (repo) => BgmMusicWallPage(
          fid: 20,
          repository: repo,
          dataSaver: DataSaverMode.always,
          currentUid: () => forum.uid,
        ),
        currentUid: () => forum.uid,
      );
      final wall = tester
          .stateList<State>(
            find.descendant(
              of: find.byType(BgmMusicWallPage),
              matching: find.byWidgetPredicate((w) => w is StatefulWidget),
            ),
          )
          .whereType<BgmMusicSession>()
          .first;
      unawaited(
        app.router.pushNamed(
          ScreenPaths.bgmMusicRelease,
          pathParameters: {'sid': '4242'},
          queryParameters: {'fid': '20'},
          extra: wall.source,
        ),
      );
      await tester.pumpAndSettle();
      expect(_key('bgmmusic-release-missing'), findsOneWidget);
      await tester.tap(_key('bgmmusic-release-to-wall'));
      await tester.pumpAndSettle();
      expect(at(app), '/', reason: 'the wall under the page, not another one');
      expect(find.byType(BgmMusicReleasePage, skipOffstage: false), findsNothing);
      expect(find.byType(BgmMusicWallPage, skipOffstage: false), findsOneWidget);
      expect(forum.walls, 1);
    });
  });

  group('a version hidden behind a same-name release', () {
    testWidgets('has its page, with its own threads and no list of versions', (tester) async {
      final forum = MusicFakeForum(wall: musicMemberWall);
      await musicShowRelease(tester, forum, sid: 7006);
      expect(musicTextOf(tester, 'bgmmusic-release-name'), 'サンプルシングル');
      expect(find.text('同名发行'), findsNothing);
      expect(find.text('相关帖子（1）'), findsOneWidget);
      expect(_key('bgmmusic-thread-1007'), findsOneWidget);
      expect(_key('bgmmusic-thread-1001'), findsNothing);
      expect(
        find.descendant(of: _key('bgmmusic-release-work-5004'), matching: find.text('插入曲 · 示例电影')),
        findsOneWidget,
      );
      expect(musicDetailsAsked(forum), [7006]);
    });
  });
}
