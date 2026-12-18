/// The writes of the index editor's page (`mod.js` `act` and `undo`): each sent once, told as the web page's toast
/// 「{action}：{n} 帖」 with an undo for 9 seconds, then the tab and its counts read again.
///
/// - A long press selects; the bar at the bottom tells how many, selects the page, and acts on the selection: the
///   best candidate only for the rows that have one and no subject yet, exclude, or restore on the excluded tab.
/// - The undo tells how many items came back, and the web page's note for those left as they were.
/// - A swipe excludes a row, or restores it on the excluded tab.
/// - `busy`: try later, nothing reloaded or resent. A write without an answer: the outcome is unknown, nothing resent,
///   and the tab is read again so the member sees what is there.
library;

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:talker_flutter/talker_flutter.dart';
import 'package:tsdm_client/features/bgmindex/repository/bgmindex_repository.dart';
import 'package:tsdm_client/features/bgmindex/widgets/bgmindex_shared.dart';
import 'package:tsdm_client/i18n/strings.g.dart';
import 'package:tsdm_client/instance.dart';
import 'package:tsdm_client/widgets/failure_view.dart';

import 'bgmindex_edit_fakes.dart';

void main() {
  setUpAll(() async {
    talker = TalkerFlutter.init(settings: TalkerSettings(enabled: false));
    await LocaleSettings.setLocale(AppLocale.zhCn);
  });
  setUp(BgmIndexRepository.resetMemory);
  tearDown(() => snackbarKey.currentState?.clearSnackBars());

  testWidgets('a batch exclude, its toast and its undo', (tester) async {
    final forum = BgmEditForum();
    await pumpBgmEdit(tester, forum);
    final t = bgmTr.bgmIndex;
    final tr = t.edit;
    expect(find.byKey(const ValueKey('bgm-edit-selected')), findsNothing);

    await tester.longPress(find.text('[示例字幕组] 示例作品 1002'));
    await tester.pumpAndSettle();
    expect(find.text(tr.selected(n: 1)), findsOneWidget);
    expect(find.byKey(const ValueKey('bgm-edit-check-1002')), findsOneWidget);
    // 1002 has no best candidate.
    expect(find.byKey(const ValueKey('bgm-edit-batch-best')), findsNothing);

    await tester.tap(find.byTooltip(tr.selectAll));
    await tester.pumpAndSettle();
    expect(find.text(tr.selected(n: 3)), findsOneWidget);

    final lists = forum.bodiesOf('list').length;
    await tester.tap(find.byKey(const ValueKey('bgm-edit-batch-exclude')));
    await tester.pumpAndSettle();
    expect(forum.bodiesOf('exclude').single['tids'], '1001,1002,1003');
    expect(bgmSnackText(tester), tr.done(action: t.actions.exclude, n: 3));
    final bar = tester.widget<SnackBar>(find.byType(SnackBar));
    expect(bar.duration, bgmIndexUndoShown);
    // The tab and its counts read again; the selection is over.
    expect(forum.bodiesOf('list'), hasLength(lists + 1));
    expect(find.byKey(const ValueKey('bgm-edit-selected')), findsNothing);

    await tester.tap(find.text(t.actions.undo));
    await tester.pumpAndSettle();
    expect(forum.bodiesOf('undo').single['batch'], '7');
    expect(bgmSnackText(tester), tr.undone(n: 3));
    expect(forum.bodiesOf('list'), hasLength(lists + 2));
    expect(forum.bodiesOf('exclude'), hasLength(1));
  });

  testWidgets('a narrow phone: the selection bar fits', (tester) async {
    final forum = BgmEditForum()
      ..answer = (op, body) => op == 'list'
          ? (status: 200, data: bgmList([bgmRow(1001, best: bgmItem(5001, score: 0.9))]))
          : BgmEditForum.defaultAnswer(op, body);
    await pumpBgmEdit(tester, forum, size: const Size(320, 640));
    await tester.longPress(find.text('[示例字幕组] 示例作品 1001'));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('bgm-edit-batch-best')), findsOneWidget);
    expect(find.byKey(const ValueKey('bgm-edit-batch-exclude')), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets("the undo tells the items it left, in the web page's words", (tester) async {
    final forum = BgmEditForum()
      ..answer = (op, body) =>
          op == 'undo' ? (status: 200, data: {'n': 1, 'skip': 2}) : BgmEditForum.defaultAnswer(op, body);
    await pumpBgmEdit(tester, forum);
    await tester.tap(find.byKey(const ValueKey('bgm-edit-exclude-1001')));
    await tester.pumpAndSettle();
    await tester.tap(find.text(bgmTr.bgmIndex.actions.undo));
    await tester.pumpAndSettle();
    expect(bgmSnackText(tester), bgmTr.bgmIndex.edit.undoneSkipped(n: 1, skipped: 2));
  });

  testWidgets('the best candidate only for the rows that have one and no subject', (tester) async {
    final forum = BgmEditForum()
      ..answer = (op, body) => op == 'list'
          ? (
              status: 200,
              data: bgmList([
                bgmRow(1001, best: bgmItem(5001, score: 0.9)),
                bgmRow(1002, best: bgmItem(5002, score: 0.9), links: [bgmItem(5003)]),
                bgmRow(1003),
              ]),
            )
          : BgmEditForum.defaultAnswer(op, body);
    await pumpBgmEdit(tester, forum);
    await tester.longPress(find.text('[示例字幕组] 示例作品 1001'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip(bgmTr.bgmIndex.edit.selectAll));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('bgm-edit-batch-best')));
    await tester.pumpAndSettle();
    expect(forum.bodiesOf('best').single['tids'], '1001');
    expect(bgmSnackText(tester), bgmTr.bgmIndex.edit.done(action: bgmTr.bgmIndex.actions.best, n: 1));
  });

  testWidgets('the excluded tab offers assign and restore, no best candidate', (tester) async {
    // `mod.js` offers the best candidate on a selection of the unmatched and queued tabs only: an excluded thread
    // with a candidate and no subject is restored first, not matched from there.
    final forum = BgmEditForum()
      ..answer = (op, body) => op == 'list'
          ? (status: 200, data: bgmList([bgmRow(1001, best: bgmItem(5001, score: 0.9))]))
          : BgmEditForum.defaultAnswer(op, body);
    await pumpBgmEdit(tester, forum, tab: 'excluded');
    await tester.longPress(find.text('[示例字幕组] 示例作品 1001'));
    await tester.pumpAndSettle();
    expect(find.text(bgmTr.bgmIndex.edit.selected(n: 1)), findsOneWidget);
    expect(find.byKey(const ValueKey('bgm-edit-batch-assign')), findsOneWidget);
    expect(find.byKey(const ValueKey('bgm-edit-batch-requeue')), findsOneWidget);
    expect(find.byKey(const ValueKey('bgm-edit-batch-best')), findsNothing);
    expect(find.byKey(const ValueKey('bgm-edit-batch-exclude')), findsNothing);
  });

  testWidgets('a tap while selecting selects; the last one ends selecting', (tester) async {
    final forum = BgmEditForum();
    await pumpBgmEdit(tester, forum);
    await tester.longPress(find.text('[示例字幕组] 示例作品 1001'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('[示例字幕组] 示例作品 1003'));
    await tester.pumpAndSettle();
    expect(find.text(bgmTr.bgmIndex.edit.selected(n: 2)), findsOneWidget);
    // Selecting opens no thread and sends nothing.
    expect(forum.ops, ['list']);
    await tester.tap(find.byKey(const ValueKey('bgm-edit-check-1001')));
    await tester.tap(find.byKey(const ValueKey('bgm-edit-check-1003')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('bgm-edit-selected')), findsNothing);
    expect(find.byKey(const ValueKey('bgm-edit-exclude-1001')), findsOneWidget);
  });

  testWidgets('a swipe excludes; on the excluded tab it restores', (tester) async {
    final forum = BgmEditForum();
    await pumpBgmEdit(tester, forum);
    await tester.drag(find.byKey(const ValueKey('bgm-edit-row-1002')), const Offset(-600, 0));
    await tester.pumpAndSettle();
    expect(forum.bodiesOf('exclude').single['tids'], '1002');
    expect(bgmSnackText(tester), bgmTr.bgmIndex.edit.done(action: bgmTr.bgmIndex.actions.exclude, n: 1));
    // The row stays in place until the list read again leaves it out.
    expect(find.byKey(const ValueKey('bgm-edit-row-1002')), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('bgm-edit-tab-excluded')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('bgm-edit-requeue-1001')), findsOneWidget);
    await tester.drag(find.byKey(const ValueKey('bgm-edit-row-1001')), const Offset(600, 0));
    await tester.pumpAndSettle();
    expect(forum.bodiesOf('requeue').single['tids'], '1001');
    expect(forum.bodiesOf('exclude'), hasLength(1));
  });

  testWidgets('confirm on the doubt tab', (tester) async {
    final forum = BgmEditForum();
    await pumpBgmEdit(tester, forum, tab: 'doubt');
    await tester.tap(find.byKey(const ValueKey('bgm-edit-confirm-1001')));
    await tester.pumpAndSettle();
    expect(forum.bodiesOf('confirm').single['tids'], '1001');
    expect(bgmSnackText(tester), bgmTr.bgmIndex.edit.done(action: bgmTr.bgmIndex.actions.confirm, n: 1));
  });

  testWidgets('busy: try later; nothing resent or reloaded', (tester) async {
    final forum = BgmEditForum()
      ..answer = (op, body) =>
          op == 'exclude' ? (status: 200, data: {'error': 'busy'}) : BgmEditForum.defaultAnswer(op, body);
    await pumpBgmEdit(tester, forum);
    await tester.tap(find.byKey(const ValueKey('bgm-edit-exclude-1001')));
    await tester.pumpAndSettle();
    expect(bgmSnackText(tester), bgmTr.bgmIndex.errors.busy);
    expect(forum.ops, ['list', 'exclude']);
  });

  testWidgets('a write without an answer: unknown, not resent, the tab read again', (tester) async {
    final forum = BgmEditForum()..answer = (op, body) => op == 'exclude' ? null : BgmEditForum.defaultAnswer(op, body);
    await pumpBgmEdit(tester, forum);
    await tester.tap(find.byKey(const ValueKey('bgm-edit-exclude-1001')));
    await tester.pumpAndSettle();
    expect(bgmSnackText(tester), bgmTr.bgmIndex.errors.unknownOutcome);
    expect(forum.ops, ['list', 'exclude', 'list']);
  });

  testWidgets('a write answered after the account changed: told, nothing read again', (tester) async {
    // The request went out for the account before: its outcome is unknown, and the page (built afresh for the new
    // account once the app tells it) does not read the tab with the old account's page, nor shows a failure.
    final answer = Completer<void>();
    final forum = BgmEditForum(hold: (op) => op == 'exclude' ? answer.future : null);
    await pumpBgmEdit(tester, forum);
    await tester.tap(find.byKey(const ValueKey('bgm-edit-exclude-1001')));
    await tester.pump();
    forum.uid = 1001;
    answer.complete();
    await tester.pumpAndSettle();
    expect(bgmSnackText(tester), bgmTr.bgmIndex.errors.unknownOutcome);
    expect(forum.ops, ['list', 'exclude']);
    expect(find.byType(FailureView), findsNothing);
    expect(find.byKey(const ValueKey('bgm-edit-row-1001')), findsOneWidget);
  });

  testWidgets('a refusal with Bangumi limited tells both', (tester) async {
    final forum = BgmEditForum()
      ..answer = (op, body) => op == 'best'
          ? (status: 200, data: {'error': 'bad_subject', 'limited': 1})
          : BgmEditForum.defaultAnswer(op, body);
    await pumpBgmEdit(tester, forum);
    await tester.longPress(find.text('[示例字幕组] 示例作品 1001'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('bgm-edit-batch-best')));
    await tester.pumpAndSettle();
    final e = bgmTr.bgmIndex.errors;
    expect(bgmSnackText(tester), bgmTr.general.withNote(text: e.badSubject, note: e.limited));
    expect(forum.ops, ['list', 'best']);
  });

  testWidgets('a reload that drops every selected row ends selecting', (tester) async {
    var gone = false;
    final forum = BgmEditForum()
      ..answer = (op, body) =>
          op == 'list' && gone ? (status: 200, data: bgmList([bgmRow(1009)])) : BgmEditForum.defaultAnswer(op, body);
    await pumpBgmEdit(tester, forum);
    await tester.longPress(find.text('[示例字幕组] 示例作品 1001'));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('bgm-edit-selection-bar')), findsOneWidget);

    gone = true;
    await tester.tap(find.byKey(const ValueKey('bgm-edit-refresh')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('bgm-edit-selection-bar')), findsNothing);
    expect(find.byKey(const ValueKey('bgm-edit-check-1009')), findsNothing);
    expect(find.byKey(const ValueKey('bgm-edit-exclude-1009')), findsOneWidget);
  });

  testWidgets("a refused write says the write failed, in the web page's words, not that loading did", (tester) async {
    final t = bgmTr.bgmIndex;
    for (final (answer, text) in [
      ((status: 500, data: <String, Object?>{'error': 'x'}), t.edit.writeFailed),
      ((status: 200, data: <String, Object?>{'error': 'bad_op'}), t.edit.writeFailed),
      ((status: 403, data: <String, Object?>{'error': 'no_permission'}), t.edit.writeNoPermission),
    ]) {
      final forum = BgmEditForum()
        ..answer = (op, body) => op == 'exclude' ? answer : BgmEditForum.defaultAnswer(op, body);
      await pumpBgmEdit(tester, forum);
      await tester.tap(find.byKey(const ValueKey('bgm-edit-exclude-1001')));
      await tester.pumpAndSettle();
      expect(bgmSnackText(tester), text, reason: '$answer');
      expect(bgmSnackText(tester), isNot(t.errors.failed));
      expect(bgmSnackText(tester), isNot(t.errors.noPermission));
      snackbarKey.currentState?.clearSnackBars();
      await tester.pumpAndSettle();
    }
  });
}
