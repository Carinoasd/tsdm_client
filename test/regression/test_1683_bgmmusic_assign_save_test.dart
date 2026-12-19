/// Saving on the assign page of the music index's editor (`mod.js` `D.saveWith`, `D.saved`):
///
/// - `op=assign` with `tids` the thread, `sids` the picks that have an id and `urls` the picks known only by their
///   address (one a line), each in the order picked; never an assign with nothing: the save is off then, with a hint.
/// - Told as 「已指定 n 帖」 with an undo for nine seconds, plus the note when `partial`; the page closes with `true`.
/// - `bad_subject` is told, with the limited note when the plugin says so; `busy` too; the picks stay, the buttons
///   come back, the page stays open and closes with nothing.
/// - No answer, or one that is no JSON: the outcome is unknown; told, the thread read again, nothing sent again, and
///   the page closes with `true`. When that read fails too, what was shown stays, with a note and a retry.
/// - While the save is out every button that writes is off (save, skip, the menu, the hand-typed form's), Back keeps
///   the page, and a second press sends nothing.
library;

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:talker_flutter/talker_flutter.dart';
import 'package:tsdm_client/features/bgmindex/widgets/bgmindex_shared.dart' show bgmIndexUndoShown;
import 'package:tsdm_client/features/bgmmusic/repository/bgmmusic_mod_repository.dart';
import 'package:tsdm_client/features/bgmmusic/repository/bgmmusic_shared.dart';
import 'package:tsdm_client/features/keyboard/widgets/keyboard_shortcuts_host.dart';
import 'package:tsdm_client/instance.dart';

import 'fixtures/bgmmusic_mod_editor.dart';
import 'fixtures/bgmmusic_pages.dart';
import 'fixtures/bgmmusic_s_assign.dart';

const _store1 = 'https://store.example.com/package/101';
const _store2 = 'https://store.example.com/package/102?a=1,2';

void main() {
  setUpAll(() async {
    talker = TalkerFlutter.init(settings: TalkerSettings(enabled: false));
    await musicLoadLocales();
  });
  setUp(BgmMusicModRepository.resetMemory);
  // A real keyboard is in use: the page's keys work.
  setUp(() => KeyboardShortcutsHost.enabledOverride = true);
  tearDown(() {
    KeyboardShortcutsHost.enabledOverride = null;
    snackbarKey.currentState?.clearSnackBars();
  });

  Future<void> save(WidgetTester tester) async {
    await tester.tap(assignKey('save'));
    await tester.pumpAndSettle();
  }

  testWidgets('nothing picked: the save is off, with a hint; nothing is ever sent', (tester) async {
    final editor = AssignEditor();
    final page = AssignApp(editor);
    await page.open(tester);
    expect(assignEnabled(tester, assignKey('save')), isFalse);
    expect(tester.widget<Text>(assignKey('save-hint')).data, assignT.bgmMusic.assign.saveHint);
    await tester.tap(assignKey('save'), warnIfMissed: false);
    // Enter on the page saves only what is picked.
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    expect(editor.ops, ['thread']);
    await tester.pageBack();
    await tester.pumpAndSettle();
    expect(page.results, [null]);
  });

  testWidgets('ids only: sent in the order picked; told with an undo; closes with true', (tester) async {
    final editor = AssignEditor();
    final page = AssignApp(editor);
    await page.open(tester);
    final before = bgmMusicChanges.value;
    await assignPick(tester, 's3000000001');
    await assignPick(tester, 's7001');
    await save(tester);
    expect(editor.bodiesOf('assign').single, {'tids': '2002', 'sids': '3000000001,7001', 'urls': ''});
    expect(page.results, [true]);
    expect(assignKey('save'), findsNothing);
    expect(bgmMusicChanges.value, before + 1);

    expect(assignSnackText(tester), '已指定 1 帖');
    expect(tester.widget<SnackBar>(find.byType(SnackBar)).duration, bgmIndexUndoShown);
    await tester.tap(find.text(assignT.bgmMusic.actions.undo));
    await tester.pumpAndSettle();
    expect(editor.bodiesOf('undo').single, {'batch': '51'});
    expect(assignSnackText(tester), assignT.bgmMusic.writes.undone(n: 1));
  });

  testWidgets('addresses only: one a line, a comma inside an address kept', (tester) async {
    final editor = AssignEditor();
    final page = AssignApp(editor);
    await page.open(tester);
    await assignTab(tester, 'search');
    await assignSource(tester, 'mora');
    await assignPick(tester, 'u$_store2');
    await assignPick(tester, 'u$_store1');
    await save(tester);
    expect(editor.bodiesOf('assign').single, {'tids': '2002', 'sids': '', 'urls': '$_store2\n$_store1'});
    expect(page.results, [true]);
  });

  testWidgets('ids and addresses together; the partial note', (tester) async {
    final editor = AssignEditor(
      answer: (op, _) => op == 'assign'
          ? assignJson({
              'n': 1,
              'batch': 61,
              'sids': [7001],
              'same': <Object?>[],
              'partial': true,
            })
          : null,
    );
    final page = AssignApp(editor);
    await page.open(tester);
    await assignPick(tester, 's7001');
    await assignTab(tester, 'search');
    await assignSource(tester, 'mora');
    await assignPick(tester, 'u$_store1');
    await assignSource(tester, 'bgm');
    await assignPick(tester, 's7002');
    await save(tester);
    expect(editor.bodiesOf('assign').single, {'tids': '2002', 'sids': '7001,7002', 'urls': _store1});
    expect(assignSnackText(tester), '已指定 1 帖（部分发行没能读取）');
    expect(page.results, [true]);
  });

  testWidgets('Enter on the page saves the picks', (tester) async {
    final editor = AssignEditor();
    final page = AssignApp(editor);
    await page.open(tester);
    await assignPick(tester, 's7001');
    // No control has the focus: the page takes Enter.
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    expect(editor.bodiesOf('assign').single['sids'], '7001');
    expect(page.results, [true]);
  });

  for (final limited in [false, true]) {
    testWidgets('bad_subject ${limited ? 'with' : 'without'} limited: told, nothing changed', (tester) async {
      final editor = AssignEditor(
        answer: (op, _) => op == 'assign'
            ? (
                status: 200,
                data: bgmMusicSample(
                  limited ? 'mod_err_bad_subject_limited.json' : 'mod_err_bad_subject_unreadable.json',
                ),
              )
            : null,
      );
      final page = AssignApp(editor);
      await page.open(tester);
      final before = bgmMusicChanges.value;
      await assignPick(tester, 's7001');
      await save(tester);
      const text = '没有读到这个发行的资料';
      expect(assignSnackText(tester), limited ? '$text（${assignT.bgmMusic.errors.limited}）' : text);
      // The page stays as it was: the pick kept, the buttons back, no thread read again.
      expect(assignKey('picked-s7001'), findsOneWidget);
      expect(assignEnabled(tester, assignKey('save')), isTrue);
      expect(editor.ops, ['thread', 'assign']);
      expect(bgmMusicChanges.value, before);
      await tester.pageBack();
      await tester.pumpAndSettle();
      expect(page.results, [null]);
    });
  }

  testWidgets('busy: told; a second try by the member goes out', (tester) async {
    var busy = true;
    final editor = AssignEditor(
      answer: (op, _) => op == 'assign' && busy ? (status: 200, data: bgmMusicSample('mod_err_busy.json')) : null,
    );
    final page = AssignApp(editor);
    await page.open(tester);
    await assignPick(tester, 's7001');
    await save(tester);
    expect(assignSnackText(tester), '其他人正在修改，请稍后再试');
    expect(editor.bodiesOf('assign'), hasLength(1));
    expect(page.results, isEmpty);

    busy = false;
    await save(tester);
    expect(editor.bodiesOf('assign'), hasLength(2));
    expect(page.results, [true]);
  });

  for (final (name, answer) in <(String, BgmMusicHttp)>[
    ('no answer', AssignEditor.none),
    ('an answer that is no JSON', (status: 200, data: '<html>gateway</html>')),
  ]) {
    testWidgets('$name: outcome unknown, the thread read again, nothing sent twice', (tester) async {
      final thread = assignSample('mod_thread.json');
      final editor = AssignEditor(
        answer: (op, _) => switch (op) {
          'assign' => answer,
          'thread' => assignJson(thread),
          _ => null,
        },
      );
      final page = AssignApp(editor);
      await page.open(tester);
      await assignPick(tester, 's7001');
      // The plugin did carry it out: the thread reads as linked now.
      thread['links'] = [(thread['cands'] as List)[0]];
      thread['status'] = 2;
      await save(tester);
      expect(assignSnackText(tester), assignT.bgmMusic.errors.unknownOutcome);
      expect(editor.ops, ['thread', 'assign', 'thread']);
      // What the thread is linked to now shows: the member sees the save went through.
      expect(assignKey('link-s7001'), findsOneWidget);
      expect(assignKey('picked-s7001'), findsOneWidget);
      // The page stays open; it closes with a result, since something may have changed.
      expect(page.results, isEmpty);
      await tester.pageBack();
      await tester.pumpAndSettle();
      expect(page.results, [true]);
      expect(editor.bodiesOf('assign'), hasLength(1));
    });
  }

  testWidgets('unknown outcome and the read after it fails too: what was shown stays, with a note and a retry', (
    tester,
  ) async {
    var down = false;
    final editor = AssignEditor(
      answer: (op, _) => down && (op == 'assign' || op == 'thread') ? AssignEditor.none : null,
    );
    await AssignApp(editor).open(tester);
    await assignPick(tester, 's7001');
    down = true;
    await save(tester);
    expect(editor.ops, ['thread', 'assign', 'thread']);
    final tr = assignT.bgmMusic.assign;
    expect(assignKey('reload-failed'), findsOneWidget);
    expect(find.textContaining(tr.reloadFailed), findsOneWidget);
    // The thread and the pick as they were.
    expect(assignKey('thread'), findsOneWidget);
    expect(assignKey('picked-s7001'), findsOneWidget);

    down = false;
    await tester.tap(assignKey('reload-retry'));
    await tester.pumpAndSettle();
    expect(editor.ops, ['thread', 'assign', 'thread', 'thread']);
    expect(assignKey('reload-failed'), findsNothing);
    // Read again: the picks are what the thread is linked to (nothing, in this sample).
    expect(assignKey('picked-s7001'), findsNothing);
  });

  testWidgets('while the save is out: every button off, Back keeps the page, nothing sent twice', (tester) async {
    final answer = Completer<void>();
    final editor = AssignEditor(hold: (op, _) => op == 'assign' ? answer.future : null);
    final page = AssignApp(editor);
    await page.open(tester, next: [2003]);
    await assignPick(tester, 's7001');
    await tester.tap(assignKey('save'));
    await tester.pump();

    expect(assignEnabled(tester, assignKey('save')), isFalse);
    expect(find.text(assignT.bgmMusic.assign.saving), findsOneWidget);
    expect(assignEnabled(tester, assignKey('skip')), isFalse);
    expect((tester.widget(assignKey('menu')) as dynamic).enabled, isFalse);
    await tester.tap(assignKey('save'), warnIfMissed: false);
    await tester.tap(assignKey('skip'), warnIfMissed: false);
    await tester.tap(assignKey('menu'), warnIfMissed: false);
    await tester.pump(const Duration(milliseconds: 300));
    expect(assignKey('exclude'), findsNothing);
    // The hand-typed form cannot send either.
    await tester.tap(assignKey('tab-manual'));
    await tester.pump(const Duration(milliseconds: 300));
    expect(assignEnabled(tester, manualKey('save')), isFalse);

    await tester.pageBack();
    await tester.pump(const Duration(milliseconds: 500));
    // Not closed with null before the answer: the list under it would not read again.
    expect(page.results, isEmpty);
    expect(assignKey('save'), findsOneWidget);
    expect(editor.ops, ['thread', 'assign']);

    answer.complete();
    await tester.pumpAndSettle();
    expect(editor.bodiesOf('assign'), hasLength(1));
    // On to the next thread of the list, as after any save.
    expect(editor.bodiesOf('thread').last, {'tids': '2003'});
    expect(assignSnackText(tester), '已指定 1 帖');
  });
}
