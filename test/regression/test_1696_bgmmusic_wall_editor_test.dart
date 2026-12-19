/// The editor's side of the music wall, and a wall of thousands:
///
/// - The card of the threads no release was found for shows to an editor only, in the releases view, last, and not
///   under the filters that would hide every such thread (music.js `cards`); it opens the list of those threads.
/// - The manage switch is an editor's; it shows the way to the editor and an edit button on the releases with a
///   thread in a board the member edits, and is kept for the account.
/// - An administrator is told how many threads are still being matched.
/// - A wall of 3000 releases builds only the cards in view, and typing in its search computes once per pause.
library;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:talker_flutter/talker_flutter.dart';
import 'package:tsdm_client/features/bgmmusic/repository/bgmmusic_repository.dart';
import 'package:tsdm_client/features/bgmmusic/utils/music_choices_store.dart';
import 'package:tsdm_client/features/bgmmusic/view/bgmmusic_unsorted_page.dart';
import 'package:tsdm_client/features/bgmmusic/widgets/music_index_source.dart';
import 'package:tsdm_client/features/bgmmusic/widgets/music_wall_card.dart';
import 'package:tsdm_client/i18n/strings.g.dart';
import 'package:tsdm_client/instance.dart';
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
    forum = MusicFakeForum(wall: musicEditorWall);
    app = MusicTestApp(forum);
  });
  tearDown(() {
    BgmMusicMemory.store = null;
    ChineseDisplay.instance.useConverters();
  });

  Finder editOf(String id) => find.descendant(of: wallCard(id), matching: find.byKey(const ValueKey('edit')));

  Future<void> manage(WidgetTester tester) async {
    await tester.tap(wallKey('manage'));
    await tester.pumpAndSettle();
  }

  group('the unsorted threads', () {
    testWidgets('have a card for an editor, last, with what it is and how many', (tester) async {
      await pumpWall(tester, app);
      expect(wallCards(tester), ['r7001', 'r7002', 'r7004', 'r7003', 'r3000000001', 'unsorted']);
      expect(tester.widget<Text>(wallKey('count')).data, '5 张发行', reason: 'the card is no release');
      expect(onCard('unsorted', '未归类'), findsOneWidget);
      expect(onCard('unsorted', '暂未匹配到条目的帖子'), findsOneWidget);
      expect(onCard('unsorted', '仅版主可见'), findsOneWidget);
      expect(onCard('unsorted', '2'), findsOneWidget);
      expect(find.bySemanticsLabel('未归类，暂未匹配到条目的帖子，仅版主可见，2 个帖子'), findsOneWidget);
      expect(editOf('unsorted'), findsNothing);
      // Whatever the order: last.
      await tester.tap(wallKey('sort'));
      await tester.pumpAndSettle();
      await tester.tap(wallKey('sort-name'));
      await tester.pumpAndSettle();
      expect(wallCards(tester).last, 'unsorted');
    });

    testWidgets("are not on a member's wall", (tester) async {
      forum.wall = musicMemberWall;
      await pumpWall(tester, app);
      expect(wallCards(tester), ['r7001', 'r7002', 'r7004', 'r7003', 'r3000000001']);
      expect(wallKey('manage'), findsNothing);
      expect(wallKey('editor'), findsNothing);
      expect(wallKey('pending'), findsNothing);
    });

    testWidgets('only in the releases view', (tester) async {
      await pumpWall(tester, app);
      await tester.tap(wallKey('view-artist'));
      await tester.pumpAndSettle();
      expect(wallCards(tester), ['a9001', 'a9002', 'a3000000002']);
      await tester.tap(wallKey('view-work'));
      await tester.pumpAndSettle();
      expect(wallCards(tester), ['w5001', 'w5003', 'w5002']);
      await tester.tap(wallKey('view-release'));
      await tester.pumpAndSettle();
      expect(wallCards(tester).last, 'unsorted');
    });

    testWidgets('follow the media, the thread type and the search; go under a role, a source or a year', (
      tester,
    ) async {
      await pumpWall(tester, app);
      await openFilters(tester);
      // Both are audio threads; one is of thread type 1.
      await tapFilter(tester, 'media-audio');
      expect(wallCards(tester).last, 'unsorted');
      expect(onCard('unsorted', '2'), findsOneWidget);
      await tapFilter(tester, 'media-mv');
      expect(wallCards(tester), ['r7001']);
      await tapFilter(tester, 'media-all');
      await tapFilter(tester, 'type-1');
      expect(onCard('unsorted', '1'), findsOneWidget);
      await tapFilter(tester, 'type-all');
      // The kind is not one of the filters that hide it.
      await tapFilter(tester, 'kind-album');
      expect(wallCards(tester), ['r7002', 'unsorted']);
      await tapFilter(tester, 'kind-all');
      for (final (chip, all) in [('role-op', 'role-all'), ('source-anime', 'source-all'), ('year-2024', 'year-all')]) {
        await tapFilter(tester, chip);
        expect(wallCards(tester), isNot(contains('unsorted')), reason: chip);
        await tapFilter(tester, all);
        expect(wallCards(tester).last, 'unsorted');
      }
      app.router.pop();
      await tester.pumpAndSettle();
      await wallSearch(tester, 'thread two');
      expect(wallCards(tester), ['unsorted']);
      expect(onCard('unsorted', '1'), findsOneWidget);
      expect(tester.widget<Text>(wallKey('count')).data, '0 张发行');
      expect(wallKey('empty'), findsNothing);
    });

    testWidgets('the card opens their list, with the index handed over', (tester) async {
      await pumpWall(tester, app);
      await tester.tap(wallCard('unsorted'));
      await tester.pumpAndSettle();
      final page = tester.widget<BgmMusicUnsortedPage>(find.byType(BgmMusicUnsortedPage));
      expect(page.fid, 20);
      expect(page.initialData, isA<BgmMusicIndexSource>());
      expect(forum.walls, 1);
    });
  });

  group('the manage mode', () {
    testWidgets('shows the editor and the edit buttons, and is kept for the account', (tester) async {
      await pumpWall(tester, app);
      expect(tester.widget<IconButton>(wallKey('manage')).isSelected, isFalse);
      expect(tester.widget<IconButton>(wallKey('manage')).tooltip, '管理');
      expect(wallKey('editor'), findsNothing);
      expect(find.byKey(const ValueKey('edit')), findsNothing);

      await manage(tester);
      expect(tester.widget<IconButton>(wallKey('manage')).isSelected, isTrue);
      expect(tester.widget<IconButton>(wallKey('editor')).tooltip, '修正页');
      expect(find.byKey(const ValueKey('edit')), findsNWidgets(5), reason: 'every release; not the unsorted card');
      expect(tester.widget<IconButton>(editOf('r7001')).tooltip, '修改名称 / 整批搬移：示例单曲');
      expect(BgmMusicMemory.manage, isTrue);
      expect((await BgmMusicMemory.store!.load(1000))?.manage, isTrue);
      // Large enough to press.
      expect(tester.getSize(editOf('r7001')).shortestSide, greaterThanOrEqualTo(40));

      // No edit button on an artist or a work: the editor has no page for them.
      await tester.tap(wallKey('view-artist'));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('edit')), findsNothing);
      await tester.tap(wallKey('view-release'));
      await tester.pumpAndSettle();

      await manage(tester);
      expect(wallKey('editor'), findsNothing);
      expect(find.byKey(const ValueKey('edit')), findsNothing);
      expect(BgmMusicMemory.manage, isFalse);
    });

    testWidgets('the edit button opens the release in the editor, the card still opens its page', (tester) async {
      await pumpWall(tester, app);
      await manage(tester);
      await tester.tap(editOf('r3000000001'));
      await tester.pumpAndSettle();
      // Board 20 is a category: the editor is opened for every board the member edits.
      expect(app.opened, ['/bgmMusicReleaseEdit/3000000001']);
      expect(app.extras.single, isA<BgmMusicIndexSource>());
      await app.back(tester);
      await tester.tap(wallKey('editor'));
      await tester.pumpAndSettle();
      expect(app.opened.last, '/bgmMusicEdit');
      expect(app.extras.last, isA<BgmMusicIndexSource>());
      await app.back(tester);
      expect(forum.walls, 1, reason: 'nothing was edited: nothing is read again');
    });

    testWidgets('a wall of one board the member edits opens the editor for that board', (tester) async {
      final wall = musicEditorWall()..['forum'] = {'fid': 21, 'name': '音乐分享'};
      forum.wall = () => wall;
      await pumpWall(tester, app, fid: 21);
      await manage(tester);
      await tester.tap(editOf('r7002'));
      await tester.pumpAndSettle();
      expect(app.opened, ['/bgmMusicReleaseEdit/7002?fid=21']);
      await app.back(tester);
      await tester.tap(wallKey('editor'));
      await tester.pumpAndSettle();
      expect(app.opened.last, '/bgmMusicEdit?fid=21');
    });

    testWidgets('only the releases with a thread in a board the member edits have the button', (tester) async {
      final wall = musicEditorWall();
      (wall['edit'] as Map)['fids'] = [21];
      forum.wall = () => wall;
      await pumpWall(tester, app);
      await manage(tester);
      // 7004 has its one thread in board 22.
      expect(editOf('r7004'), findsNothing);
      for (final id in ['r7001', 'r7002', 'r7003', 'r3000000001']) {
        expect(editOf(id), findsOneWidget, reason: id);
      }
    });

    testWidgets('on a phone the editor is in the menu', (tester) async {
      await pumpWall(tester, app, size: const Size(400, 800));
      await tester.tap(wallKey('more'));
      await tester.pumpAndSettle();
      expect(wallKey('editor'), findsNothing);
      await tester.tapAt(const Offset(4, 700));
      await tester.pumpAndSettle();
      await manage(tester);
      await tester.tap(wallKey('more'));
      await tester.pumpAndSettle();
      await tester.tap(wallKey('editor'));
      await tester.pumpAndSettle();
      expect(app.opened, ['/bgmMusicEdit']);
    });

    testWidgets("is not another account's", (tester) async {
      await pumpWall(tester, app);
      await manage(tester);
      expect(find.byKey(const ValueKey('edit')), findsNWidgets(5));
      // Account 1001 edits nothing.
      forum.wall = musicMemberWall;
      app.auth.switchTo(1001);
      await tester.pumpAndSettle();
      expect(wallKey('manage'), findsNothing);
      expect(wallKey('editor'), findsNothing);
      expect(find.byKey(const ValueKey('edit')), findsNothing);
      expect(wallCards(tester), isNot(contains('unsorted')));
    });
  });

  group('threads still being matched', () {
    testWidgets('are told to who gets their number', (tester) async {
      await pumpWall(tester, app);
      expect(tester.widget<Text>(wallKey('pending')).data, '2 个帖子正在匹配中');
      final wall = musicEditorWall()..['pending'] = 0;
      forum.wall = () => wall;
      await tester.tap(wallKey('refresh'));
      await tester.pumpAndSettle();
      expect(wallKey('pending'), findsNothing);
    });

    testWidgets('in English', (tester) async {
      await pumpWall(tester, app, locale: AppLocale.en);
      expect(tester.widget<Text>(wallKey('pending')).data, '2 threads are still being matched');
      expect(onCard('unsorted', 'Unsorted'), findsOneWidget);
      expect(onCard('unsorted', 'Threads not matched yet'), findsOneWidget);
      expect(onCard('unsorted', 'Visible to moderators only'), findsOneWidget);
    });
  });

  group('a wall of 3000 releases', () {
    /// Wait for what another isolate does (a wall of this size is decoded and prepared there).
    Future<void> settleBig(WidgetTester tester) async {
      for (var i = 0; i < 400 && find.byType(BgmMusicWallCard).evaluate().isEmpty; i++) {
        await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 25)));
        await tester.pump();
      }
      await tester.pumpAndSettle();
    }

    testWidgets('builds only the cards in view', (tester) async {
      final wall = wallOf(3000, editor: true);
      forum.wall = () => wall;
      await pumpWall(tester, app, size: const Size(400, 800), settle: false);
      await settleBig(tester);
      expect(tester.widget<Text>(wallKey('count')).data, '3000 张发行');
      expect(wallCards(tester).first, 'r13000');
      // Three columns: the rows in view and the few kept ready beside them.
      expect(wallCards(tester).length, inInclusiveRange(9, 30));

      // Far down: other cards, still a screenful.
      tester.state<ScrollableState>(find.byType(Scrollable).first).position.jumpTo(120000);
      await tester.pumpAndSettle();
      expect(wallCards(tester).length, inInclusiveRange(9, 30));
      expect(wallCards(tester), isNot(contains('r13000')));
      expect(tester.takeException(), isNull);

      // The manage mode adds a button per card built, not per release.
      await manage(tester);
      expect(find.byKey(const ValueKey('edit')).evaluate().length, wallCards(tester).length);

      // Typing: the cards are computed once the typing pauses, and the grid is back at its top.
      await openFilters(tester);
      final state = sheetState(tester);
      app.router.pop();
      await tester.pumpAndSettle();
      tester.state<ScrollableState>(find.byType(Scrollable).first).position.jumpTo(0);
      await tester.pumpAndSettle();
      final before = state.cardsComputed;
      for (final typed in ['第', '第2', '第29', '第299', '第2997']) {
        await tester.enterText(wallKey('search'), typed);
        await tester.pump(const Duration(milliseconds: 60));
      }
      expect(state.cardsComputed, before);
      await tester.pump(const Duration(milliseconds: 150));
      await tester.pumpAndSettle();
      expect(state.cardsComputed, before + 1);
      expect(wallCards(tester), ['r12997']);
      expect(tester.takeException(), isNull);
    });
  });
}
