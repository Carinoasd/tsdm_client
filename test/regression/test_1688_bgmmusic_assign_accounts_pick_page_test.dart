/// The assign page of the music index's editor and another account, and the pick page on its own:
///
/// - Another account logs in: the page starts over for it, the thread shown (also one reached through the list)
///   kept, the picks and what was typed gone; the editor's page is asked again for its form hash.
/// - A write cut short by the change says so: nothing sent when the change came first, an unknown outcome when the
///   request was already out.
/// - `BgmMusicPickPage` (what moving every thread of a release needs): no thread, the tabs 搜索 and 同作品 only, the
///   search started with the given source and keyword, the release left out listed but not to be picked, 同作品 of that
///   release while nothing picked has an id; it closes with the picks in order, or with nothing when cancelled, and
///   never writes.
library;

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:talker_flutter/talker_flutter.dart';
import 'package:tsdm_client/features/bgmmusic/models/bgmmusic_mod.dart';
import 'package:tsdm_client/features/bgmmusic/repository/bgmmusic_mod_repository.dart';
import 'package:tsdm_client/features/bgmmusic/widgets/music_assign_pick_page.dart';
import 'package:tsdm_client/instance.dart';
import 'package:tsdm_client/shared/models/data_saver_mode.dart';

import 'fixtures/bgmmusic_pages.dart';
import 'fixtures/bgmmusic_s_assign.dart';

void main() {
  setUpAll(() async {
    talker = TalkerFlutter.init(settings: TalkerSettings(enabled: false));
    await musicLoadLocales();
  });
  setUp(BgmMusicModRepository.resetMemory);
  tearDown(() => snackbarKey.currentState?.clearSnackBars());

  group('another account', () {
    testWidgets('the page starts over: the thread kept, the picks and the typed words gone', (tester) async {
      final editor = AssignEditor();
      final page = AssignApp(editor);
      await page.open(tester);
      await assignPick(tester, 's7001');
      await assignTab(tester, 'search');
      await assignSearch(tester, 'typed by Alice');
      await assignTab(tester, 'manual');
      await tester.enterText(manualKey('label'), 'typed by Alice');
      expect(assignKey('picked-s7001'), findsOneWidget);

      await page.switchTo(tester, 1001);
      // Read again for the new account, form hash included.
      expect(editor.gets, hasLength(2));
      expect(editor.bodiesOf('thread'), [
        {'tids': '2002'},
        {'tids': '2002'},
      ]);
      expect(assignKey('thread'), findsOneWidget);
      expect(find.byType(InputChip), findsNothing);
      expect(tester.widget<ChoiceChip>(assignKey('tab-candidates')).selected, isTrue);
      await assignTab(tester, 'search');
      expect(tester.widget<TextField>(assignKey('query')).controller!.text, 'Sample Single Alice');
      await assignTab(tester, 'manual');
      expect(tester.widget<TextField>(manualKey('label')).controller!.text, isEmpty);

      // The new account's save is its own.
      await assignTab(tester, 'candidates');
      await assignPick(tester, 's7001');
      await tester.tap(assignKey('save'));
      await tester.pumpAndSettle();
      expect(editor.bodiesOf('assign').single['tids'], '2002');
      expect(page.results, [true]);
    });

    testWidgets('a thread reached through the list is the one kept, with the rows still to come', (tester) async {
      final editor = AssignEditor();
      final page = AssignApp(editor);
      await page.open(tester, next: [2003, 2004]);
      await tester.tap(assignKey('skip'));
      await tester.pumpAndSettle();
      await page.switchTo(tester, 1001);
      expect(editor.bodiesOf('thread').last, {'tids': '2003'});
      await tester.tap(assignKey('skip'));
      await tester.pumpAndSettle();
      expect(editor.bodiesOf('thread').last, {'tids': '2004'});
    });

    testWidgets('a save when the account changed unnoticed: nothing sent, said so', (tester) async {
      final editor = AssignEditor();
      final page = AssignApp(editor);
      await page.open(tester);
      await assignPick(tester, 's7001');
      // The repository finds out before the app tells the page.
      editor.uid = 1001;
      await tester.tap(assignKey('save'));
      await tester.pumpAndSettle();
      expect(editor.bodiesOf('assign'), isEmpty);
      expect(assignSnackText(tester), assignT.general.accountChangedRetry);
      expect(page.results, isEmpty);
    });

    testWidgets('the account changes while the save is out: the outcome is unknown, said so', (tester) async {
      final answer = Completer<void>();
      final editor = AssignEditor(hold: (op, _) => op == 'assign' ? answer.future : null);
      final page = AssignApp(editor);
      await page.open(tester);
      await assignPick(tester, 's7001');
      await tester.tap(assignKey('save'));
      await tester.pump();
      editor.uid = 1001;
      answer.complete();
      await tester.pumpAndSettle();
      expect(editor.bodiesOf('assign'), hasLength(1));
      expect(assignSnackText(tester), assignT.bgmMusic.errors.unknownOutcome);
      // No message of a save, no step, nothing sent again.
      expect(assignKey('same'), findsNothing);
      expect(editor.ops.where((op) => op == 'assign'), hasLength(1));
    });

    testWidgets('a hand-typed release cut short by the change: said so, never sent again by itself', (
      tester,
    ) async {
      final answer = Completer<void>();
      final editor = AssignEditor(hold: (op, _) => op == 'manual' ? answer.future : null);
      await AssignApp(editor).open(tester);
      await assignTab(tester, 'manual');
      await tester.ensureVisible(manualKey('save'));
      await tester.tap(manualKey('save'));
      await tester.pump();
      editor.uid = 1001;
      answer.complete();
      await tester.pumpAndSettle();
      expect(assignSnackText(tester), assignT.bgmMusic.errors.unknownOutcome);
      expect(editor.bodiesOf('manual'), hasLength(1));
      expect(assignEnabled(tester, manualKey('save')), isFalse);
      expect(manualKey('unknown'), findsOneWidget);
    });
  });

  group('the pick page on its own', () {
    const moved = BgmMusicItem(sid: 7001, name: 'Sample Single', cn: '示例单曲');

    Future<(AssignEditor, List<Object?>, MusicTestApp)> openPick(
      WidgetTester tester, {
      BgmMusicItem? leaveOut = moved,
      String source = 'local',
      String keyword = 'Sample Single',
    }) async {
      final editor = AssignEditor();
      final repo = editor.repo();
      final conf = (await tester.runAsync(repo.editorConf))!;
      final results = <Object?>[];
      final app = MusicTestApp(MusicFakeForum(wall: musicEditorWall));
      await app.pump(
        tester,
        (_) => Builder(
          builder: (context) => Scaffold(
            body: TextButton(
              key: const ValueKey('opener'),
              onPressed: () async => results.add(
                await Navigator.of(context).push<Object?>(
                  MaterialPageRoute(
                    builder: (_) => BgmMusicPickPage(
                      repository: repo,
                      conf: conf,
                      source: source,
                      keyword: keyword,
                      leaveOut: leaveOut,
                      threads: 4,
                      title: 'Move the threads',
                      confirmLabel: (n) => 'Move to $n',
                      noneText: 'Pick where to move them',
                      header: const Text('from: Sample Single'),
                      dataSaver: DataSaverMode.always,
                    ),
                  ),
                ),
              ),
              child: const Text('open'),
            ),
          ),
        ),
      );
      await tester.tap(find.byKey(const ValueKey('opener')));
      await tester.pumpAndSettle();
      return (editor, results, app);
    }

    testWidgets('no thread; the search started with the source and keyword given; two tabs', (tester) async {
      final (editor, results, _) = await openPick(tester);
      // The configuration came with the page: one GET (the opener's), and only the search asked.
      expect(editor.gets, hasLength(1));
      expect(editor.ops, ['search']);
      expect(editor.bodiesOf('search').single, {'src': 'local', 'kw': 'Sample Single', 'limit': '25'});
      expect(find.text('Move the threads'), findsOneWidget);
      expect(find.text('from: Sample Single'), findsOneWidget);
      expect(find.text('Pick where to move them'), findsOneWidget);
      expect(assignKey('tab-search'), findsOneWidget);
      expect(assignKey('tab-related'), findsOneWidget);
      expect(assignKey('tab-candidates'), findsNothing);
      expect(assignKey('tab-manual'), findsNothing);
      expect(tester.widget<DropdownButton<String>>(assignKey('source')).value, 'local');
      expect(tester.widget<Text>(assignKey('hint')).data, '本站已经收录的发行，按名称、别名、艺术家查');
      // Nothing to confirm yet.
      expect(assignEnabled(tester, find.byKey(const ValueKey('bgmmusic-pick-done'))), isFalse);
      expect(results, isEmpty);
    });

    testWidgets('the release left out is listed but cannot be picked', (tester) async {
      await openPick(tester);
      expect(
        find.descendant(of: assignKey('item-s7001'), matching: find.text(assignT.bgmMusic.assign.leftOut)),
        findsOneWidget,
      );
      expect(tester.widget<Checkbox>(assignKey('check-s7001')).onChanged, isNull);
      await tester.tap(assignKey('item-s7001'), warnIfMissed: false);
      await tester.pumpAndSettle();
      expect(find.byType(InputChip), findsNothing);
      expect(tester.widget<Checkbox>(assignKey('check-s3000000001')).onChanged, isNotNull);
    });

    testWidgets('the same work: of the release left out, until a pick has an id', (tester) async {
      final (editor, _, _) = await openPick(tester);
      await assignTab(tester, 'related');
      expect(editor.bodiesOf('related').single, {'sid': '7001'});
      expect(assignKey('item-s7004'), findsOneWidget);
      await assignTab(tester, 'search');
      await assignPick(tester, 's3000000002');
      await assignTab(tester, 'related');
      expect(editor.bodiesOf('related').last, {'sid': '3000000002'});
    });

    testWidgets('without a release left out and nothing picked: pick one first', (tester) async {
      final (editor, _, _) = await openPick(tester, leaveOut: null, source: 'bgm', keyword: '');
      expect(editor.posts, isEmpty);
      await assignTab(tester, 'related');
      expect(assignKey('pick-first'), findsOneWidget);
      expect(editor.posts, isEmpty);
    });

    testWidgets('closes with the picks in the order picked, addresses among them; nothing is written', (
      tester,
    ) async {
      final (editor, results, _) = await openPick(tester);
      await assignPick(tester, 's3000000002');
      await assignSource(tester, 'mora');
      await assignPick(tester, 'uhttps://store.example.com/package/101');
      await assignSource(tester, 'local');
      await assignPick(tester, 's3000000001');
      expect(find.descendant(of: assignKey('preview-s3000000002'), matching: find.text('+4')), findsOneWidget);
      expect(find.text('Move to 3'), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('bgmmusic-pick-done')));
      await tester.pumpAndSettle();

      final picked = results.single! as List<BgmMusicItem>;
      expect(picked.map((e) => e.key), ['s3000000002', 'uhttps://store.example.com/package/101', 's3000000001']);
      final targets = bgmMusicTargets(picked);
      expect(targets.sids, [3000000002, 3000000001]);
      expect(targets.urls, ['https://store.example.com/package/101']);
      expect(editor.ops.toSet(), {'search'});
    });

    testWidgets('cancel and Back close with nothing', (tester) async {
      final (_, results, _) = await openPick(tester);
      await assignPick(tester, 's3000000002');
      await tester.tap(find.byKey(const ValueKey('bgmmusic-pick-cancel')));
      await tester.pumpAndSettle();
      expect(results, [null]);
      await tester.tap(find.byKey(const ValueKey('opener')));
      await tester.pumpAndSettle();
      // Opened again: nothing of the time before.
      expect(find.byType(InputChip), findsNothing);
      await tester.pageBack();
      await tester.pumpAndSettle();
      expect(results, [null, null]);
    });

    testWidgets('another account: the page closes with nothing', (tester) async {
      final (editor, results, app) = await openPick(tester);
      await assignPick(tester, 's3000000002');
      editor.uid = 1001;
      app.auth.switchTo(1001);
      await tester.pumpAndSettle();
      expect(find.byType(BgmMusicPickPage), findsNothing);
      expect(results, [null]);
    });

    testWidgets('texts of its own when none are given', (tester) async {
      final editor = AssignEditor();
      final repo = editor.repo();
      final conf = (await tester.runAsync(repo.editorConf))!;
      await MusicTestApp(MusicFakeForum(wall: musicEditorWall)).pump(
        tester,
        (_) => BgmMusicPickPage(repository: repo, conf: conf, dataSaver: DataSaverMode.always),
      );
      final tr = assignT.bgmMusic.assign;
      expect(find.text(tr.pickTitle), findsOneWidget);
      expect(find.text(tr.pickNone), findsOneWidget);
      expect(find.text(tr.pickDone(n: 0)), findsOneWidget);
      // Bangumi first, no keyword: nothing asked.
      expect(tester.widget<DropdownButton<String>>(assignKey('source')).value, 'bgm');
      expect(editor.posts, isEmpty);
    });
  });
}
