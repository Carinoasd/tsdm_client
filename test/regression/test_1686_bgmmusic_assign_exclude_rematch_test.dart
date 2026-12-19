/// The menu of the assign page of the music index's editor: 排除此帖 and 重新匹配 (`mod.js` `D.footer`, `rowAct`).
///
/// - Exclude is `op=exclude` with the thread (never an assign with nothing, which this plugin refuses); told as
///   「已排除 n 帖」 with an undo; the page closes with `true`.
/// - Rematch is `op=rematch` with the thread; told as found or not found by the answer's `sids`, with the limited
///   note when the plugin says so, and an undo; the thread is read again and the page stays.
/// - A refusal is told and changes nothing; no answer is an unknown outcome: the thread is read again, nothing is
///   sent twice.
library;

import 'package:flutter_test/flutter_test.dart';
import 'package:talker_flutter/talker_flutter.dart';
import 'package:tsdm_client/features/bgmmusic/repository/bgmmusic_mod_repository.dart';
import 'package:tsdm_client/instance.dart';

import 'fixtures/bgmmusic_mod_editor.dart';
import 'fixtures/bgmmusic_pages.dart';
import 'fixtures/bgmmusic_s_assign.dart';

Future<void> _menu(WidgetTester tester, String item) async {
  await tester.tap(assignKey('menu'));
  await tester.pumpAndSettle();
  await tester.tap(assignKey(item));
  await tester.pumpAndSettle();
}

void main() {
  setUpAll(() async {
    talker = TalkerFlutter.init(settings: TalkerSettings(enabled: false));
    await musicLoadLocales();
  });
  setUp(BgmMusicModRepository.resetMemory);
  tearDown(() => snackbarKey.currentState?.clearSnackBars());

  testWidgets('the menu names both', (tester) async {
    await AssignApp(AssignEditor()).open(tester);
    await tester.tap(assignKey('menu'));
    await tester.pumpAndSettle();
    expect(find.descendant(of: assignKey('rematch'), matching: find.text('重新匹配')), findsOneWidget);
    expect(find.descendant(of: assignKey('exclude'), matching: find.text('排除此帖')), findsOneWidget);
  });

  testWidgets('exclude: its own op, told with an undo, closes with true', (tester) async {
    final editor = AssignEditor();
    final page = AssignApp(editor);
    await page.open(tester);
    // What is picked does not matter to an exclude.
    await assignPick(tester, 's7001');
    await _menu(tester, 'exclude');
    expect(editor.ops, ['thread', 'exclude']);
    expect(editor.bodiesOf('exclude').single, {'tids': '2002'});
    expect(editor.bodiesOf('assign'), isEmpty);
    expect(assignSnackText(tester), '已排除 1 帖');
    expect(page.results, [true]);
    await tester.tap(find.text(assignT.bgmMusic.actions.undo));
    await tester.pumpAndSettle();
    expect(editor.bodiesOf('undo').single, {'batch': '55'});
  });

  testWidgets('exclude refused: told, the page stays and closes with nothing', (tester) async {
    final editor = AssignEditor(
      answer: (op, _) => op == 'exclude' ? (status: 403, data: bgmMusicSample('mod_err_no_thread.json')) : null,
    );
    final page = AssignApp(editor);
    await page.open(tester);
    await _menu(tester, 'exclude');
    expect(assignSnackText(tester), '帖子不在你可编辑的版块');
    expect(assignKey('thread'), findsOneWidget);
    expect(editor.ops, ['thread', 'exclude']);
    await tester.pageBack();
    await tester.pumpAndSettle();
    expect(page.results, [null]);
  });

  testWidgets('exclude without an answer: unknown, the thread read again, not sent twice', (tester) async {
    final editor = AssignEditor(answer: (op, _) => op == 'exclude' ? AssignEditor.none : null);
    final page = AssignApp(editor);
    await page.open(tester);
    await _menu(tester, 'exclude');
    expect(assignSnackText(tester), assignT.bgmMusic.errors.unknownOutcome);
    expect(editor.ops, ['thread', 'exclude', 'thread']);
    await tester.pageBack();
    await tester.pumpAndSettle();
    expect(page.results, [true]);
  });

  testWidgets('rematch found something (limited): told with the note, the thread read again', (tester) async {
    final thread = assignSample('mod_thread.json');
    final editor = AssignEditor(answer: (op, _) => op == 'thread' ? assignJson(thread) : null);
    final page = AssignApp(editor);
    await page.open(tester);
    // What the matcher linked shows after the read.
    thread['links'] = [(thread['cands'] as List)[0]];
    await _menu(tester, 'rematch');
    expect(editor.ops, ['thread', 'rematch', 'thread']);
    expect(editor.bodiesOf('rematch').single, {'tids': '2002'});
    expect(assignSnackText(tester), '重新匹配：已找到（${assignT.bgmMusic.errors.limited}）');
    expect(assignKey('link-s7001'), findsOneWidget);
    expect(assignKey('picked-s7001'), findsOneWidget);
    // The page stays for the member to judge the match; it closes with a result.
    expect(page.results, isEmpty);
    await tester.tap(find.text(assignT.bgmMusic.actions.undo));
    await tester.pumpAndSettle();
    expect(editor.bodiesOf('undo').single, {'batch': '58'});
    // The undo changed the thread: read once more.
    expect(editor.ops.last, 'thread');
    await tester.pageBack();
    await tester.pumpAndSettle();
    expect(page.results, [true]);
  });

  testWidgets('rematch found nothing: said so, without a note', (tester) async {
    final editor = AssignEditor(
      answer: (op, _) => op == 'rematch' ? (status: 200, data: bgmMusicSample('mod_rematch_none.json')) : null,
    );
    await AssignApp(editor).open(tester);
    await _menu(tester, 'rematch');
    expect(assignSnackText(tester), '重新匹配：没有找到');
    expect(editor.ops, ['thread', 'rematch', 'thread']);
  });

  testWidgets('rematch refused (busy): told, nothing read again', (tester) async {
    final editor = AssignEditor(
      answer: (op, _) => op == 'rematch' ? (status: 200, data: bgmMusicSample('mod_err_busy.json')) : null,
    );
    final page = AssignApp(editor);
    await page.open(tester);
    await _menu(tester, 'rematch');
    expect(assignSnackText(tester), '其他人正在修改，请稍后再试');
    expect(editor.ops, ['thread', 'rematch']);
    await tester.pageBack();
    await tester.pumpAndSettle();
    expect(page.results, [null]);
  });
}
