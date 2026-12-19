/// The layout of the music wall and what it keeps:
///
/// - A phone shows three columns, two when the text is large or a card would get narrower than 104; a wide window
///   as many columns of at least 150 as fit.
/// - The covers of a row are of one height and on one line whatever the names under them, in the three shapes; the
///   text under a cover has the room of its longest form at the text scale in use.
/// - Nothing overflows at 360 px with the text scale at 1.3, in the three languages.
/// - A change of what is listed brings the grid back to its top; reading again does not.
/// - The view and the order are the account's; the filters and the search are the page's and stay when it starts
///   over for another account.
/// - Opening a card releases the search field, so the keyboard does not come back with the member.
/// - The cards and the counts are computed when what they are made of changed, not at every build.
library;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:talker_flutter/talker_flutter.dart';
import 'package:tsdm_client/features/bgmmusic/models/bgmmusic.dart';
import 'package:tsdm_client/features/bgmmusic/repository/bgmmusic_repository.dart';
import 'package:tsdm_client/features/bgmmusic/utils/music_choices_store.dart';
import 'package:tsdm_client/features/bgmmusic/utils/music_logic.dart';
import 'package:tsdm_client/features/bgmmusic/view/bgmmusic_release_page.dart';
import 'package:tsdm_client/features/bgmmusic/widgets/music_wall_card.dart';
import 'package:tsdm_client/features/bgmmusic/widgets/music_wall_state.dart';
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
    forum = MusicFakeForum(wall: musicMemberWall);
    app = MusicTestApp(forum);
  });
  tearDown(() {
    BgmMusicMemory.store = null;
    ChineseDisplay.instance.useConverters();
  });

  /// How far the grid is scrolled.
  double offset(WidgetTester tester) => tester.state<ScrollableState>(find.byType(Scrollable).first).position.pixels;

  /// The cards on the first row of the grid.
  List<String> firstRow(WidgetTester tester) {
    final cards = wallCards(tester);
    final top = tester.getTopLeft(wallCard(cards.first)).dy;
    return [
      for (final id in cards)
        if (tester.getTopLeft(wallCard(id)).dy == top) id,
    ];
  }

  BgmMusicView viewShown(WidgetTester tester) =>
      tester.widget<SegmentedButton<BgmMusicView>>(find.byType(SegmentedButton<BgmMusicView>)).selected.single;

  group('columns', () {
    for (final (size, scale, columns, least) in [
      (const Size(400, 800), 1.0, 3, 104.0),
      (const Size(360, 760), 1.0, 3, 104.0),
      (const Size(599, 800), 1.0, 3, 104.0),
      // Three would be narrower than 104.
      (const Size(340, 760), 1.0, 2, 104.0),
      // Large text: a name needs the room.
      (const Size(400, 800), 1.3, 2, 104.0),
      (const Size(360, 760), 1.5, 2, 104.0),
      (const Size(600, 800), 1.0, 3, 150.0),
      (const Size(1200, 800), 1.0, 7, 150.0),
      (const Size(1200, 800), 1.3, 7, 150.0),
    ]) {
      testWidgets('${size.width.round()} wide at text scale $scale: $columns', (tester) async {
        forum.wall = () => wallOf(30);
        await pumpWall(tester, app, size: size, textScale: scale);
        expect(firstRow(tester), hasLength(columns));
        final card = tester.getSize(wallCard('r10030'));
        expect(card.width, greaterThanOrEqualTo(least));
        // The grid fills the width: the columns and the gaps between them, 12 on either side.
        expect(card.width * columns + bgmMusicWallSpacing * (columns - 1), closeTo(size.width - 24, 0.01));
        expect(tester.takeException(), isNull);
      });
    }
  });

  group('rows', () {
    for (final (view, ratio) in [
      (BgmMusicView.release, 1.0),
      (BgmMusicView.artist, 1.0),
      (BgmMusicView.work, 1.4),
    ]) {
      for (final scale in [1.0, 1.3, 2.0]) {
        testWidgets('covers of a row are of one height, names of one line or two (${view.name}, $scale)', (
          tester,
        ) async {
          final wall = wallOf(30);
          // Names of one line and of two in every view.
          for (final MapEntry(key: id, value: a) in (wall['artists'] as Map).entries) {
            (a as Map)['name'] = int.parse(id as String).isEven ? 'Sample Artist With A Very Long Name $id' : 'A$id';
          }
          for (final MapEntry(key: id, value: w) in (wall['works'] as Map).entries) {
            if (int.parse(id as String).isEven) (w as Map)['cn'] = '示例作品 名字很长很长很长很长很长很长很长 $id';
          }
          forum.wall = () => wall;
          BgmMusicMemory.view = view;
          await pumpWall(tester, app, size: const Size(400, 800), textScale: scale);
          final row = firstRow(tester);
          expect(row.length, scale >= 1.3 ? 2 : 3);
          final covers = [for (final id in row) wallCover(tester, id)];
          final titles = [
            for (final id in row)
              tester
                  .getSize(
                    find.descendant(
                      of: wallCard(id),
                      matching: find.byWidgetPredicate((w) => w is Text && w.maxLines == 2),
                    ),
                  )
                  .height,
          ];
          expect(titles.toSet(), hasLength(2), reason: 'the row has a name of one line and one of two: $titles');
          for (final cover in covers) {
            expect(cover.top, covers.first.top);
            expect(cover.height, covers.first.height);
            expect(cover.height, closeTo(cover.width * ratio, 0.01), reason: 'the shape of the view');
          }
          // The longest text has its room: nothing is drawn below its card.
          for (final id in wallCards(tester)) {
            final card = tester.getRect(wallCard(id));
            final texts = find.descendant(of: wallCard(id), matching: find.byType(Text));
            for (final text in texts.evaluate()) {
              final box = text.renderObject! as RenderBox;
              final bottom = box.localToGlobal(Offset(0, box.size.height)).dy;
              expect(bottom, lessThanOrEqualTo(card.bottom + 0.01), reason: 'a text of $id');
            }
          }
          // The next row starts on one line too.
          final next = wallCards(tester).skip(row.length).take(row.length).toList();
          expect({for (final id in next) wallCover(tester, id).top}, hasLength(1));
          expect(tester.takeException(), isNull);
        });
      }
    }
  });

  group('a small phone with large text', () {
    for (final locale in AppLocale.values) {
      testWidgets('nothing overflows (${locale.languageTag})', (tester) async {
        final wall = musicEditorWall()..['forum'] = {'fid': 21, 'name': '一个名字相当长的音乐分享版块'};
        final releases = wall['releases'] as Map<String, dynamic>;
        (releases['7002'] as Map<String, dynamic>)
          ..['ja'] = 'サンプルアルバム とても長い名前のアルバムの例です その二'
          ..['cn'] = '示例专辑 名字很长很长很长很长很长很长很长很长的专辑';
        forum.wall = () => wall;
        await pumpWall(tester, app, fid: 21, locale: locale, size: const Size(360, 760), textScale: 1.3);
        expect(wallCards(tester), isNotEmpty);
        expect(tester.takeException(), isNull);
        await tester.tap(wallKey('manage'));
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
        for (final view in [BgmMusicView.artist, BgmMusicView.work, BgmMusicView.release]) {
          await tester.tap(wallKey('view-${view.name}'));
          await tester.pumpAndSettle();
          expect(wallCards(tester), isNotEmpty);
          expect(tester.takeException(), isNull, reason: view.name);
        }
        // Every filter in effect at once, and a search.
        await openFilters(tester);
        for (final chip in ['media-audio', 'kind-single', 'role-op', 'source-anime', 'type-1', 'year-2024']) {
          await tapFilter(tester, chip);
        }
        app.router.pop();
        await tester.pumpAndSettle();
        await wallSearch(tester, 'サンプルシングル');
        expect(wallCards(tester), ['r7001']);
        expect(tester.takeException(), isNull);
        await tester.tap(wallKey('more'));
        await tester.pumpAndSettle();
        expect(wallKey('editor'), findsOneWidget);
        expect(tester.takeException(), isNull);
        await tester.tapAt(const Offset(4, 700));
        await tester.pumpAndSettle();
        await wallSearch(tester, 'nothing like this anywhere');
        expect(wallKey('empty-clear'), findsOneWidget);
        expect(tester.takeException(), isNull);
      });
    }
  });

  group('back to the top', () {
    testWidgets('after another order or filter, not after reading again', (tester) async {
      forum.wall = () => wallOf(45);
      await pumpWall(tester, app, size: const Size(400, 800));
      Future<void> scrollDown() async {
        await tester.drag(find.byType(CustomScrollView), const Offset(0, -1500));
        await tester.pumpAndSettle();
        expect(offset(tester), greaterThan(1000));
      }

      await scrollDown();
      await tester.tap(wallKey('more'));
      await tester.pumpAndSettle();
      await tester.tap(wallKey('sort-date'));
      await tester.pumpAndSettle();
      expect(offset(tester), 0, reason: 'another order');
      expect(wallKey('search'), findsOneWidget);

      await scrollDown();
      await openFilters(tester);
      await tapFilter(tester, 'media-audio');
      expect(offset(tester), 0, reason: 'a filter');
      // The option chosen pressed again changes nothing: the grid stays.
      app.router.pop();
      await tester.pumpAndSettle();
      await tester.drag(find.byType(CustomScrollView), const Offset(0, -300));
      await tester.pumpAndSettle();
      final at = offset(tester);
      expect(at, greaterThan(100));
      await openFilters(tester);
      await tapFilter(tester, 'media-audio');
      expect(offset(tester), at);
      await tapFilter(tester, 'media-all');
      expect(offset(tester), 0, reason: 'a filter taken back');
      app.router.pop();
      await tester.pumpAndSettle();

      // Reading again lists the same: the member stays where they were.
      await scrollDown();
      final before = offset(tester);
      await tester.tap(wallKey('more'));
      await tester.pumpAndSettle();
      await tester.tap(wallKey('refresh'));
      await tester.pumpAndSettle();
      expect(forum.walls, 2);
      expect(offset(tester), before);
    });

    testWidgets('after another view or a search', (tester) async {
      forum.wall = () => wallOf(45);
      // Tall enough to keep the header on screen while scrolled a little.
      await pumpWall(tester, app, size: const Size(400, 800));
      final scroll = tester.state<ScrollableState>(find.byType(Scrollable).first).position..jumpTo(40);
      await tester.pump();
      await tester.tap(wallKey('view-artist'));
      await tester.pumpAndSettle();
      expect(offset(tester), 0, reason: 'another view');
      scroll.jumpTo(40);
      await tester.pump();
      // The view shown pressed again changes nothing.
      await tester.tap(wallKey('view-artist'));
      await tester.pumpAndSettle();
      expect(offset(tester), 40);
      await wallSearch(tester, 'Sample Artist 7');
      expect(offset(tester), 0, reason: 'a search');
      expect(wallCards(tester), ['a9107']);
    });
  });

  group('what is kept', () {
    testWidgets("the view and the order are the account's", (tester) async {
      await pumpWall(tester, app);
      expect(viewShown(tester), BgmMusicView.release);
      await tester.tap(wallKey('view-artist'));
      await tester.pumpAndSettle();
      await tester.tap(wallKey('sort'));
      await tester.pumpAndSettle();
      await tester.tap(wallKey('sort-name'));
      await tester.pumpAndSettle();
      expect(wallCards(tester), ['a9002', 'a9001', 'a3000000002']);
      expect((BgmMusicMemory.view, BgmMusicMemory.sort), (BgmMusicView.artist, BgmMusicSort.name));
      final kept = await BgmMusicMemory.store!.load(1000);
      expect((kept?.view, kept?.sort), (BgmMusicView.artist, BgmMusicSort.name));

      // Another account starts with the defaults, and chooses for itself.
      app.auth.switchTo(1001);
      await tester.pumpAndSettle();
      expect(forum.walls, 2);
      expect(viewShown(tester), BgmMusicView.release);
      expect(BgmMusicMemory.sort, BgmMusicSort.recent);
      expect(wallCards(tester), ['r7001', 'r7002', 'r7004', 'r7003', 'r3000000001']);
      await tester.tap(wallKey('view-work'));
      await tester.pumpAndSettle();

      // Back: what the first account chose.
      app.auth.switchTo(1000);
      await tester.pumpAndSettle();
      expect(viewShown(tester), BgmMusicView.artist);
      expect(wallCards(tester), ['a9002', 'a9001', 'a3000000002']);
      await tester.tap(wallKey('sort'));
      await tester.pumpAndSettle();
      expect(
        tester.widget<CheckedPopupMenuItem<BgmMusicSort>>(wallKey('sort-name')).checked,
        isTrue,
      );
    });

    testWidgets("a wall opened later shows the account's view", (tester) async {
      await BgmMusicMemory.store!.save(
        1000,
        const BgmMusicChoices(view: BgmMusicView.work, sort: BgmMusicSort.date),
      );
      await pumpWall(tester, app);
      expect(viewShown(tester), BgmMusicView.work);
      // By the works' own dates, the latest first.
      expect(wallCards(tester), ['w5003', 'w5001', 'w5002']);
    });

    testWidgets('the filters and the search stay when the page starts over for another account', (tester) async {
      await pumpWall(tester, app, typeId: 2);
      await wallSearch(tester, 'サンプル歌手');
      await openFilters(tester);
      await tapFilter(tester, 'kind-album');
      await tapFilter(tester, 'type-all');
      app.router.pop();
      await tester.pumpAndSettle();
      expect(wallCards(tester), ['r7002']);

      app.auth.switchTo(1001);
      await tester.pumpAndSettle();
      expect(forum.walls, 2);
      expect(wallCards(tester), ['r7002']);
      expect(tester.widget<TextField>(wallKey('search')).controller!.text, 'サンプル歌手');
      expect(wallKey('active-kind'), findsOneWidget);
      expect(wallKey('active-query'), findsOneWidget);
      expect(wallKey('active-type'), findsNothing, reason: 'the type of the route is not put back');
      // The field of the new page works on the same search.
      await tester.tap(wallKey('search-clear'));
      await tester.pumpAndSettle();
      expect(wallCards(tester), ['r7002']);
      expect(wallKey('active-query'), findsNothing);
      expect(wallKey('active-kind'), findsOneWidget);
    });

    testWidgets("a thread type the other account's boards lack can still be seen and taken back", (tester) async {
      await pumpWall(tester, app);
      await openFilters(tester);
      await tapFilter(tester, 'type-1');
      app.router.pop();
      await tester.pumpAndSettle();
      // The other account's boards have only the second type.
      forum.wall = () {
        final wall = musicMemberWall();
        (wall['types'] as Map).remove('1');
        return wall;
      };
      app.auth.switchTo(1001);
      await tester.pumpAndSettle();
      expect(forum.walls, 2);
      expect((tester.widget<InputChip>(wallKey('active-type')).label as Text).data, '分类 1');
      await openFilters(tester);
      expect(tester.widget<ChoiceChip>(filterKey('type-1')).selected, isTrue);
      expect(tester.widget<ChoiceChip>(filterKey('type-all')).selected, isFalse);
      await tapFilter(tester, 'type-all');
      expect(filterKey('type-1'), findsNothing, reason: 'once taken back it is gone with the boards');
      app.router.pop();
      await tester.pumpAndSettle();
      expect(wallKey('active-type'), findsNothing);
      expect(wallCards(tester), hasLength(5));
    });

    testWidgets('what was typed a moment before the account changed is not lost', (tester) async {
      await pumpWall(tester, app);
      await tester.enterText(wallKey('search'), 'BDMV');
      await tester.pump(const Duration(milliseconds: 50));
      expect(wallCards(tester), hasLength(5), reason: 'the grid still waits for the typing to pause');
      app.auth.switchTo(1001);
      // A frame at once: the page starts over while the pause is still being waited for (a first step of 100 ms
      // would let the old field's wait end first, and the search be kept by it rather than by the page going).
      await tester.pump();
      expect(wallKey('search'), findsNothing, reason: "the new account's index is being read");
      await tester.pumpAndSettle();
      expect(tester.widget<TextField>(wallKey('search')).controller!.text, 'BDMV');
      expect(wallCards(tester), ['r7004']);
    });
  });

  group('the focus', () {
    testWidgets('is released when a card is opened', (tester) async {
      await pumpWall(tester, app);
      await tester.tap(wallKey('search'));
      await tester.pump();
      expect(tester.testTextInput.isVisible, isTrue);
      await tester.tap(wallCard('r7002'));
      await tester.pumpAndSettle();
      expect(find.byType(BgmMusicReleasePage), findsOneWidget);
      expect(tester.testTextInput.isVisible, isFalse);
      await app.back(tester);
      expect(wallCards(tester), hasLength(5));
      expect(tester.testTextInput.isVisible, isFalse, reason: 'no keyboard back with the member');
      expect(tester.widget<EditableText>(find.byType(EditableText)).focusNode.hasFocus, isFalse);
    });
  });

  group('the cards and the counts', () {
    testWidgets('are not computed again by a build that changes nothing', (tester) async {
      forum.wall = () => wallOf(45);
      await pumpWall(tester, app, size: const Size(400, 800));
      await openFilters(tester);
      final state = sheetState(tester);
      app.router.pop();
      await tester.pumpAndSettle();
      expect((state.cardsComputed, state.facetsComputed), (1, 1));

      // Builds: a scroll, another text scale, the typing itself.
      await tester.drag(find.byType(CustomScrollView), const Offset(0, -900));
      await tester.pumpAndSettle();
      tester.platformDispatcher.textScaleFactorTestValue = 1.3;
      await tester.pumpAndSettle();
      expect(firstRow(tester), hasLength(2), reason: 'the page was built again');
      tester.platformDispatcher.textScaleFactorTestValue = 1;
      await tester.pumpAndSettle();
      await tester.drag(find.byType(CustomScrollView), const Offset(0, 2000));
      await tester.pumpAndSettle();
      await tester.enterText(wallKey('search'), 'S');
      await tester.pump(const Duration(milliseconds: 50));
      await tester.enterText(wallKey('search'), 'Sa');
      await tester.pump(const Duration(milliseconds: 50));
      await tester.enterText(wallKey('search'), 'Sample Artist 7');
      await tester.pump(const Duration(milliseconds: 50));
      expect(state.cardsComputed, 1, reason: 'nothing changed yet: the typing has not paused');
      await tester.pump(const Duration(milliseconds: 150));
      expect(state.cardsComputed, 2, reason: 'once for the whole word');
      expect(wallCards(tester), ['r10007']);
      expect(state.facetsComputed, 1, reason: "the counts are the sheet's: not asked for while it is closed");

      await tester.tap(wallKey('view-artist'));
      await tester.pumpAndSettle();
      expect(state.cardsComputed, 3);
      await openFilters(tester);
      expect((state.cardsComputed, state.facetsComputed), (3, 2), reason: "the sheet shows the page's cards");
      await tapFilter(tester, 'year-2007');
      expect((state.cardsComputed, state.facetsComputed), (4, 3));
      app.router.pop();
      await tester.pumpAndSettle();

      // Another read of the forum is another index.
      await tester.tap(wallKey('more'));
      await tester.pumpAndSettle();
      await tester.tap(wallKey('refresh'));
      await tester.pumpAndSettle();
      expect(state.cardsComputed, 5);
    });

    test('follow the index, the filter, the view, the order, the names and the dictionary', () {
      final index = BgmMusicIndex(BgmMusicWall.fromJson(musicMemberWall())!);
      final state = BgmMusicWallState();
      const names = (AppLocale.zhCn, 0);
      final first = state.cards(index, BgmMusicView.release, BgmMusicSort.recent, AppLocale.zhCn, names);
      expect(first.map((c) => c.id), [7001, 7002, 7004, 7003, 3000000001]);
      expect(
        state.cards(index, BgmMusicView.release, BgmMusicSort.recent, AppLocale.zhCn, names),
        same(first),
      );
      expect(state.cardsComputed, 1);
      expect(state.positionOf('bgmmusic-wall-card-r7004'), 2);
      expect(state.positionOf('bgmmusic-wall-card-r7006'), isNull);

      expect(
        state.cards(index, BgmMusicView.release, BgmMusicSort.date, AppLocale.zhCn, names).map((c) => c.id).first,
        7002,
      );
      expect(state.positionOf('bgmmusic-wall-card-r7004'), 3, reason: 'the positions follow the cards');
      expect(state.cards(index, BgmMusicView.artist, BgmMusicSort.date, AppLocale.zhCn, names), hasLength(3));
      expect(state.positionOf('bgmmusic-wall-card-a9002'), 2, reason: 'after the two with a release of 2024');
      expect(state.cards(index, BgmMusicView.artist, BgmMusicSort.date, AppLocale.en, (AppLocale.en, 0)), hasLength(3));
      expect(state.cardsComputed, 4);

      var told = 0;
      state
        ..addListener(() => told++)
        ..filter = state.filter.copyWith(media: BgmMusicMedia.live);
      expect(told, 1);
      expect(state.cards(index, BgmMusicView.release, BgmMusicSort.recent, AppLocale.zhCn, names).single.id, 7004);
      expect(state.facets(index).mediaAll, 5);
      expect(state.facets(index), same(state.facets(index)));
      expect((state.cardsComputed, state.facetsComputed), (5, 1));
      // The same filters again are no change.
      state.filter = const BgmMusicFilter(media: BgmMusicMedia.live, kind: BgmMusicKind.none);
      expect(told, 1);
      state.cards(index, BgmMusicView.release, BgmMusicSort.recent, AppLocale.zhCn, names);
      expect(state.cardsComputed, 5);

      // The dictionary arriving changes what a search finds.
      state.filter = const BgmMusicFilter(query: '示例演唱會');
      expect(state.cards(index, BgmMusicView.release, BgmMusicSort.recent, AppLocale.zhCn, names), isEmpty);
      expect(state.facets(index).mediaAll, 0);
      ChineseDisplay.instance.useConverters(t2s: wallT2s());
      expect(state.cards(index, BgmMusicView.release, BgmMusicSort.recent, AppLocale.zhCn, names).single.id, 7004);
      expect(state.facets(index).mediaAll, 1);

      // Another read of the forum.
      final again = BgmMusicIndex(BgmMusicWall.fromJson(musicMemberWall())!);
      final before = state.cardsComputed;
      expect(
        state.cards(again, BgmMusicView.release, BgmMusicSort.recent, AppLocale.zhCn, names).single.release,
        same(again.entry(7004)),
      );
      expect(state.cardsComputed, before + 1);
      state.dispose();
    });

    test('the thread type of the route is taken once, when the boards have it', () {
      final index = BgmMusicIndex(BgmMusicWall.fromJson(musicMemberWall())!);
      final state = BgmMusicWallState(typeId: 2);
      expect(state.filter.type, 0);
      state.adopt(index);
      expect(state.filter.type, 2);
      state
        ..filter = state.filter.copyWith(type: 0)
        ..adopt(index);
      expect(state.filter.type, 0, reason: 'only the first index');
      final unknown = BgmMusicWallState(typeId: 99)..adopt(index);
      expect(unknown.filter.type, 0);
      expect((BgmMusicWallState(typeId: 0)..adopt(index)).filter.type, 0);
      expect((BgmMusicWallState()..adopt(index)).filter.type, 0);
    });
  });
}
