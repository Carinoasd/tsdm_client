/// The poster wall page of the Bangumi index plugin, with a fake forum:
///
/// - One poster per subject with threads, the unsorted card last for an editor only; the count, the pending notice;
///   a screen reader's label per poster (title, kind, years, threads).
/// - The filter sheet narrows the grid at once; the filters in effect are chips to remove, with "clear all".
/// - The search narrows the grid; nothing matching shows the empty state.
/// - A work for adults is blurred until "show R18 covers" is on.
/// - The manage mode: offered to an editor only; it adds the editor action, an edit button per poster and sends the
///   unsorted card to the editor's unmatched tab; the wall loads again after an edit page closes.
/// - A tag tapped on a work page comes back as a filter of the wall.
/// - The keyboard focus on a chip of the filters in effect does not fall to the page when the chip goes away.
/// - A wall asked for one thread type has no type filter to remove: the plugin sent that type only.
/// - A wall the plugin refuses says why: not enabled, a guest asked to log in, no answer with a retry.
library;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:talker_flutter/talker_flutter.dart';
import 'package:tsdm_client/features/bgmindex/repository/bgmindex_repository.dart';
import 'package:tsdm_client/features/bgmindex/view/bgmindex_wall_page.dart';
import 'package:tsdm_client/features/bgmindex/widgets/wall_controller.dart';
import 'package:tsdm_client/features/bgmindex/widgets/work_summary.dart';
import 'package:tsdm_client/i18n/strings.g.dart';
import 'package:tsdm_client/instance.dart';
import 'package:tsdm_client/shared/models/data_saver_mode.dart';
import 'package:tsdm_client/widgets/failure_view.dart';

import 'fixtures/bgmindex_pages.dart';

Translations get tr => LocaleSettings.instance.currentTranslations;

Finder _poster(Object sid) => find.byKey(ValueKey('bgmindex-poster-$sid'));

void main() {
  setUpAll(() async {
    talker = TalkerFlutter.init(settings: TalkerSettings(enabled: false));
    await bgmLoadLocales();
  });

  setUp(() {
    BgmIndexRepository.resetMemory();
    BgmIndexWallMemory.reset();
    resetWorkSummaries();
  });

  Future<BgmTestApp> show(WidgetTester tester, Object? Function() wall, {int? typeId}) async {
    final app = BgmTestApp(BgmFakeForum(wall: wall));
    await app.pump(
      tester,
      (repo) => BgmIndexWallPage(
        fid: 10,
        typeId: typeId,
        repository: repo,
        dataSaver: DataSaverMode.always,
        now: () => DateTime.utc(2024, 7, 2),
      ),
    );
    return app;
  }

  testWidgets('an editor: a poster per subject, the unsorted card last, the count and the pending notice', (
    tester,
  ) async {
    final app = await show(tester, bgmEditorWall);
    expect(app.forum.gets.single, '${BgmIndexRepository.apiUrl}&do=list&fid=10');
    for (final sid in [5001, 5002, 5003, 'unsorted']) {
      expect(_poster(sid), findsOneWidget, reason: '$sid');
    }
    // Most recent reply first (5002 and 5003 share thread 1002), the unsorted card last.
    final xs = [
      for (final sid in [5002, 5003, 5001]) tester.getTopLeft(_poster(sid)),
    ];
    expect(xs[0].dx < xs[1].dx && xs[1].dx < xs[2].dx, isTrue);
    expect(tester.getTopLeft(_poster('unsorted')).dy, greaterThanOrEqualTo(xs[2].dy));
    expect(find.text(tr.bgmIndex.wall.count(n: 3)), findsOneWidget);
    expect(find.text(tr.bgmIndex.wall.pending(n: 2)), findsOneWidget);
    expect(find.text(tr.bgmIndex.wall.forumTitle(forum: '动画')), findsOneWidget);
    // The kind on a poster that is no TV series; the years.
    expect(find.descendant(of: _poster(5002), matching: find.text(tr.bgmIndex.kinds.movie)), findsOneWidget);
    expect(find.descendant(of: _poster(5001), matching: find.text(tr.bgmIndex.kinds.tv)), findsNothing);
    expect(find.descendant(of: _poster(5002), matching: find.text('2024')), findsOneWidget);
    final handle = tester.ensureSemantics();
    expect(
      find.bySemanticsLabel(
        [
          '示例作品',
          tr.bgmIndex.kinds.tv,
          '2022',
          tr.bgmIndex.wall.threadsCount(n: 1),
        ].join(tr.bgmIndex.wall.labelSeparator),
      ),
      findsOneWidget,
    );
    handle.dispose();
    expect(find.byKey(const ValueKey('bgmindex-wall-manage')), findsOneWidget);
  });

  testWidgets('a member: no unsorted card, no manage mode', (tester) async {
    await show(tester, bgmMemberWall);
    expect(_poster(5001), findsOneWidget);
    expect(_poster('unsorted'), findsNothing);
    expect(find.byKey(const ValueKey('bgmindex-wall-manage')), findsNothing);
    expect(find.text(tr.bgmIndex.wall.count(n: 3)), findsOneWidget);
  });

  testWidgets('the filter sheet narrows the grid; the filters in effect are chips to remove', (tester) async {
    await show(tester, bgmEditorWall);
    await tester.tap(find.byKey(const ValueKey('bgmindex-wall-filters')));
    await tester.pumpAndSettle();
    // Every count is of works: TV 1, film 1, OVA 1 (OAD).
    expect(find.byKey(const ValueKey('bgmindex-filter-kind-movie')), findsOneWidget);
    expect(find.byKey(const ValueKey('bgmindex-filter-kind-web')), findsNothing);
    await tester.tap(find.byKey(const ValueKey('bgmindex-filter-kind-movie')));
    await tester.pumpAndSettle();
    // The sheet and the grid under it follow: one work now.
    expect(find.text(tr.bgmIndex.wall.count(n: 1)), findsNWidgets(2));
    await tester.tap(find.byTooltip(tr.general.close));
    await tester.pumpAndSettle();
    expect(_poster(5002), findsOneWidget);
    expect(_poster(5001), findsNothing);
    expect(_poster('unsorted'), findsNothing, reason: 'no unsorted thread while the works are filtered');
    expect(find.text(tr.bgmIndex.wall.count(n: 1)), findsOneWidget);
    final chip = find.byKey(const ValueKey('bgmindex-active-kind'));
    expect(chip, findsOneWidget);
    // Removed: every poster again.
    await tester.tap(find.byTooltip(tr.bgmIndex.wall.removeFilter(label: tr.bgmIndex.kinds.movie)));
    await tester.pumpAndSettle();
    expect(_poster(5001), findsOneWidget);
    expect(_poster('unsorted'), findsOneWidget);
    expect(find.byKey(const ValueKey('bgmindex-active-kind')), findsNothing);
  });

  testWidgets('a source and a genre from the sheet, then clear all', (tester) async {
    await show(tester, bgmEditorWall);
    await tester.tap(find.byKey(const ValueKey('bgmindex-wall-filters')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('bgmindex-filter-genre-音乐')));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip(tr.general.close));
    await tester.pumpAndSettle();
    expect(_poster(5001), findsOneWidget);
    expect(_poster(5002), findsNothing);
    expect(find.byKey(const ValueKey('bgmindex-active-genre-音乐')), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('bgmindex-active-clear')));
    await tester.pumpAndSettle();
    expect(_poster(5002), findsOneWidget);
  });

  testWidgets('the search narrows the grid; nothing matching is the empty state', (tester) async {
    await show(tester, bgmEditorWall);
    await tester.enterText(find.byKey(const ValueKey('bgmindex-wall-search')), 'another WORK');
    await tester.pump(const Duration(milliseconds: 200));
    await tester.pumpAndSettle();
    expect(_poster(5002), findsOneWidget);
    expect(_poster(5001), findsNothing);
    await tester.enterText(find.byKey(const ValueKey('bgmindex-wall-search')), 'nothing like it');
    await tester.pump(const Duration(milliseconds: 200));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('bgmindex-wall-empty')), findsOneWidget);
    await tester.tap(find.byTooltip(tr.bgmIndex.wall.clearSearch));
    await tester.pumpAndSettle();
    expect(_poster(5001), findsOneWidget);
  });

  testWidgets('a work for adults is blurred until R18 covers are shown', (tester) async {
    await show(tester, bgmEditorWall);
    expect(find.descendant(of: _poster(5002), matching: find.byType(ImageFiltered)), findsOneWidget);
    expect(find.descendant(of: _poster(5002), matching: find.text(tr.bgmIndex.wall.r18Badge)), findsOneWidget);
    expect(find.descendant(of: _poster(5001), matching: find.byType(ImageFiltered)), findsNothing);
    await tester.tap(find.byKey(const ValueKey('bgmindex-wall-filters')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('bgmindex-filter-r18')));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip(tr.general.close));
    await tester.pumpAndSettle();
    expect(find.descendant(of: _poster(5002), matching: find.byType(ImageFiltered)), findsNothing);
    expect(BgmIndexWallMemory.showNsfw, isTrue, reason: 'kept for the run');
  });

  testWidgets('the manage mode: edit buttons, the editor, the unsorted card to the unmatched tab, a reload after', (
    tester,
  ) async {
    final app = await show(tester, bgmEditorWall);
    expect(find.byTooltip(tr.bgmIndex.wall.fixSubject), findsNothing);
    expect(find.byKey(const ValueKey('bgmindex-wall-editor')), findsNothing);
    await tester.tap(find.byKey(const ValueKey('bgmindex-wall-manage')));
    await tester.pumpAndSettle();
    expect(find.byTooltip(tr.bgmIndex.wall.fixSubject), findsNWidgets(3));
    expect(find.byKey(const ValueKey('bgmindex-wall-editor')), findsOneWidget);

    await tester.tap(_poster('unsorted'));
    await tester.pumpAndSettle();
    // The wall's forum 10 is above the edited ones (11, 12, 13): the editor is opened for all of them.
    expect(app.opened.last, '/bgmIndexEdit?tab=unmatched');
    await app.back(tester);
    expect(app.forum.walls, 2);

    await tester.tap(find.descendant(of: _poster(5001), matching: find.byTooltip(tr.bgmIndex.wall.fixSubject)));
    await tester.pumpAndSettle();
    expect(app.opened.last, '/bgmIndexWorkEdit/5001');
    await app.back(tester);
    expect(app.forum.walls, 3);

    await tester.tap(find.byKey(const ValueKey('bgmindex-wall-editor')));
    await tester.pumpAndSettle();
    expect(app.opened.last, '/bgmIndexEdit');
    await app.back(tester);
    expect(app.forum.walls, 4);
  });

  testWidgets('without the manage mode the unsorted card opens its threads', (tester) async {
    final app = await show(tester, bgmEditorWall);
    await tester.tap(_poster('unsorted'));
    await tester.pumpAndSettle();
    expect(app.router.state.uri.toString(), '/bgmIndexWork/0?fid=10');
    expect(find.textContaining('未归类的帖子', findRichText: true), findsOneWidget);
  });

  testWidgets("a work page's tag comes back as a filter of the wall", (tester) async {
    final app = await show(tester, bgmEditorWall);
    await tester.tap(_poster(5001));
    await tester.pumpAndSettle();
    expect(app.forum.walls, 1, reason: 'the work page uses the wall it was given');
    await tester.tap(find.byKey(const ValueKey('bgmindex-work-tag-日常')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('bgmindex-active-genre-日常')), findsOneWidget);
    expect(_poster(5001), findsOneWidget);
    expect(_poster(5002), findsNothing);
  });

  group('a wall the plugin refuses', () {
    testWidgets('not enabled', (tester) async {
      await show(tester, () => (status: 404, data: '{"error":"forum_disabled"}'));
      expect(find.text(tr.bgmIndex.errors.disabled), findsOneWidget);
      expect(find.byKey(failureRetryKey), findsNothing);
    });

    testWidgets('a guest is asked to log in', (tester) async {
      await show(tester, () => (status: 403, data: '{"error":"no_permission","login":true}'));
      expect(find.byKey(failureLoginKey), findsOneWidget);
      expect(find.text(tr.bgmIndex.errors.noPermission), findsOneWidget);
    });

    testWidgets('a member without access: the reason, no login', (tester) async {
      await show(tester, () => (status: 403, data: '{"error":"forum_password","login":false}'));
      expect(find.text(tr.bgmIndex.errors.forumPassword), findsOneWidget);
      expect(find.byKey(failureLoginKey), findsNothing);
    });

    testWidgets('no answer: a retry that loads the wall', (tester) async {
      Object? answer;
      final app = await show(tester, () => answer);
      expect(find.text(tr.bgmIndex.errors.failed), findsOneWidget);
      answer = bgmMemberWall();
      await tester.tap(find.byKey(failureRetryKey));
      await tester.pumpAndSettle();
      expect(app.forum.walls, 2);
      expect(_poster(5001), findsOneWidget);
    });
  });

  testWidgets('the order menu: by score', (tester) async {
    await show(tester, bgmMemberWall);
    await tester.tap(find.byKey(const ValueKey('bgmindex-wall-sort')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('bgmindex-sort-score')));
    await tester.pumpAndSettle();
    // 8.4, 7.9, 0.
    final xs = [
      for (final sid in [5001, 5002, 5003]) tester.getTopLeft(_poster(sid)).dx,
    ];
    expect(xs[0] < xs[1] && xs[1] < xs[2], isTrue);
    expect(BgmIndexWallMemory.sort.name, 'score');
  });

  testWidgets('every icon button of the app bar has a tooltip', (tester) async {
    await show(tester, bgmEditorWall);
    final handle = tester.ensureSemantics();
    for (final button in tester.widgetList<IconButton>(find.byType(IconButton))) {
      expect(button.tooltip, isNotNull, reason: '${button.key}');
    }
    expect(tester.getSemantics(find.byKey(const ValueKey('bgmindex-wall-refresh'))), isA<SemanticsNode>());
    handle.dispose();
  });

  Future<void> pickGenre(WidgetTester tester, String genre) async {
    await tester.tap(find.byKey(const ValueKey('bgmindex-wall-filters')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(ValueKey('bgmindex-filter-genre-$genre')));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip(tr.general.close));
    await tester.pumpAndSettle();
  }

  FocusNode focusOf(WidgetTester tester, Finder chip) =>
      Focus.of(tester.element(find.descendant(of: chip, matching: find.byType(Text)).first));

  testWidgets('"clear all" pressed with the keyboard: the focus goes to the filters button', (tester) async {
    await show(tester, bgmEditorWall);
    await pickGenre(tester, '音乐');
    final clear = find.byKey(const ValueKey('bgmindex-active-clear'));
    focusOf(tester, clear).requestFocus();
    await tester.pumpAndSettle();
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    expect(clear, findsNothing);
    expect(_poster(5002), findsOneWidget);
    final focused = FocusManager.instance.primaryFocus!;
    expect(focused, isNot(isA<FocusScopeNode>()), reason: 'not dropped to the page');
    expect(focused, same(Focus.of(tester.element(find.byIcon(Icons.filter_list_outlined)))));
  });

  testWidgets('the last chip deleted with the keyboard: the focus goes to the filters button', (tester) async {
    await show(tester, bgmEditorWall);
    await pickGenre(tester, '音乐');
    final chip = find.byKey(const ValueKey('bgmindex-active-genre-音乐'));
    // The chip's delete button, the one part of it that takes the focus.
    final delete = find.descendant(
      of: find.byTooltip(tr.bgmIndex.wall.removeFilter(label: '音乐')),
      matching: find.byType(Icon),
    );
    Focus.of(tester.element(delete)).requestFocus();
    await tester.pumpAndSettle();
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    expect(chip, findsNothing);
    expect(FocusManager.instance.primaryFocus, same(Focus.of(tester.element(find.byIcon(Icons.filter_list_outlined)))));
  });

  testWidgets('a wall of one thread type: no type filter to remove', (tester) async {
    final app = await show(tester, bgmEditorWall, typeId: 1);
    expect(app.forum.gets.single, '${BgmIndexRepository.apiUrl}&do=list&fid=10&typeid=1');
    expect(find.byKey(const ValueKey('bgmindex-active-type')), findsNothing);
    expect(find.byKey(const ValueKey('bgmindex-active-clear')), findsNothing);
    expect(find.byTooltip(tr.bgmIndex.wall.filters), findsOneWidget, reason: 'no filter counted');
  });
}
