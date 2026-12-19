/// The two ways the editor's list opens the assign page of the music index beside one thread (`mod.js` `D.open`,
/// `D.next`):
///
/// - Several threads at once (`tids` with `q`): no thread is read; the page says how many threads; the search starts
///   with `q` in Bangumi, at once; there are no candidates and no rematch; a save, an exclude or a hand-typed release
///   is one `op` with every thread, and the same-name step is not offered (the plugin answers none).
/// - From a row (`next`): after a save or an exclude, and on 跳过, the page goes on with the next thread of the list
///   (read afresh, nothing picked, the search box empty) and closes after the last one, with `true` when anything
///   was written and with nothing when every thread was skipped.
library;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:talker_flutter/talker_flutter.dart';
import 'package:tsdm_client/features/bgmmusic/repository/bgmmusic_mod_repository.dart';
import 'package:tsdm_client/instance.dart';

import 'fixtures/bgmmusic_pages.dart';
import 'fixtures/bgmmusic_s_assign.dart';

void main() {
  setUpAll(() async {
    talker = TalkerFlutter.init(settings: TalkerSettings(enabled: false));
    await musicLoadLocales();
  });
  setUp(BgmMusicModRepository.resetMemory);
  tearDown(() => snackbarKey.currentState?.clearSnackBars());

  group('several threads', () {
    testWidgets('no thread read; the search starts with q; no candidates, no rematch', (tester) async {
      final editor = AssignEditor();
      await AssignApp(editor).open(tester, tids: [2002, 2003, 2004], query: 'Sample Album Bob');
      final tr = assignT.bgmMusic.assign;
      expect(editor.gets, hasLength(1));
      expect(editor.ops, ['search']);
      expect(editor.bodiesOf('search').single, {'src': 'bgm', 'kw': 'Sample Album Bob', 'limit': '25'});
      expect(find.text('批量指定 · 3 帖'), findsOneWidget);
      expect(tester.widget<Text>(assignKey('batch')).data, tr.batchBody(n: 3));
      expect(assignKey('thread'), findsNothing);
      expect(assignKey('open-thread'), findsNothing);
      expect(assignKey('tab-candidates'), findsNothing);
      expect(tester.widget<ChoiceChip>(assignKey('tab-search')).selected, isTrue);
      expect(tester.widget<TextField>(assignKey('query')).controller!.text, 'Sample Album Bob');
      expect(assignKey('item-s7002'), findsOneWidget);
      expect(tester.widget<Text>(assignKey('none-picked')).data, tr.nonePickedBatch);
      expect(assignKey('skip'), findsNothing);

      await tester.tap(assignKey('menu'));
      await tester.pumpAndSettle();
      expect(assignKey('rematch'), findsNothing);
      expect(find.descendant(of: assignKey('exclude'), matching: find.text('排除这 3 帖')), findsOneWidget);
    });

    testWidgets('without q: the search waits for words', (tester) async {
      final editor = AssignEditor();
      await AssignApp(editor).open(tester, tids: [2002, 2003]);
      expect(editor.posts, isEmpty);
      expect(find.descendant(of: assignKey('empty'), matching: find.text('输入歌名或艺术家搜索')), findsOneWidget);
    });

    testWidgets('a save is one assign with every thread; each pick gains them all', (tester) async {
      final editor = AssignEditor();
      final page = AssignApp(editor);
      await page.open(tester, tids: [2002, 2003, 2004], query: 'Sample');
      await assignPick(tester, 's7002');
      expect(find.descendant(of: assignKey('preview-s7002'), matching: find.text('+3')), findsOneWidget);
      await tester.tap(assignKey('save'));
      await tester.pumpAndSettle();
      expect(editor.bodiesOf('assign').single, {'tids': '2002,2003,2004', 'sids': '7002', 'urls': ''});
      expect(assignSnackText(tester), '已指定 3 帖');
      expect(page.results, [true]);
      expect(editor.bodiesOf('thread'), isEmpty);
    });

    testWidgets('an exclude is one op with every thread', (tester) async {
      final editor = AssignEditor();
      final page = AssignApp(editor);
      await page.open(tester, tids: [2002, 2003, 2004], query: 'Sample');
      await tester.tap(assignKey('menu'));
      await tester.pumpAndSettle();
      await tester.tap(assignKey('exclude'));
      await tester.pumpAndSettle();
      expect(editor.bodiesOf('exclude').single, {'tids': '2002,2003,2004'});
      expect(assignSnackText(tester), '已排除 3 帖');
      expect(page.results, [true]);
    });

    testWidgets('a hand-typed release starts empty and is linked to every thread', (tester) async {
      final editor = AssignEditor();
      final page = AssignApp(editor);
      await page.open(tester, tids: [2002, 2003], query: 'Sample');
      await assignTab(tester, 'manual');
      expect(find.descendant(of: manualKey('save'), matching: find.text('保存并指定给这些帖子')), findsOneWidget);
      expect(tester.widget<TextField>(manualKey('name')).controller!.text, isEmpty);
      await tester.enterText(manualKey('name'), 'Typed Album');
      await tester.ensureVisible(manualKey('save'));
      await tester.tap(manualKey('save'));
      await tester.pumpAndSettle();
      final sent = editor.bodiesOf('manual').single;
      expect(sent['tids'], '2002,2003');
      expect(sent['m[name]'], 'Typed Album');
      expect(sent['m[media]'], '');
      expect(assignSnackText(tester), '已录入并指定 2 帖');
      expect(page.results, [true]);
    });

    testWidgets('no editor: told, with a retry', (tester) async {
      final editor = AssignEditor()..page = null;
      await AssignApp(editor).open(tester, tids: [2002, 2003], query: 'Sample');
      expect(find.text(assignT.bgmMusic.edit.noEditor), findsOneWidget);
      expect(editor.posts, isEmpty);
      editor.page = AssignEditor().page;
      await tester.tap(find.text(assignT.general.retry));
      await tester.pumpAndSettle();
      expect(editor.ops, ['search']);
      expect(assignKey('item-s7001'), findsOneWidget);
    });
  });

  group('from a row of the list', () {
    /// Every thread answers the sample with its own number in the title.
    AssignEditor numbered() => AssignEditor(
      answer: (op, body) {
        if (op != 'thread') return null;
        final thread = assignSample('mod_thread.json');
        (thread['preview'] as Map)['subject'] = 'Thread ${body['tids']}';
        return assignJson(thread);
      },
    );

    testWidgets('after a save: the next thread, read afresh, nothing picked; closes after the last', (
      tester,
    ) async {
      final editor = numbered();
      final page = AssignApp(editor);
      await page.open(tester, next: [2003, 2004]);
      expect(find.text('Thread 2002'), findsOneWidget);
      expect(assignKey('skip'), findsOneWidget);
      await assignPick(tester, 's7001');
      await assignTab(tester, 'search');
      await assignSearch(tester, 'something typed');
      await tester.tap(assignKey('save'));
      await tester.pumpAndSettle();

      expect(editor.bodiesOf('assign').single['tids'], '2002');
      expect(find.text('Thread 2003'), findsOneWidget);
      expect(page.results, isEmpty);
      // The page for the form hash and the sources is not asked again.
      expect(editor.gets, hasLength(1));
      // Nothing of the thread before: no pick, the candidates again, the search box as the new thread reads.
      expect(find.byType(InputChip), findsNothing);
      expect(assignEnabled(tester, assignKey('save')), isFalse);
      expect(tester.widget<ChoiceChip>(assignKey('tab-candidates')).selected, isTrue);
      await assignTab(tester, 'search');
      expect(editor.bodiesOf('search').last['kw'], 'Sample Single Alice');

      await assignPick(tester, 's7002');
      await tester.tap(assignKey('save'));
      await tester.pumpAndSettle();
      expect(editor.bodiesOf('assign').last, {'tids': '2003', 'sids': '7002', 'urls': ''});
      expect(find.text('Thread 2004'), findsOneWidget);

      // The last one: a save closes the page.
      await assignPick(tester, 's7001');
      await tester.tap(assignKey('save'));
      await tester.pumpAndSettle();
      expect(editor.bodiesOf('assign').last['tids'], '2004');
      expect(editor.bodiesOf('thread').map((b) => b['tids']), ['2002', '2003', '2004']);
      expect(page.results, [true]);
    });

    testWidgets('an undo of the thread before leaves the thread shown as it is', (tester) async {
      final editor = numbered();
      await AssignApp(editor).open(tester, next: [2003]);
      await assignPick(tester, 's7001');
      await tester.tap(assignKey('save'));
      await tester.pumpAndSettle();
      expect(find.text('Thread 2003'), findsOneWidget);
      await assignPick(tester, 's7009');
      await assignTab(tester, 'search');
      await tester.tap(find.text(assignT.bgmMusic.actions.undo));
      await tester.pumpAndSettle();
      expect(editor.bodiesOf('undo').single, {'batch': '51'});
      // Thread 2003 is not read again: what was picked for it and the tab shown stay.
      expect(editor.ops.last, 'undo');
      expect(assignKey('picked-s7009'), findsOneWidget);
      expect(tester.widget<ChoiceChip>(assignKey('tab-search')).selected, isTrue);
    });

    testWidgets('after an exclude: the next thread', (tester) async {
      final editor = numbered();
      final page = AssignApp(editor);
      await page.open(tester, next: [2003]);
      await tester.tap(assignKey('menu'));
      await tester.pumpAndSettle();
      await tester.tap(assignKey('exclude'));
      await tester.pumpAndSettle();
      expect(editor.bodiesOf('exclude').single, {'tids': '2002'});
      expect(find.text('Thread 2003'), findsOneWidget);
      expect(page.results, isEmpty);
      // Leaving now tells the list something was written.
      await tester.pageBack();
      await tester.pumpAndSettle();
      expect(page.results, [true]);
    });

    testWidgets('skip: the next thread, nothing written; every thread skipped closes with nothing', (tester) async {
      final editor = numbered();
      final page = AssignApp(editor);
      await page.open(tester, next: [2003]);
      await assignPick(tester, 's7001');
      await tester.tap(assignKey('skip'));
      await tester.pumpAndSettle();
      expect(find.text('Thread 2003'), findsOneWidget);
      expect(find.byType(InputChip), findsNothing);
      // Still offered on the last one: it closes the page.
      await tester.tap(assignKey('skip'));
      await tester.pumpAndSettle();
      expect(editor.ops, ['thread', 'thread']);
      expect(page.results, [null]);
    });

    testWidgets('a hand-typed release goes on too, with a form of the next thread', (tester) async {
      final editor = numbered();
      final page = AssignApp(editor);
      await page.open(tester, next: [2003]);
      await assignTab(tester, 'manual');
      await tester.enterText(manualKey('label'), 'Typed for 2002');
      await tester.ensureVisible(manualKey('save'));
      await tester.tap(manualKey('save'));
      await tester.pumpAndSettle();
      expect(editor.bodiesOf('manual').single['tids'], '2002');
      expect(find.text('Thread 2003'), findsOneWidget);
      await assignTab(tester, 'manual');
      expect(tester.widget<TextField>(manualKey('label')).controller!.text, isEmpty);
      expect(assignEnabled(tester, manualKey('save')), isTrue);
      expect(page.results, isEmpty);
    });
  });
}
