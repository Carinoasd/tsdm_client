/// What a look at the poster wall of 1.69.0 with a member's eyes found, fixed:
///
/// - Coming back from a work page or the filter sheet no longer brings the on-screen keyboard up: the search field
///   gives its focus up before the wall is covered.
/// - Changing a filter, the order or the search brings the grid back to its top; a reload does not.
/// - A phone shows three posters a row (two with large text, or when three would be too narrow); a wide window as
///   many posters of 150 as fit.
/// - The covers of one row end at the same height whether a title takes one line or two.
/// - The years of the filter sheet are folded to the latest twelve, the year chosen always shown.
library;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:talker_flutter/talker_flutter.dart';
import 'package:tsdm_client/features/bgmindex/repository/bgmindex_repository.dart';
import 'package:tsdm_client/features/bgmindex/utils/wall_choices_store.dart';
import 'package:tsdm_client/features/bgmindex/view/bgmindex_wall_page.dart';
import 'package:tsdm_client/features/bgmindex/widgets/wall_controller.dart';
import 'package:tsdm_client/features/bgmindex/widgets/wall_cover.dart';
import 'package:tsdm_client/features/bgmindex/widgets/wall_filter_sheet.dart';
import 'package:tsdm_client/features/bgmindex/widgets/wall_poster.dart';
import 'package:tsdm_client/features/bgmindex/widgets/work_summary.dart';
import 'package:tsdm_client/i18n/strings.g.dart';
import 'package:tsdm_client/instance.dart';
import 'package:tsdm_client/shared/models/data_saver_mode.dart';

import 'fixtures/bgmindex_pages.dart';

Translations get tr => LocaleSettings.instance.currentTranslations;

Finder _poster(Object sid) => find.byKey(ValueKey('bgmindex-poster-$sid'));

const _search = ValueKey<String>('bgmindex-wall-search');

/// A wall of [n] made-up works (ids from 6000), one thread each, first aired in one of [years] years counted back from
/// 2024; every third title is long enough to take two lines on a poster.
Map<String, dynamic> _bigWall(int n, {int years = 1}) {
  final wall = bgmMemberWall();
  final subjects = <String, Object?>{};
  final threads = <Object?>[];
  for (var i = 0; i < n; i++) {
    final id = 6000 + i;
    final name = i % 3 == 0 ? '名字很长的第 $i 部示例作品的标题' : '作品 $i';
    subjects['$id'] = {
      'id': id,
      'ja': 'Work $i',
      'cn': name,
      'tw': '',
      'hk': '',
      'en': '',
      'ro': '',
      'pf': 'TV',
      'd': '${2024 - i % years}-01-0${1 + i % 9}',
      'de': '',
      'eps': 12,
      'sc': 7.0,
      'rk': 100 + i,
      'nsfw': 0,
      'img': '',
      'gn': ['TV'],
      'se': id,
    };
    threads.add({
      'id': 20000 + i,
      'f': 11,
      't': 0,
      's': 'thread $i',
      'a': 'Alice',
      'd': 1700000000 - i,
      // The latest reply follows the id: the order "recent" is the order of the ids.
      'lp': 1700000000 - i,
      'r': 0,
      'v': 1,
      'p': 0,
      'rp': 0,
      'dg': 0,
      'g': '',
      'sz': '',
      'sc': '',
      'res': '',
      'sids': [id],
    });
  }
  return wall
    ..['subjects'] = subjects
    ..['threads'] = threads
    ..['series'] = <String, Object?>{}
    ..['music'] = null;
}

void main() {
  setUpAll(() async {
    talker = TalkerFlutter.init(settings: TalkerSettings(enabled: false));
    await bgmLoadLocales();
  });

  setUp(() {
    BgmIndexRepository.resetMemory();
    BgmIndexWallMemory.reset();
    BgmIndexWallMemory.store = BgmIndexWallChoicesStore.memory();
    resetWorkSummaries();
  });

  Future<BgmTestApp> show(WidgetTester tester, Object? Function() wall, {Size? size, double textScale = 1}) async {
    final app = BgmTestApp(BgmFakeForum(wall: wall));
    if (textScale != 1) {
      tester.platformDispatcher.textScaleFactorTestValue = textScale;
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    }
    await app.pump(
      tester,
      (repo) => BgmIndexWallPage(
        fid: 10,
        repository: repo,
        dataSaver: DataSaverMode.always,
        now: () => DateTime.utc(2024, 7, 2),
      ),
    );
    if (size != null) {
      tester.view.physicalSize = size;
      await tester.pumpAndSettle();
    }
    return app;
  }

  double offsetOf(WidgetTester tester) => tester.state<ScrollableState>(find.byType(Scrollable).first).position.pixels;

  group('the keyboard does not come back with the member', () {
    testWidgets('from a work page opened while the search field had the focus', (tester) async {
      final app = await show(tester, bgmEditorWall);
      await tester.tap(find.byKey(_search));
      await tester.pump();
      await tester.enterText(find.byKey(_search), '示例作品');
      await tester.pumpAndSettle(const Duration(milliseconds: 200));
      expect(tester.testTextInput.isVisible, isTrue);

      await tester.tap(_poster(5001));
      await tester.pumpAndSettle();
      expect(tester.testTextInput.isVisible, isFalse, reason: 'released before the work page covers the wall');
      await app.back(tester);
      expect(_poster(5001), findsOneWidget);
      expect(tester.testTextInput.isVisible, isFalse, reason: 'back on the wall: no keyboard over the posters');
      // What was typed is still there, and so is its result.
      expect(tester.widget<TextField>(find.byKey(_search)).controller!.text, '示例作品');
      expect(_poster(5002), findsNothing);
    });

    testWidgets('from the filter sheet', (tester) async {
      await show(tester, bgmEditorWall);
      await tester.tap(find.byKey(_search));
      await tester.pump();
      expect(tester.testTextInput.isVisible, isTrue);
      await tester.tap(find.byKey(const ValueKey('bgmindex-wall-filters')));
      await tester.pumpAndSettle();
      expect(tester.testTextInput.isVisible, isFalse);
      await tester.tap(find.byTooltip(tr.general.close));
      await tester.pumpAndSettle();
      expect(tester.testTextInput.isVisible, isFalse);
    });

    testWidgets('a poster opened with the keyboard keeps the focus for the way back', (tester) async {
      final app = await show(tester, bgmEditorWall);
      // No text field has the focus: nothing is taken away from the poster that has it.
      final poster = find.descendant(of: _poster(5001), matching: find.byType(InkWell));
      final node = Focus.of(tester.element(find.descendant(of: poster, matching: find.byType(WallCover))))
        ..requestFocus();
      await tester.pump();
      await tester.tap(_poster(5001));
      await tester.pumpAndSettle();
      await app.back(tester);
      expect(node.hasFocus, isTrue);
    });
  });

  group('back to the top when the grid lists something else', () {
    Future<void> scrollDown(WidgetTester tester) async {
      await tester.drag(find.byType(CustomScrollView), const Offset(0, -900));
      await tester.pumpAndSettle();
      expect(offsetOf(tester), greaterThan(500));
    }

    testWidgets('a filter chosen in the sheet', (tester) async {
      await show(tester, () => _bigWall(90, years: 3), size: const Size(400, 800));
      await scrollDown(tester);
      await tester.tap(find.byKey(const ValueKey('bgmindex-wall-filters')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('bgmindex-filter-year-2023')));
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip(tr.general.close));
      await tester.pumpAndSettle();
      expect(offsetOf(tester), 0);
      // And taking the filter off again.
      await scrollDown(tester);
      await tester.drag(find.byType(CustomScrollView), const Offset(0, 2000));
      await tester.pumpAndSettle();
    });

    testWidgets('the order', (tester) async {
      await show(tester, () => _bigWall(90), size: const Size(400, 800));
      await scrollDown(tester);
      await tester.tap(find.byKey(const ValueKey('bgmindex-wall-more')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('bgmindex-sort-name')));
      await tester.pumpAndSettle();
      expect(offsetOf(tester), 0);
    });

    testWidgets('a reload keeps the place', (tester) async {
      final app = await show(tester, () => _bigWall(90), size: const Size(400, 800));
      await scrollDown(tester);
      final before = offsetOf(tester);
      await tester.tap(find.byKey(const ValueKey('bgmindex-wall-more')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('bgmindex-wall-refresh')));
      await tester.pumpAndSettle();
      expect(app.forum.walls, 2);
      expect(offsetOf(tester), before);
    });
  });

  group('the columns', () {
    test('three on a phone, two with large text or when three would be too narrow; 150 and up on a wide window', () {
      int phone(double window, {double scale = 1}) =>
          wallColumns(window - 24, spacing: 12, narrow: true, textScale: scale);
      for (final width in [360.0, 375.0, 393.0, 412.0, 480.0, 599.0]) {
        expect(phone(width), 3, reason: '$width');
      }
      expect(phone(393, scale: 1.3), 2);
      expect(phone(393, scale: 1.29), 3);
      expect(phone(340), 2, reason: 'three would be under 104 wide');
      int wide(double window) => wallColumns(window - 24, spacing: 12, narrow: false, textScale: 1);
      expect(wide(600), 3);
      expect(wide(800), 4);
      expect(wide(1440), 8);
      expect(wide(5000), 12);
      // No jump at the border between the two rules.
      expect(phone(599), wide(600));
    });

    testWidgets('a phone: three posters a row, six whole posters on the first screen', (tester) async {
      await show(tester, () => _bigWall(30), size: const Size(393, 800));
      final first = [for (var i = 0; i < 4; i++) tester.getRect(_poster(6000 + i))];
      expect(first[0].top, first[1].top);
      expect(first[1].top, first[2].top);
      expect(first[3].top, greaterThan(first[0].bottom - 1), reason: 'the fourth starts the second row');
      expect(first[3].left, first[0].left);
      expect(first[0].width, greaterThanOrEqualTo(wallPosterNarrowWidth));
      // Two rows fit under the search field and the count.
      expect(tester.getRect(_poster(6005)).bottom, lessThanOrEqualTo(800));
      expect(tester.takeException(), isNull);
    });

    testWidgets('a phone with large text: two a row, nothing overflows', (tester) async {
      await show(tester, () => _bigWall(12), size: const Size(360, 760), textScale: 1.3);
      expect(tester.getRect(_poster(6000)).top, tester.getRect(_poster(6001)).top);
      expect(tester.getRect(_poster(6002)).top, greaterThan(tester.getRect(_poster(6000)).top));
      expect(tester.takeException(), isNull);
    });

    testWidgets('a wide window keeps posters of 150 and more', (tester) async {
      await show(tester, () => _bigWall(12), size: const Size(800, 900));
      expect(tester.getSize(_poster(6000)).width, greaterThanOrEqualTo(wallPosterWidth));
      expect(tester.getRect(_poster(6003)).top, tester.getRect(_poster(6000)).top);
      expect(tester.getRect(_poster(6004)).top, greaterThan(tester.getRect(_poster(6000)).top));
    });
  });

  testWidgets('the covers of a row end at the same height, whatever the lines of the titles', (tester) async {
    for (final size in [const Size(393, 800), const Size(800, 900)]) {
      await show(tester, () => _bigWall(6), size: size);
      Rect cover(int sid) =>
          tester.getRect(find.descendant(of: _poster(sid), matching: find.byKey(const ValueKey('cover'))));
      // 6000 has a title of two lines, 6001 and 6002 of one.
      final long = cover(6000);
      final short = cover(6001);
      expect(short.top, long.top);
      expect(short.height, long.height, reason: '$size');
      expect(long.height / long.width, closeTo(wallPosterCoverRatio, 0.01));
      expect(cover(6002).bottom, long.bottom);
      await tester.pumpWidget(const SizedBox());
      BgmIndexWallMemory.reset();
    }
  });

  group('the years of the filter sheet', () {
    Future<void> openSheet(WidgetTester tester) async {
      await tester.tap(find.byKey(const ValueKey('bgmindex-wall-filters')));
      await tester.pumpAndSettle();
    }

    Finder year(int y) => find.byKey(ValueKey('bgmindex-filter-year-$y'));
    const more = ValueKey<String>('bgmindex-filter-year-more');

    testWidgets('folded to the latest twelve with a chip that shows the rest, and folds them again', (tester) async {
      await show(tester, () => _bigWall(40, years: 40));
      await openSheet(tester);
      expect(year(2024), findsOneWidget);
      expect(year(2024 - wallYearsShown + 1), findsOneWidget);
      expect(year(2024 - wallYearsShown), findsNothing);
      expect(find.widgetWithText(ActionChip, tr.bgmIndex.wall.moreGenres(n: 40 - wallYearsShown)), findsOneWidget);

      await tester.tap(find.byKey(more));
      await tester.pumpAndSettle();
      expect(year(2024 - wallYearsShown), findsOneWidget);
      await tester.scrollUntilVisible(year(1985), 200, scrollable: find.byType(Scrollable).last);
      expect(year(1985), findsOneWidget);
      expect(find.widgetWithText(ActionChip, tr.bgmIndex.wall.lessGenres), findsOneWidget);
      await tester.ensureVisible(find.byKey(more));
      await tester.tap(find.byKey(more));
      await tester.pumpAndSettle();
      expect(year(1985), findsNothing);
    });

    testWidgets('a year chosen stays in sight when it is not among the latest', (tester) async {
      await show(tester, () => _bigWall(40, years: 40));
      await openSheet(tester);
      await tester.tap(find.byKey(more));
      await tester.pumpAndSettle();
      await tester.scrollUntilVisible(year(1990), 200, scrollable: find.byType(Scrollable).last);
      await tester.tap(year(1990));
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.byKey(more));
      await tester.tap(find.byKey(more));
      await tester.pumpAndSettle();
      // Folded again: the latest twelve and the year chosen.
      expect(year(1990), findsOneWidget);
      expect(tester.widget<ChoiceChip>(year(1990)).selected, isTrue);
      expect(year(1991), findsNothing);
      expect(
        find.widgetWithText(ActionChip, tr.bgmIndex.wall.moreGenres(n: 40 - wallYearsShown - 1)),
        findsOneWidget,
      );
    });

    testWidgets('twelve years or fewer: every year, no chip', (tester) async {
      await show(tester, () => _bigWall(24, years: 12));
      await openSheet(tester);
      expect(year(2013), findsOneWidget);
      expect(find.byKey(more), findsNothing);
    });
  });
}
