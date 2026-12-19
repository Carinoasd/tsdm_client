/// The filters of the music wall (`showBgmMusicWallFilterSheet`, music.js `renderFilters` and `facets`):
///
/// - Each group filters the grid at once; the numbers of a group count the releases under the other filters.
/// - An option shows when a release would show under it, or when it is the one chosen.
/// - The filters in effect are chips on the page that remove them, with one that removes all; the button of the
///   sheet carries their number.
/// - The years are folded to the 12 latest, the one chosen always shown.
/// - The thread type the page was opened with starts the thread-type filter when the boards have it.
/// - The sheet fits a small phone with large text.
/// - Removing the chip of the search, the sheet and the order menus leave the on-screen keyboard down.
library;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:talker_flutter/talker_flutter.dart';
import 'package:tsdm_client/features/bgmmusic/repository/bgmmusic_repository.dart';
import 'package:tsdm_client/features/bgmmusic/utils/music_choices_store.dart';
import 'package:tsdm_client/features/bgmmusic/widgets/music_wall_filter_sheet.dart';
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

  Future<void> closeSheet(WidgetTester tester) async {
    app.router.pop();
    await tester.pumpAndSettle();
  }

  /// The label of the chip of a filter in effect on the page, null when there is none.
  String? active(WidgetTester tester, String what) {
    final chip = wallKey('active-$what');
    return chip.evaluate().isEmpty ? null : (tester.widget<InputChip>(chip).label as Text).data;
  }

  /// The number on the filters button, null when it shows none.
  String? badge(WidgetTester tester) {
    final b = tester.widget<Badge>(find.descendant(of: wallKey('filters'), matching: find.byType(Badge)));
    return b.isLabelVisible ? (b.label! as Text).data : null;
  }

  group('the groups', () {
    testWidgets('every option of the sample wall with its number', (tester) async {
      await pumpWall(tester, app);
      expect(badge(tester), isNull);
      await openFilters(tester);
      expect(tester.widget<Text>(filterKey('count')).data, '5 张发行');
      Map<String, String?> chips(List<String> ids) => {for (final id in ids) id: filterChip(tester, id)};
      expect(chips(['media-all', 'media-audio', 'media-mv', 'media-live']), {
        'media-all': '全部  5',
        'media-audio': '音频  4',
        'media-mv': 'MV  1',
        'media-live': 'Live  1',
      });
      // "All" carries a number only where the plugin's does: the media and the thread types.
      expect(chips(['kind-all', 'kind-single', 'kind-album', 'kind-ost', 'kind-live']), {
        'kind-all': '全部',
        'kind-single': '单曲  2',
        'kind-album': '专辑  1',
        'kind-ost': '原声  1',
        'kind-live': 'Live  1',
      });
      expect(
        chips(['role-all', 'role-op', 'role-theme', 'role-ost', 'role-live', 'role-album', 'role-single', 'role-ed']),
        {
          'role-all': '全部',
          'role-op': '片头曲  1',
          'role-theme': '主题曲  1',
          'role-ost': '原声  1',
          'role-live': '演出  1',
          'role-album': '专辑  1',
          'role-single': '单曲  1',
          'role-ed': null,
        },
      );
      expect(
        chips([
          'source-all',
          'source-anime',
          'source-game',
          'source-drama',
          'source-movie',
          'source-live',
          'source-none',
        ]),
        {
          'source-all': '全部',
          'source-anime': '动画  1',
          'source-game': '游戏  1',
          'source-drama': '日剧  1',
          'source-movie': null,
          'source-live': '演出  1',
          'source-none': '原创 / 无出处  1',
        },
      );
      // The names of the thread types are the forum's, decoded; a type no thread shown has is left out.
      expect(chips(['type-all', 'type-1', 'type-2', 'type-3', 'type-0']), {
        'type-all': '全部  5',
        'type-1': '无损  3',
        'type-2': 'MP3 & AAC  2',
        'type-3': null,
        'type-0': null,
      });
      expect(chips(['year-all', 'year-2024', 'year-2023', 'year-2022', 'year-more']), {
        'year-all': '全部',
        'year-2024': '2024  3',
        'year-2023': '2023  1',
        'year-2022': '2022  1',
        'year-more': null,
      });
      // The order of the plugin's chips: the roles as ROLE_ORDER, the years the latest first.
      double x(String id) => tester.getTopLeft(filterKey(id)).dx;
      double y(String id) => tester.getTopLeft(filterKey(id)).dy;
      expect(y('media-all') < y('kind-all') && y('kind-all') < y('role-all'), isTrue);
      expect(
        y('role-all') < y('source-all') && y('source-all') < y('type-all') && y('type-all') < y('year-all'),
        isTrue,
      );
      expect(
        x('role-op') < x('role-theme') && x('year-2024') < x('year-2023') && x('year-2023') < x('year-2022'),
        isTrue,
      );
    });

    testWidgets('the media: the grid follows at once, the other groups count under it', (tester) async {
      await pumpWall(tester, app);
      await openFilters(tester);
      await tapFilter(tester, 'media-mv');
      expect(wallCards(tester), ['r7001'], reason: 'the grid under the sheet');
      expect(onCard('r7001', '1'), findsOneWidget, reason: 'the threads shown, not all four');
      expect(tester.widget<Text>(filterKey('count')).data, '1 张发行');
      expect(tester.widget<ChoiceChip>(filterKey('media-mv')).selected, isTrue);
      expect(tester.widget<ChoiceChip>(filterKey('media-all')).selected, isFalse);
      // Its own group counts without it; the others with it.
      expect(filterChip(tester, 'media-all'), '全部  5');
      expect(filterChip(tester, 'media-audio'), '音频  4');
      expect(filterChip(tester, 'kind-single'), '单曲  1');
      expect(filterChip(tester, 'kind-album'), isNull);
      expect(filterChip(tester, 'role-op'), '片头曲  1');
      expect(filterChip(tester, 'role-theme'), isNull);
      expect(filterChip(tester, 'source-anime'), '动画  1');
      expect(filterChip(tester, 'source-game'), isNull);
      expect(filterChip(tester, 'type-all'), '全部  1');
      expect(filterChip(tester, 'type-1'), isNull, reason: 'the video thread has no thread type');
      expect(filterChip(tester, 'year-2024'), '2024  1');
      expect(filterChip(tester, 'year-2023'), isNull);
      await tapFilter(tester, 'media-all');
      expect(wallCards(tester), hasLength(5));
      await closeSheet(tester);
      expect(forum.walls, 1);
    });

    testWidgets('the kind, the role, the source, the thread type and the year', (tester) async {
      await pumpWall(tester, app);
      await openFilters(tester);
      await tapFilter(tester, 'kind-single');
      expect(wallCards(tester), ['r7001', 'r3000000001']);
      expect(filterChip(tester, 'media-all'), '全部  2');
      expect(filterChip(tester, 'kind-album'), '专辑  1', reason: 'its own group counts without it');
      await tapFilter(tester, 'kind-all');

      await tapFilter(tester, 'role-theme');
      expect(wallCards(tester), ['r7002']);
      expect(filterChip(tester, 'source-drama'), '日剧  1');
      expect(filterChip(tester, 'source-anime'), isNull);
      await tapFilter(tester, 'role-all');

      await tapFilter(tester, 'source-none');
      expect(wallCards(tester), ['r3000000001']);
      await tapFilter(tester, 'source-game');
      expect(wallCards(tester), ['r7003'], reason: 'one option of a group at a time');
      await tapFilter(tester, 'source-all');

      await tapFilter(tester, 'type-2');
      expect(wallCards(tester), ['r7001', 'r7002']);
      expect(onCard('r7001', '1'), findsOneWidget);
      expect(filterChip(tester, 'media-all'), '全部  2');
      expect(filterChip(tester, 'media-mv'), isNull);
      expect(filterChip(tester, 'type-1'), '无损  3');
      await tapFilter(tester, 'type-all');

      await tapFilter(tester, 'year-2024');
      expect(wallCards(tester), ['r7001', 'r7002', 'r3000000001']);
      expect(filterChip(tester, 'kind-ost'), isNull);
      expect(filterChip(tester, 'year-2022'), '2022  1');
      // Two filters together.
      await tapFilter(tester, 'kind-album');
      expect(wallCards(tester), ['r7002']);
      expect(filterChip(tester, 'year-2024'), '2024  1');
      expect(filterChip(tester, 'year-2022'), isNull, reason: 'no album of 2022');
    });

    testWidgets('an option chosen stays when nothing matches it any more', (tester) async {
      await pumpWall(tester, app);
      await openFilters(tester);
      await tapFilter(tester, 'kind-album');
      await closeSheet(tester);
      // No album has a thread with this in its title: the only release found is a concert.
      await wallSearch(tester, 'BDMV');
      expect(wallCards(tester), isEmpty);
      await openFilters(tester);
      expect(filterChip(tester, 'kind-album'), '专辑  0');
      expect(tester.widget<ChoiceChip>(filterKey('kind-album')).selected, isTrue);
      expect(filterChip(tester, 'kind-live'), 'Live  1');
      expect(filterChip(tester, 'kind-single'), isNull);
      expect(filterChip(tester, 'media-all'), '全部  0');
      expect(filterChip(tester, 'media-audio'), isNull);
      expect(filterChip(tester, 'type-all'), '全部  0');
      expect(tester.widget<Text>(filterKey('count')).data, '0 张发行');
      // A press on the option chosen keeps it.
      await tapFilter(tester, 'kind-album');
      expect(tester.widget<ChoiceChip>(filterKey('kind-album')).selected, isTrue);
      expect(wallCards(tester), isEmpty);
      await tapFilter(tester, 'kind-live');
      expect(wallCards(tester), ['r7004']);
      expect(filterChip(tester, 'kind-album'), isNull, reason: 'no longer the one chosen');
    });

    testWidgets('the artists and works views count releases too', (tester) async {
      await pumpWall(tester, app);
      await tester.tap(wallKey('view-artist'));
      await tester.pumpAndSettle();
      await openFilters(tester);
      expect(tester.widget<Text>(filterKey('count')).data, '3 位艺术家');
      await tapFilter(tester, 'kind-ost');
      expect(wallCards(tester), ['a9002']);
      expect(tester.widget<Text>(filterKey('count')).data, '1 位艺术家');
      expect(filterChip(tester, 'media-all'), '全部  1');
    });

    testWidgets('the names of the options follow the language and the script', (tester) async {
      ChineseDisplay.instance.useConverters(t2s: wallT2s(), s2t: wallS2t());
      await pumpWall(tester, app, locale: AppLocale.zhTw, chineseDisplay: ChineseDisplayMode.traditional);
      await openFilters(tester);
      expect(find.text('篩選'), findsOneWidget);
      expect(filterChip(tester, 'media-audio'), '音訊  4');
      expect(filterChip(tester, 'type-1'), '無損  3', reason: "the forum's own text, in the member's script");
      expect(filterChip(tester, 'source-none'), '原創 / 無出處  1');
    });
  });

  group('the filters in effect', () {
    testWidgets('are chips on the page that remove them; the button counts them', (tester) async {
      await pumpWall(tester, app);
      await openFilters(tester);
      await tapFilter(tester, 'media-audio');
      await tapFilter(tester, 'kind-single');
      await tapFilter(tester, 'role-op');
      await tapFilter(tester, 'source-anime');
      await tapFilter(tester, 'type-1');
      await tapFilter(tester, 'year-2024');
      await closeSheet(tester);
      expect(wallCards(tester), ['r7001']);
      expect(
        {
          for (final what in ['media', 'kind', 'role', 'source', 'type', 'year', 'query']) what: active(tester, what),
        },
        {'media': '音频', 'kind': '单曲', 'role': '片头曲', 'source': '动画', 'type': '无损', 'year': '2024 年', 'query': null},
      );
      expect(badge(tester), '6');
      expect(tester.widget<IconButton>(wallKey('filters')).tooltip, '筛选（6 项）');

      // Removing one leaves the others.
      await tester.tap(
        find.descendant(of: wallKey('active-year'), matching: find.byTooltip('移除筛选：2024 年')),
      );
      await tester.pumpAndSettle();
      expect(active(tester, 'year'), isNull);
      expect(active(tester, 'role'), '片头曲');
      expect(badge(tester), '5');

      // The search is one of them.
      await wallSearch(tester, ' サンプル ');
      expect(active(tester, 'query'), '搜索：サンプル');
      expect(badge(tester), '6');
      await tester.tap(
        find.descendant(of: wallKey('active-query'), matching: find.byTooltip('移除筛选：搜索：サンプル')),
      );
      await tester.pumpAndSettle();
      expect(active(tester, 'query'), isNull);
      expect(tester.widget<TextField>(wallKey('search')).controller!.text, isEmpty);
      expect(active(tester, 'media'), '音频');

      // All at once, the search with them.
      await wallSearch(tester, 'サンプル');
      await tester.tap(wallKey('clear'));
      await tester.pumpAndSettle();
      expect(wallCards(tester), hasLength(5));
      expect(wallKey('clear'), findsNothing);
      expect(badge(tester), isNull);
      expect(tester.widget<TextField>(wallKey('search')).controller!.text, isEmpty);
      expect(tester.widget<IconButton>(wallKey('filters')).tooltip, '筛选');
      // The sheet shows them taken back.
      await openFilters(tester);
      expect(tester.widget<ChoiceChip>(filterKey('role-all')).selected, isTrue);
      expect(tester.widget<ChoiceChip>(filterKey('year-all')).selected, isTrue);
    });

    testWidgets("the sheet's clear-all leaves the search, which is the page's field", (tester) async {
      await pumpWall(tester, app);
      await wallSearch(tester, 'サンプル歌手');
      await openFilters(tester);
      await tapFilter(tester, 'kind-album');
      expect(wallCards(tester), ['r7002']);
      await tapFilter(tester, 'clear');
      await closeSheet(tester);
      expect(active(tester, 'kind'), isNull);
      expect(active(tester, 'query'), '搜索：サンプル歌手');
      expect(wallCards(tester), ['r7001', 'r7002', 'r7004']);
    });
  });

  group('the years', () {
    testWidgets('are folded to the 12 latest, the one chosen always shown', (tester) async {
      forum.wall = () => wallOf(40);
      await pumpWall(tester, app);
      await openFilters(tester);
      expect(filterChip(tester, 'year-2019'), '2019  2');
      expect(filterChip(tester, 'year-2008'), '2008  2', reason: 'the twelfth');
      expect(filterChip(tester, 'year-2007'), isNull);
      expect(filterChip(tester, 'year-more'), '更早（8）');
      await tapFilter(tester, 'year-more');
      expect(filterChip(tester, 'year-2007'), '2007  2');
      expect(filterChip(tester, 'year-2000'), '2000  2');
      expect(filterChip(tester, 'year-more'), '收起');
      await tapFilter(tester, 'year-2001');
      expect(wallCards(tester), ['r10021', 'r10001']);
      await tapFilter(tester, 'year-more');
      expect(filterChip(tester, 'year-2001'), '2001  2', reason: 'the year filtered by is not folded away');
      expect(filterChip(tester, 'year-2002'), isNull);
      expect(filterChip(tester, 'year-more'), '更早（8）');
      expect(tester.takeException(), isNull);
    });

    testWidgets('twelve years or fewer have nothing to fold', (tester) async {
      forum.wall = () => wallOf(30, years: 12);
      await pumpWall(tester, app);
      await openFilters(tester);
      expect(filterChip(tester, 'year-2000'), isNotNull);
      expect(filterKey('year-more'), findsNothing);
    });
  });

  group('the thread type of the route', () {
    testWidgets('starts the thread-type filter', (tester) async {
      await pumpWall(tester, app, typeId: 2);
      expect(wallCards(tester), ['r7001', 'r7002']);
      expect(active(tester, 'type'), 'MP3 & AAC');
      expect(badge(tester), '1');
      await openFilters(tester);
      expect(tester.widget<ChoiceChip>(filterKey('type-2')).selected, isTrue);
      await tapFilter(tester, 'type-all');
      await closeSheet(tester);
      expect(wallCards(tester), hasLength(5));
      // Taken back by the member, it does not come back with the next read.
      await tester.tap(wallKey('refresh'));
      await tester.pumpAndSettle();
      expect(forum.walls, 2);
      expect(active(tester, 'type'), isNull);
    });

    testWidgets('is ignored when the boards have no such type', (tester) async {
      await pumpWall(tester, app, typeId: 99);
      expect(wallCards(tester), hasLength(5));
      expect(active(tester, 'type'), isNull);
    });

    testWidgets('boards without thread types have no such group', (tester) async {
      final wall = musicMemberWall()..['types'] = <dynamic>[];
      forum.wall = () => wall;
      await pumpWall(tester, app, typeId: 2);
      expect(wallCards(tester), hasLength(5));
      await openFilters(tester);
      expect(filterKey('type-all'), findsNothing);
      expect(filterKey('media-all'), findsOneWidget);
    });
  });

  group('the sheet', () {
    for (final locale in AppLocale.values) {
      testWidgets('fits a small phone with large text (${locale.languageTag})', (tester) async {
        forum.wall = () => wallOf(60, years: 30);
        await pumpWall(tester, app, locale: locale, size: const Size(360, 760), textScale: 1.3);
        await openFilters(tester);
        expect(find.byType(BgmMusicWallFilterSheet), findsOneWidget);
        expect(tester.takeException(), isNull);
        // Every group can be reached: the sheet scrolls.
        await tapFilter(tester, 'year-more');
        await tapFilter(tester, 'year-2000');
        expect(tester.widget<ChoiceChip>(filterKey('year-2000')).selected, isTrue);
        await tapFilter(tester, 'media-audio');
        expect(tester.takeException(), isNull);
        await closeSheet(tester);
        expect(wallKey('active-year'), findsOneWidget);
        expect(tester.takeException(), isNull);
      });
    }

    testWidgets('opening it releases the search field', (tester) async {
      await pumpWall(tester, app);
      await tester.tap(wallKey('search'));
      await tester.pump();
      expect(tester.testTextInput.isVisible, isTrue);
      await openFilters(tester);
      expect(tester.testTextInput.isVisible, isFalse);
      await closeSheet(tester);
      expect(tester.testTextInput.isVisible, isFalse, reason: 'the keyboard does not come back with the page');
    });
  });

  group('the search field keeps the keyboard down', () {
    testWidgets('when the chip of the search is removed', (tester) async {
      await pumpWall(tester, app, size: const Size(360, 800));
      await wallSearch(tester, 'サンプル');
      FocusManager.instance.primaryFocus?.unfocus();
      await tester.pumpAndSettle();
      expect(tester.testTextInput.isVisible, isFalse);
      await tester.tap(find.descendant(of: wallKey('active-query'), matching: find.byType(Tooltip)));
      await tester.pumpAndSettle();
      expect(active(tester, 'query'), isNull);
      expect(tester.testTextInput.isVisible, isFalse, reason: 'only the search was to go, not the grid');
      // The field's own clear button keeps the focus in the field, the button going away under it.
      await tester.enterText(wallKey('search'), 'BDMV');
      await tester.pumpAndSettle();
      await tester.tap(wallKey('search-clear'));
      await tester.pumpAndSettle();
      expect(tester.testTextInput.isVisible, isTrue);
    });

    for (final (name, size, menu) in [
      ('the order menu', const Size(800, 2400), 'sort'),
      ("a phone's menu", const Size(400, 800), 'more'),
    ]) {
      testWidgets('when $name is opened and an order chosen', (tester) async {
        await pumpWall(tester, app, size: size);
        await tester.tap(wallKey('search'));
        await tester.pump();
        expect(tester.testTextInput.isVisible, isTrue);
        await tester.tap(wallKey(menu));
        await tester.pumpAndSettle();
        expect(tester.testTextInput.isVisible, isFalse);
        await tester.tap(wallKey('sort-name'));
        await tester.pumpAndSettle();
        expect(wallCards(tester).first, 'r3000000001');
        expect(tester.testTextInput.isVisible, isFalse, reason: 'the keyboard does not come back over the grid');
      });
    }
  });
}
