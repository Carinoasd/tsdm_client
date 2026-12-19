/// The layout of the assign page of the music index's editor:
///
/// - Nothing overflows on a small phone (360 wide) with large text (1.3) in the three languages, in any state of the
///   page: the thread with its candidates, picks with their preview, the search with its source, hint and results,
///   the music of the same work, the hand-typed form with its notes, the same-name step, several threads, the menu,
///   and the pick page.
/// - The save bar stays above the on-screen keyboard (a Scaffold leaves its bottom bar under it).
/// - In a wide window the content keeps a readable width and the search is one row.
/// - Every button without a text has a tooltip.
library;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:talker_flutter/talker_flutter.dart';
import 'package:tsdm_client/features/bgmmusic/models/bgmmusic_mod.dart';
import 'package:tsdm_client/features/bgmmusic/repository/bgmmusic_mod_repository.dart';
import 'package:tsdm_client/features/bgmmusic/widgets/music_assign_pick_page.dart';
import 'package:tsdm_client/i18n/strings.g.dart';
import 'package:tsdm_client/instance.dart';
import 'package:tsdm_client/shared/models/data_saver_mode.dart';

import 'fixtures/bgmmusic_mod_editor.dart';
import 'fixtures/bgmmusic_pages.dart';
import 'fixtures/bgmmusic_s_assign.dart';

const _small = Size(360, 800);

/// Long names, as a store gives them.
Map<String, Object?> _longThread() {
  final thread = assignSample('mod_thread.json');
  final cands = thread['cands'] as List;
  (cands[0] as Map)
    ..['name'] = 'A Very Long Original Name Of A Release That Goes On And On (Limited Edition)'
    ..['cn'] = '一个非常非常长的示例发行中文名称用来检查换行'
    ..['artist'] = 'Alice、Bob、Carol and the Example Orchestra'
    ..['pf'] = 'MusicBrainz · CD · JP · ABCD-12345 · 12 首';
  thread['links'] = [cands[0], cands[2]];
  (thread['preview'] as Map)['text'] = '示例文字' * 60;
  return thread;
}

void main() {
  setUpAll(() async {
    talker = TalkerFlutter.init(settings: TalkerSettings(enabled: false));
    await musicLoadLocales();
  });
  setUp(BgmMusicModRepository.resetMemory);
  tearDown(() => snackbarKey.currentState?.clearSnackBars());

  void largeText(WidgetTester tester) {
    tester.platformDispatcher.textScaleFactorTestValue = 1.3;
    addTearDown(tester.platformDispatcher.clearAllTestValues);
  }

  for (final locale in AppLocale.values) {
    testWidgets('a small phone with large text, $locale: nothing overflows in any state', (tester) async {
      largeText(tester);
      final thread = _longThread();
      var assigns = 0;
      final editor = AssignEditor(
        answer: (op, _) => switch (op) {
          'thread' => assignJson(thread),
          'assign' when ++assigns == 1 => (status: 200, data: bgmMusicSample('mod_assign.json')),
          _ => null,
        },
      );
      final page = AssignApp(editor);
      // An overflow is an exception of the frame: any pump below fails on one.
      await page.open(tester, next: [2003], locale: locale, size: _small);
      final scroll = find.descendant(of: assignKey('list'), matching: find.byType(Scrollable)).first;

      Future<void> walk() async {
        // Every part of the list is laid out on its way past.
        await tester.fling(scroll, const Offset(0, -4000), 8000);
        await tester.pumpAndSettle();
        await tester.fling(scroll, const Offset(0, 6000), 8000);
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
      }

      // The thread, its links as picks with their preview, the candidates.
      await walk();
      // The save bar with the skip and the save side by side.
      expect(
        tester.getTopLeft(assignKey('save')).dx,
        greaterThanOrEqualTo(tester.getTopRight(assignKey('skip')).dx),
      );
      expect(tester.getBottomRight(assignKey('save')).dx, lessThanOrEqualTo(360));

      await assignTab(tester, 'search');
      await assignSource(tester, 'sonyselect');
      await walk();
      await assignSource(tester, 'bandcamp');
      await walk();
      // The source and the limit on one row, the keyword and its button under them, all inside the screen.
      await assignReveal(tester, assignKey('query'));
      expect(
        tester.getTopLeft(assignKey('query')).dy,
        greaterThanOrEqualTo(tester.getBottomLeft(assignKey('source')).dy),
      );
      expect(tester.getBottomRight(assignKey('limit')).dx, lessThanOrEqualTo(360));
      expect(tester.getBottomRight(assignKey('search')).dx, lessThanOrEqualTo(360));
      await tester.tap(assignKey('source'));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      await tester.tap(assignKey('source-local').last);
      await tester.pumpAndSettle();
      await walk();

      await assignTab(tester, 'related');
      await walk();

      await assignTab(tester, 'manual');
      await walk();
      await assignReveal(tester, manualKey('url'));
      await tester.enterText(manualKey('url'), 'not an address');
      await tester.enterText(manualKey('name'), '');
      await tester.ensureVisible(manualKey('save'));
      await tester.pumpAndSettle();
      await tester.tap(manualKey('save'));
      await tester.pumpAndSettle();
      await walk();

      await tester.tap(assignKey('menu'));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      await tester.tapAt(const Offset(10, 400));
      await tester.pumpAndSettle();

      // The same-name step over the page (the save of the picks is not offered beside the form).
      await assignTab(tester, 'related');
      await tester.tap(assignKey('save'));
      await tester.pumpAndSettle();
      expect(assignKey('same'), findsOneWidget);
      expect(tester.takeException(), isNull);
      final dialog = tester.getRect(assignKey('same'));
      expect(dialog.left, greaterThanOrEqualTo(0));
      expect(dialog.right, lessThanOrEqualTo(360));
      expect(tester.getBottomRight(assignKey('same-apply')).dx, lessThanOrEqualTo(dialog.right));
    });

    testWidgets('a small phone with large text, $locale: several threads and the pick page', (tester) async {
      largeText(tester);
      final editor = AssignEditor();
      await AssignApp(editor).open(
        tester,
        tids: [2002, 2003, 2004],
        query: 'Sample Single Alice',
        locale: locale,
        size: _small,
      );
      await assignPick(tester, 's7001');
      await assignPick(tester, 's7002');
      expect(tester.takeException(), isNull);
      await tester.tap(assignKey('menu'));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
    });

    testWidgets('a small phone with large text, $locale: the pick page', (tester) async {
      largeText(tester);
      final editor = AssignEditor();
      final repo = editor.repo();
      final conf = (await tester.runAsync(repo.editorConf))!;
      await MusicTestApp(MusicFakeForum(wall: musicEditorWall)).pump(
        tester,
        (_) => BgmMusicPickPage(
          repository: repo,
          conf: conf,
          source: 'local',
          keyword: 'Sample',
          leaveOut: const BgmMusicItem(sid: 7001, name: 'Sample Single'),
          threads: 12,
          dataSaver: DataSaverMode.always,
        ),
        locale: locale,
        size: _small,
      );
      await assignPick(tester, 's3000000001');
      await assignPick(tester, 's3000000002');
      await tester.fling(find.byType(Scrollable).first, const Offset(0, -3000), 8000);
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      final done = find.byKey(const ValueKey('bgmmusic-pick-done'));
      expect(tester.getBottomRight(done).dx, lessThanOrEqualTo(360));
      expect(
        tester.getTopLeft(done).dx,
        greaterThanOrEqualTo(tester.getTopRight(find.byKey(const ValueKey('bgmmusic-pick-cancel'))).dx),
      );
    });
  }

  testWidgets('the save bar stays above the on-screen keyboard', (tester) async {
    final editor = AssignEditor();
    await AssignApp(editor).open(tester, size: const Size(400, 800));
    await assignTab(tester, 'search');
    expect(tester.getBottomLeft(assignKey('save')).dy, greaterThan(700));

    // The keyboard takes the lower 300 of the 800.
    tester.view.viewInsets = const FakeViewPadding(bottom: 300);
    addTearDown(tester.view.resetViewInsets);
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    final save = tester.getRect(assignKey('save'));
    expect(save.bottom, lessThanOrEqualTo(500));
    expect(save.top, greaterThan(400));
    // And the list ends above the bar, not under it.
    expect(tester.getRect(assignKey('list')).bottom, lessThanOrEqualTo(save.top));
    // The save can be pressed there.
    await tester.ensureVisible(assignKey('check-s7001'));
    await tester.pumpAndSettle();
    await tester.tap(assignKey('check-s7001'));
    await tester.pumpAndSettle();
    await tester.tap(assignKey('save'));
    await tester.pumpAndSettle();
    expect(editor.bodiesOf('assign'), hasLength(1));
  });

  testWidgets('the pick page: its bar stays above the keyboard too', (tester) async {
    final editor = AssignEditor();
    final repo = editor.repo();
    final conf = (await tester.runAsync(repo.editorConf))!;
    await MusicTestApp(MusicFakeForum(wall: musicEditorWall)).pump(
      tester,
      (_) => BgmMusicPickPage(repository: repo, conf: conf, keyword: 'Sample', dataSaver: DataSaverMode.always),
      size: const Size(400, 800),
    );
    tester.view.viewInsets = const FakeViewPadding(bottom: 300);
    addTearDown(tester.view.resetViewInsets);
    await tester.pumpAndSettle();
    expect(tester.getRect(find.byKey(const ValueKey('bgmmusic-pick-done'))).bottom, lessThanOrEqualTo(500));
  });

  testWidgets('a wide window: a readable width, the search on one row', (tester) async {
    final editor = AssignEditor();
    await AssignApp(editor).open(tester, size: const Size(1200, 800));
    expect(tester.takeException(), isNull);
    final card = tester.getRect(assignKey('thread'));
    expect(card.width, lessThanOrEqualTo(840));
    // Centered.
    expect(card.left, closeTo(1200 - card.right, 1));

    await assignTab(tester, 'search');
    await tester.ensureVisible(assignKey('query'));
    await tester.pumpAndSettle();
    final source = tester.getRect(assignKey('source'));
    final query = tester.getRect(assignKey('query'));
    final limit = tester.getRect(assignKey('limit'));
    final button = tester.getRect(assignKey('search'));
    expect(source.right, lessThanOrEqualTo(query.left));
    expect(query.right, lessThanOrEqualTo(limit.left));
    expect(limit.right, lessThanOrEqualTo(button.left));
    expect(source.center.dy, closeTo(query.center.dy, 12));
    expect(tester.takeException(), isNull);
  });

  testWidgets('every button without a text has a tooltip; the parts are headings', (tester) async {
    final thread = _longThread();
    final editor = AssignEditor(answer: (op, _) => op == 'thread' ? assignJson(thread) : null);
    await AssignApp(editor).open(tester);
    final tr = assignT.bgmMusic.assign;
    expect(find.byTooltip(tr.openThread), findsOneWidget);
    expect(find.byTooltip(tr.more), findsOneWidget);
    await assignTab(tester, 'search');
    expect(find.byTooltip(tr.search), findsOneWidget);
    for (final button in tester.widgetList<IconButton>(find.byType(IconButton))) {
      expect(button.tooltip, isNotEmpty);
    }
    // The lists are named for a screen reader, and the parts of the page are headings.
    Finder labelled(String label) => find.byWidgetPredicate((w) => w is Semantics && w.properties.label == label);
    expect(labelled(tr.source), findsOneWidget);
    expect(labelled(tr.limit), findsOneWidget);
    expect(
      find.ancestor(
        of: find.text(tr.current),
        matching: find.byWidgetPredicate((w) => w is Semantics && (w.properties.header ?? false)),
      ),
      findsOneWidget,
    );
  });
}
