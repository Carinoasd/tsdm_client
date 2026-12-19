/// The music wall as a member sees it (`BgmMusicWallPage`, a port of the plugin's `static/music.js`):
///
/// - The three views with their cards: the number of threads, the tag, the name and the line under it; the count
///   line of each view.
/// - The names follow the language, and only a Chinese name is put into the member's script: a Japanese name keeps
///   its characters.
/// - The search finds a release by its name, its artist, its work and the title of one of its threads, in either
///   script once the dictionary is loaded, which the page asks for when the field is used.
/// - The four orders; the refresh button, pulling the grid down and the keys F5 and Ctrl+R read the index again.
/// - Nothing found says so, with a button that takes the filters back.
/// - A card opens the release, artist or work page with the index handed over: nothing is asked twice.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:talker_flutter/talker_flutter.dart';
import 'package:tsdm_client/features/bgmmusic/repository/bgmmusic_repository.dart';
import 'package:tsdm_client/features/bgmmusic/utils/music_choices_store.dart';
import 'package:tsdm_client/features/bgmmusic/utils/music_logic.dart';
import 'package:tsdm_client/features/bgmmusic/view/bgmmusic_artist_page.dart';
import 'package:tsdm_client/features/bgmmusic/view/bgmmusic_release_page.dart';
import 'package:tsdm_client/features/bgmmusic/view/bgmmusic_work_page.dart';
import 'package:tsdm_client/features/bgmmusic/widgets/music_index_source.dart';
import 'package:tsdm_client/features/keyboard/widgets/keyboard_shortcuts_host.dart';
import 'package:tsdm_client/i18n/strings.g.dart';
import 'package:tsdm_client/instance.dart';
import 'package:tsdm_client/utils/chinese_display/chinese_converter.dart';
import 'package:tsdm_client/utils/chinese_display/chinese_display.dart';

import 'fixtures/bgmmusic_pages.dart';
import 'fixtures/bgmmusic_w_wall.dart';

void main() {
  setUpAll(() async {
    talker = TalkerFlutter.init(settings: TalkerSettings(enabled: false));
    await musicLoadLocales();
  });

  late MusicFakeForum forum;
  late MusicTestApp app;

  setUp(() {
    BgmMusicRepository.resetMemory();
    BgmMusicMemory.reset();
    BgmMusicMemory.store = BgmMusicChoicesStore.memory();
    ChineseDisplay.instance.useConverters();
    forum = MusicFakeForum(wall: musicMemberWall);
    app = MusicTestApp(forum);
  });
  tearDown(() {
    BgmMusicMemory.store = null;
    ChineseDisplay.instance.useConverters();
  });

  Future<void> view(WidgetTester tester, BgmMusicView view) async {
    await tester.tap(wallKey('view-${view.name}'));
    await tester.pumpAndSettle();
  }

  Future<void> sort(WidgetTester tester, BgmMusicSort sort) async {
    await tester.tap(wallKey('sort'));
    await tester.pumpAndSettle();
    await tester.tap(wallKey('sort-${sort.name}'));
    await tester.pumpAndSettle();
  }

  group('the three views', () {
    testWidgets('releases: a card per release shown, the latest reply first', (tester) async {
      await pumpWall(tester, app);
      expect(find.text('音乐索引'), findsOneWidget);
      // 7006 is another version of 7001 (same name, same artist): its thread counts on 7001's card.
      expect(wallCards(tester), ['r7001', 'r7002', 'r7004', 'r7003', 'r3000000001']);
      expect(tester.widget<Text>(wallKey('count')).data, '5 张发行');

      expect(onCard('r7001', '示例单曲'), findsNWidgets(2), reason: 'the name, and in place of the cover');
      expect(onCard('r7001', '4'), findsOneWidget);
      expect(onCard('r7001', '片头曲 · 单曲'), findsOneWidget);
      expect(onCard('r7001', 'サンプル歌手 · 2024 · 配信 1曲 + CD 4曲'), findsOneWidget);
      // A concert: no kind beside the role; two artists; no edition known.
      expect(onCard('r7004', '演出'), findsOneWidget);
      expect(onCard('r7004', 'サンプル歌手 / Sample Composer · 2023'), findsOneWidget);
      expect(onCard('r7004', '1'), findsOneWidget);
      // Imported from a store: no role, the kind alone.
      expect(onCard('r3000000001', '单曲'), findsOneWidget);
      expect(onCard('r3000000001', '示例乐队 · 2024 · 配信 2曲'), findsOneWidget);
      expect(onCard('r7003', '原声'), findsOneWidget, reason: 'the role and the kind say the same: once');
      // One label for a screen reader.
      expect(
        find.bySemanticsLabel('示例单曲，片头曲 · 单曲，サンプル歌手 · 2024 · 配信 1曲 + CD 4曲，4 个帖子'),
        findsOneWidget,
      );
      expect(forum.walls, 1);
    });

    testWidgets('artists: the releases and threads of each added up', (tester) async {
      await pumpWall(tester, app);
      await view(tester, BgmMusicView.artist);
      expect(wallCards(tester), ['a9001', 'a9002', 'a3000000002']);
      expect(tester.widget<Text>(wallKey('count')).data, '3 位艺术家');
      // An artist's own name, never the Chinese one.
      expect(onCard('a9001', 'サンプル歌手'), findsNWidgets(2));
      expect(onCard('a9001', '6'), findsOneWidget);
      expect(onCard('a9001', '3 张发行'), findsOneWidget);
      expect(onCard('a9002', '2 张发行'), findsOneWidget);
      expect(onCard('a3000000002', '1 张发行'), findsOneWidget);
      expect(forum.walls, 1, reason: 'a view is another look at the same index');
    });

    testWidgets('works: the family as the tag, the releases and the year', (tester) async {
      await pumpWall(tester, app);
      await view(tester, BgmMusicView.work);
      // Work 5004 has only the hidden version 7006: no card, as on the web page.
      expect(wallCards(tester), ['w5001', 'w5003', 'w5002']);
      expect(tester.widget<Text>(wallKey('count')).data, '3 部作品');
      expect(onCard('w5001', '示例作品'), findsNWidgets(2));
      expect(onCard('w5001', '动画'), findsOneWidget);
      expect(onCard('w5001', '4'), findsOneWidget);
      expect(onCard('w5001', '1 张发行 · 2024'), findsOneWidget);
      expect(onCard('w5002', '游戏'), findsOneWidget);
      expect(onCard('w5002', '1 张发行 · 2022'), findsOneWidget);
      expect(onCard('w5003', '日剧'), findsOneWidget);
    });

    testWidgets('a board of its own is named in the title', (tester) async {
      final wall = musicMemberWall()..['forum'] = {'fid': 21, 'name': '音乐 &amp; 分享'};
      forum.wall = () => wall;
      await pumpWall(tester, app, fid: 21);
      expect(find.text('音乐 & 分享 · 音乐索引'), findsOneWidget);
      expect(forum.gets.single, contains('fid=21'));
    });
  });

  group('names', () {
    testWidgets('English shows the original names and English labels', (tester) async {
      await pumpWall(tester, app, locale: AppLocale.en);
      expect(onCard('r7001', 'サンプルシングル'), findsNWidgets(2));
      expect(onCard('r7001', 'Opening · Single'), findsOneWidget);
      expect(onCard('r7001', 'サンプル歌手 · 2024 · Download 1 tracks + CD 4 tracks'), findsOneWidget);
      expect(tester.widget<Text>(wallKey('count')).data, '5 releases');
      await view(tester, BgmMusicView.work);
      expect(onCard('w5001', 'Sample Work'), findsNWidgets(2));
      expect(onCard('w5001', 'Anime'), findsOneWidget);
      expect(onCard('w5001', '1 releases · 2024'), findsOneWidget);
    });

    testWidgets('Traditional Chinese takes the name of Taiwan for a work', (tester) async {
      await pumpWall(tester, app, locale: AppLocale.zhTw);
      await view(tester, BgmMusicView.work);
      expect(onCard('w5001', '示例作品（台）'), findsNWidgets(2));
      expect(tester.widget<Text>(wallKey('count')).data, '3 部作品');
    });

    testWidgets("only a Chinese name is put into the member's script", (tester) async {
      ChineseDisplay.instance.useConverters(t2s: wallT2s(), s2t: wallS2t());
      final wall = musicMemberWall();
      // A release and a work known by their Japanese names only, without kana (which alone would keep the converter
      // off): 楽 and 国 are not to become 樂 and 國.
      ((wall['releases'] as Map)['7003'] as Map)
        ..['ja'] = '天国楽園'
        ..['cn'] = '';
      ((wall['works'] as Map)['5002'] as Map)
        ..['ja'] = '国立楽団'
        ..['cn'] = '';
      forum.wall = () => wall;
      await pumpWall(tester, app, chineseDisplay: ChineseDisplayMode.traditional);
      expect(onCard('r7001', '示例單曲'), findsNWidgets(2), reason: 'the Chinese name, converted');
      expect(onCard('r7003', '天国楽園'), findsNWidgets(2), reason: 'the Japanese name, as written');
      await view(tester, BgmMusicView.work);
      expect(onCard('w5001', '示例作品'), findsNWidgets(2));
      expect(onCard('w5003', '示例日劇'), findsNWidgets(2));
      expect(onCard('w5002', '国立楽団'), findsNWidgets(2));
      await view(tester, BgmMusicView.artist);
      // 示例乐队 is the artist's own name: not converted either.
      expect(onCard('a3000000002', '示例乐队'), findsNWidgets(2));
    });
  });

  group('search', () {
    testWidgets("finds a release by its name, its artist, its work and a thread's title", (tester) async {
      await pumpWall(tester, app);
      expect(find.text('搜索歌曲 / 艺术家 / 作品…'), findsOneWidget);
      await wallSearch(tester, 'sample digital');
      expect(wallCards(tester), ['r3000000001'], reason: 'its name, whatever the case');
      expect(tester.widget<Text>(wallKey('count')).data, '1 张发行');
      await wallSearch(tester, 'Composer');
      expect(wallCards(tester), ['r7004', 'r7003'], reason: 'its artist');
      await wallSearch(tester, 'サンプルゲーム');
      expect(wallCards(tester), ['r7003'], reason: 'its work');
      await wallSearch(tester, 'BDMV');
      expect(wallCards(tester), ['r7004'], reason: 'the title of its thread');
      expect(onCard('r7004', '1'), findsOneWidget);
      // The other views list what those releases belong to.
      await view(tester, BgmMusicView.artist);
      expect(wallCards(tester), ['a9001', 'a9002']);
      expect(tester.widget<Text>(wallKey('count')).data, '2 位艺术家');
      expect(forum.walls, 1, reason: 'the search is done here, the forum is not asked');
    });

    testWidgets('waits for a pause in the typing, as the plugin does', (tester) async {
      await pumpWall(tester, app);
      await tester.enterText(wallKey('search'), 'BDMV');
      await tester.pump(const Duration(milliseconds: 100));
      expect(wallCards(tester), hasLength(5), reason: 'not at every key');
      await tester.pump(const Duration(milliseconds: 100));
      expect(wallCards(tester), ['r7004']);
      // The clear button empties the field and shows everything again, at once.
      await tester.tap(wallKey('search-clear'));
      await tester.pump();
      expect(wallCards(tester), hasLength(5));
      expect(tester.widget<TextField>(wallKey('search')).controller!.text, isEmpty);
      await tester.pumpAndSettle();
    });

    testWidgets('cleared while the pause is still waited for, the text cleared does not come back', (tester) async {
      await pumpWall(tester, app);
      // The field's clear button.
      await tester.enterText(wallKey('search'), 'BDMV');
      await tester.pump(const Duration(milliseconds: 50));
      await tester.tap(wallKey('search-clear'));
      await tester.pump(const Duration(milliseconds: 300));
      expect(wallCards(tester), hasLength(5));
      expect(wallKey('active-query'), findsNothing);

      // The chip of the search, while another text waits.
      await wallSearch(tester, 'サンプル');
      expect(wallKey('active-query'), findsOneWidget);
      await tester.enterText(wallKey('search'), 'BDMV');
      await tester.pump(const Duration(milliseconds: 50));
      await tester.tap(find.descendant(of: wallKey('active-query'), matching: find.byType(Tooltip)));
      await tester.pump(const Duration(milliseconds: 300));
      expect(wallCards(tester), hasLength(5));
      expect(wallKey('active-query'), findsNothing);
      expect(tester.widget<TextField>(wallKey('search')).controller!.text, isEmpty);

      // Clear-all, while another text waits.
      await wallSearch(tester, 'サンプル');
      await tester.enterText(wallKey('search'), 'BDMV');
      await tester.pump(const Duration(milliseconds: 50));
      await tester.tap(wallKey('clear'));
      await tester.pump(const Duration(milliseconds: 300));
      expect(wallCards(tester), hasLength(5));
      expect(wallKey('active-query'), findsNothing);
      expect(tester.widget<TextField>(wallKey('search')).controller!.text, isEmpty);
      await tester.pumpAndSettle();
    });

    testWidgets('either script finds either, with the real dictionary', (tester) async {
      ChineseDisplay.instance.useConverters(t2s: wallT2s());
      await pumpWall(tester, app);
      // Typed in Traditional: a Simplified name of a release, of a work, and a thread's title.
      await wallSearch(tester, '示例演唱會');
      expect(wallCards(tester), ['r7004']);
      await wallSearch(tester, '示例遊戲');
      expect(wallCards(tester), ['r7003']);
      await wallSearch(tester, '示例樂隊');
      expect(wallCards(tester), ['r3000000001'], reason: "the artist, and the thread's title");
      // Typed in Simplified: still found.
      await wallSearch(tester, '示例游戏');
      expect(wallCards(tester), ['r7003']);
    });

    testWidgets('the dictionary is asked for when the field is used, and the grid follows once it is there', (
      tester,
    ) async {
      // The dictionary's file is handed out only when the test says so (a load of another test may still be held
      // by the asset cache).
      final handOut = Completer<void>();
      rootBundle.evict(chineseDisplayT2sAsset);
      tester.binding.defaultBinaryMessenger.setMockMessageHandler('flutter/assets', (message) async {
        final asset = Uri.decodeFull(utf8.decode(message!.buffer.asUint8List()));
        await handOut.future;
        return ByteData.sublistView(File(asset).readAsBytesSync());
      });
      addTearDown(() {
        tester.binding.defaultBinaryMessenger.setMockMessageHandler('flutter/assets', null);
        rootBundle.evict(chineseDisplayT2sAsset);
      });

      await pumpWall(tester, app);
      expect(ChineseDisplay.instance.isReady(ChineseDisplayMode.simplified), isFalse);
      await wallSearch(tester, '示例演唱會');
      expect(wallCards(tester), isEmpty, reason: 'compared as written until the dictionary is loaded');
      expect(wallKey('empty'), findsOneWidget);
      // The page asked for it when the field got the focus: it arrives without the test asking.
      handOut.complete();
      for (var i = 0; i < 200 && !ChineseDisplay.instance.isReady(ChineseDisplayMode.simplified); i++) {
        await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 25)));
        await tester.pump();
      }
      expect(ChineseDisplay.instance.isReady(ChineseDisplayMode.simplified), isTrue);
      await tester.pumpAndSettle();
      expect(wallCards(tester), ['r7004'], reason: 'compared again without another key');
    });
  });

  group('orders', () {
    testWidgets('the four orders, the chosen one marked', (tester) async {
      final wall = musicMemberWall();
      // The store's single got the latest reply; 7001 still has the most threads.
      ((wall['threads'] as List)[5] as Map)['lp'] = 1700099999;
      forum.wall = () => wall;
      await pumpWall(tester, app, locale: AppLocale.en);
      expect(wallCards(tester), ['r3000000001', 'r7001', 'r7002', 'r7004', 'r7003']);

      await tester.tap(wallKey('sort'));
      await tester.pumpAndSettle();
      expect(find.text('Recently updated'), findsOneWidget);
      expect(find.text('Release date'), findsOneWidget);
      expect(find.text('Name'), findsOneWidget);
      expect(find.text('Thread count'), findsOneWidget);
      CheckedPopupMenuItem<BgmMusicSort> item(BgmMusicSort sort) =>
          tester.widget<CheckedPopupMenuItem<BgmMusicSort>>(wallKey('sort-${sort.name}'));
      expect(item(BgmMusicSort.recent).checked, isTrue);
      expect(item(BgmMusicSort.date).checked, isFalse);
      await tester.tap(wallKey('sort-date'));
      await tester.pumpAndSettle();
      expect(wallCards(tester), ['r7002', 'r3000000001', 'r7001', 'r7004', 'r7003']);

      await sort(tester, BgmMusicSort.count);
      expect(wallCards(tester), ['r7001', 'r3000000001', 'r7002', 'r7004', 'r7003']);

      // By the names shown: Latin before kana; among the kana names a blank before any letter.
      await sort(tester, BgmMusicSort.name);
      expect(wallCards(tester), ['r3000000001', 'r7003', 'r7002', 'r7001', 'r7004']);
      await tester.tap(wallKey('sort'));
      await tester.pumpAndSettle();
      expect(item(BgmMusicSort.name).checked, isTrue);
      expect(item(BgmMusicSort.recent).checked, isFalse);
      expect(forum.walls, 1);
    });

    testWidgets('a phone has the orders and the refresh in one menu', (tester) async {
      await pumpWall(tester, app, size: const Size(400, 800));
      expect(wallKey('sort'), findsNothing);
      expect(wallKey('refresh'), findsNothing);
      await tester.tap(wallKey('more'));
      await tester.pumpAndSettle();
      expect(wallKey('editor'), findsNothing, reason: 'a member edits nothing');
      await tester.tap(wallKey('sort-date'));
      await tester.pumpAndSettle();
      expect(wallCards(tester).first, 'r7002');
      expect(BgmMusicMemory.sort, BgmMusicSort.date);
      await tester.tap(wallKey('more'));
      await tester.pumpAndSettle();
      await tester.tap(wallKey('refresh'));
      await tester.pumpAndSettle();
      expect(forum.walls, 2);
    });

    testWidgets('the refresh button reads the index again', (tester) async {
      await pumpWall(tester, app);
      final wall = musicMemberWall();
      (wall['releases'] as Map).remove('7004');
      (wall['threads'] as List).removeWhere((t) => (t as Map)['id'] == 1004);
      forum.wall = () => wall;
      await tester.tap(wallKey('refresh'));
      await tester.pumpAndSettle();
      expect(forum.walls, 2);
      expect(wallCards(tester), ['r7001', 'r7002', 'r7003', 'r3000000001']);
    });

    testWidgets('pulling the grid down and the keys F5 and Ctrl+R read it again too', (tester) async {
      KeyboardShortcutsHost.enabledOverride = true;
      addTearDown(() => KeyboardShortcutsHost.enabledOverride = null);
      // A window of a phone's height: the pull to arm the refresh is a share of it.
      await pumpWall(tester, app, size: const Size(800, 800), shortcuts: true);
      expect(forum.walls, 1);
      await tester.fling(find.byType(CustomScrollView), const Offset(0, 400), 1000);
      await tester.pumpAndSettle();
      expect(forum.walls, 2, reason: 'pulled down');
      await tester.sendKeyEvent(LogicalKeyboardKey.f5);
      await tester.pumpAndSettle();
      expect(forum.walls, 3, reason: 'F5');
      await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
      await tester.sendKeyEvent(LogicalKeyboardKey.keyR);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
      await tester.pumpAndSettle();
      expect(forum.walls, 4, reason: 'Ctrl+R');
    });
  });

  group('nothing found', () {
    testWidgets('says so, with a button that takes the filters back', (tester) async {
      await pumpWall(tester, app);
      await wallSearch(tester, 'no such thing');
      expect(wallCards(tester), isEmpty);
      expect(find.text('没有符合条件的内容'), findsOneWidget);
      expect(tester.widget<Text>(wallKey('count')).data, '0 张发行');
      await tester.tap(wallKey('empty-clear'));
      await tester.pumpAndSettle();
      expect(wallCards(tester), hasLength(5));
      expect(tester.widget<TextField>(wallKey('search')).controller!.text, isEmpty);
      expect(wallKey('empty'), findsNothing);
    });

    testWidgets('a wall without a release has nothing to take back', (tester) async {
      final wall = musicMemberWall()
        ..['releases'] = <String, dynamic>{}
        ..['threads'] = <dynamic>[];
      forum.wall = () => wall;
      await pumpWall(tester, app);
      expect(find.text('没有符合条件的内容'), findsOneWidget);
      expect(wallKey('empty-clear'), findsNothing);
    });
  });

  group('opening', () {
    testWidgets('a release, an artist and a work, with the index handed over', (tester) async {
      await pumpWall(tester, app);
      await tester.tap(wallCard('r7002'));
      await tester.pumpAndSettle();
      final release = tester.widget<BgmMusicReleasePage>(find.byType(BgmMusicReleasePage));
      expect(release.sid, 7002);
      expect(release.fid, 20);
      expect(release.initialData, isA<BgmMusicIndexSource>());
      await app.back(tester);

      // A ten-digit id is carried whole.
      await tester.tap(wallCard('r3000000001'));
      await tester.pumpAndSettle();
      expect(tester.widget<BgmMusicReleasePage>(find.byType(BgmMusicReleasePage)).sid, 3000000001);
      await app.back(tester);

      await tester.tap(wallKey('view-artist'));
      await tester.pumpAndSettle();
      await tester.tap(wallCard('a9002'));
      await tester.pumpAndSettle();
      final artist = tester.widget<BgmMusicArtistPage>(find.byType(BgmMusicArtistPage));
      expect(artist.aid, 9002);
      expect(artist.fid, 20);
      expect(artist.initialData, isA<BgmMusicIndexSource>());
      await app.back(tester);

      await tester.tap(wallKey('view-work'));
      await tester.pumpAndSettle();
      await tester.tap(wallCard('w5003'));
      await tester.pumpAndSettle();
      final work = tester.widget<BgmMusicWorkPage>(find.byType(BgmMusicWorkPage));
      expect(work.sid, 5003);
      expect(work.initialData, isA<BgmMusicIndexSource>());
      await app.back(tester);

      expect(forum.walls, 1, reason: "the pages show the wall's index: no second request");
      expect(wallCards(tester), ['w5001', 'w5003', 'w5002'], reason: 'back on the view left');
    });
  });
}
