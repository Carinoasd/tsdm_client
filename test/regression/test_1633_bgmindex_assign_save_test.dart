/// Saving an assignment (`mod.js` `D.saveWith`, `D.sameStep`): the thread linked to the works chosen, in order.
///
/// - `op=assign` with `tids` the thread and `sids` the works chosen; told as 「已指定 n 帖」 with an undo for 9
///   seconds, and the plugin's partial note when some works were not valid.
/// - The answer's `same` (other unmatched threads parsing to the same name) is offered in a dialog, all ticked: the
///   ticked ones are linked to the works the answer kept (`sids`), with an undo of their own; skipping sends nothing.
/// - The page closes with `true`, so the page that opened it reads its list again; an undo pressed later still goes
///   out and is told.
/// - Back while the save is on its way keeps the page until the answer, so it closes with `true` (not null).
/// - A second press of save while the first is on its way sends nothing (the button stays on to keep its focus).
library;

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:talker_flutter/talker_flutter.dart';
import 'package:tsdm_client/features/bgmindex/repository/bgmindex_repository.dart';
import 'package:tsdm_client/features/bgmindex/view/bgmindex_assign_page.dart';
import 'package:tsdm_client/features/bgmindex/widgets/bgmindex_shared.dart';
import 'package:tsdm_client/i18n/strings.g.dart';
import 'package:tsdm_client/instance.dart';

import 'bgmindex_assign_fakes.dart';

void main() {
  setUpAll(() async {
    talker = TalkerFlutter.init(settings: TalkerSettings(enabled: false));
    await LocaleSettings.setLocale(AppLocale.zhCn);
  });
  setUp(BgmIndexRepository.resetMemory);
  tearDown(() => snackbarKey.currentState?.clearSnackBars());

  testWidgets('save, the same threads linked too, and both undos', (tester) async {
    var assigns = 0;
    final forum = AssignForum(
      answer: (op, body) {
        if (op == 'search') {
          return (
            status: 200,
            data: {
              'items': [assignItem(5009, cn: '第九部作品')],
              'limited': false,
            },
          );
        }
        if (op != 'assign') return null;
        assigns++;
        return assigns == 1
            ? (
                status: 200,
                data: {
                  'n': 1,
                  'batch': 21,
                  // The plugin could not use 5009: it links the others only.
                  'sids': [5001, 5002],
                  'same': [
                    {'tid': 1002, 'subject': '[示例字幕组] 示例作品 02'},
                    {'tid': 1003, 'subject': '[示例字幕组] 示例作品 03'},
                  ],
                  'partial': true,
                },
              )
            : (
                status: 200,
                data: {
                  'n': 1,
                  'batch': 22,
                  'sids': [5001, 5002],
                  'same': <Object?>[],
                  'partial': false,
                },
              );
      },
    );
    final results = <Object?>[];
    await pumpAssignPage(tester, BgmIndexAssignPage(tid: 1001, repository: forum.repository), results: results);
    final t = assignTr;
    final tr = t.bgmIndex.assign;

    await tester.tap(find.byKey(const ValueKey('bgm-assign-check-5002')));
    await tester.pumpAndSettle();
    // A third work, from a search: the plugin will not take it.
    await tester.tap(
      find.descendant(of: find.byKey(const ValueKey('bgm-assign-sources')), matching: find.text(tr.sources.search)),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('bgm-assign-check-5009')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('bgm-assign-save')));
    await tester.pumpAndSettle();
    expect(
      forum.bodiesOf('assign').single,
      allOf(containsPair('tids', '1001'), containsPair('sids', '5001,5002,5009')),
    );

    // The same threads, all ticked; the dialog tells the save.
    final saved = t.general.withNote(text: tr.assigned(n: 1), note: tr.partial);
    expect(find.byKey(const ValueKey('bgm-assign-same')), findsOneWidget);
    expect(find.text(tr.sameTitle(n: 2)), findsOneWidget);
    expect(find.text(saved), findsOneWidget);
    expect(find.text('[示例字幕组] 示例作品 02'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('bgm-assign-same-1003')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('bgm-assign-same-apply')));
    await tester.pumpAndSettle();

    expect(forum.bodiesOf('assign'), hasLength(2));
    // The works the plugin took (`mod.js` `sameStep` with the answer's `sids`), not the ones chosen.
    expect(forum.bodiesOf('assign').last, allOf(containsPair('tids', '1002'), containsPair('sids', '5001,5002')));
    // Closed with a result.
    expect(results, [true]);
    expect(find.byKey(const ValueKey('bgm-assign-save')), findsNothing);

    // The save's toast with its undo, then the same threads' one.
    expect(assignSnackText(tester), saved);
    expect(tester.widget<SnackBar>(find.byType(SnackBar)).duration, bgmIndexUndoShown);
    await tester.tap(find.text(t.bgmIndex.actions.undo));
    await tester.pumpAndSettle();
    expect(forum.bodiesOf('undo').single['batch'], '21');
    expect(assignSnackText(tester), assignTr.bgmIndex.edit.undone(n: 1));
  });

  testWidgets('the follow-up toast has its own undo', (tester) async {
    var assigns = 0;
    final forum = AssignForum(
      answer: (op, body) {
        if (op != 'assign') return null;
        assigns++;
        return (
          status: 200,
          data: {
            'n': body['tids']!.split(',').length,
            'batch': 30 + assigns,
            'sids': [5001],
            'same': assigns == 1
                ? [
                    {'tid': 1002, 'subject': '[示例字幕组] 示例作品 02'},
                  ]
                : <Object?>[],
            'partial': false,
          },
        );
      },
    );
    await pumpAssignPage(tester, BgmIndexAssignPage(tid: 1001, repository: forum.repository));
    final tr = assignTr.bgmIndex.assign;
    await tester.tap(find.byKey(const ValueKey('bgm-assign-save')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('bgm-assign-same-apply')));
    await tester.pumpAndSettle();
    expect(forum.bodiesOf('assign').last, allOf(containsPair('tids', '1002'), containsPair('sids', '5001')));

    // The first toast goes; the second one shows with its own undo.
    snackbarKey.currentState!.hideCurrentSnackBar();
    await tester.pumpAndSettle();
    expect(assignSnackText(tester), tr.assigned(n: 1));
    await tester.tap(find.text(assignTr.bgmIndex.actions.undo));
    await tester.pumpAndSettle();
    expect(forum.bodiesOf('undo').single['batch'], '32');
  });

  testWidgets('skipping the same threads sends nothing more', (tester) async {
    final forum = AssignForum(
      answer: (op, body) => op == 'assign'
          ? (
              status: 200,
              data: {
                'n': 1,
                'batch': 7,
                'sids': [5001],
                'same': [1002],
                'partial': false,
              },
            )
          : null,
    );
    final results = <Object?>[];
    await pumpAssignPage(tester, BgmIndexAssignPage(tid: 1001, repository: forum.repository), results: results);
    await tester.tap(find.byKey(const ValueKey('bgm-assign-save')));
    await tester.pumpAndSettle();
    // A bare thread id is listed by its number.
    expect(find.text('#1002'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('bgm-assign-same-skip')));
    await tester.pumpAndSettle();
    expect(forum.bodiesOf('assign'), hasLength(1));
    expect(results, [true]);
    expect(assignSnackText(tester), assignTr.bgmIndex.assign.assigned(n: 1));
  });

  testWidgets('Back while the save is on its way: the page stays, then closes with true', (tester) async {
    final answer = Completer<void>();
    final forum = AssignForum(hold: (op) => op == 'assign' ? answer.future : null);
    final results = <Object?>[];
    await pumpAssignPage(tester, BgmIndexAssignPage(tid: 1001, repository: forum.repository), results: results);

    await tester.tap(find.byKey(const ValueKey('bgm-assign-save')));
    await tester.pump();
    await tester.pageBack();
    // The spinner of the write turns meanwhile: no settling.
    await tester.pump(const Duration(milliseconds: 500));
    // Not closed with null before the answer: the page under it would not read its list again.
    expect(results, isEmpty);
    expect(find.byKey(const ValueKey('bgm-assign-save')), findsOneWidget);

    answer.complete();
    await tester.pumpAndSettle();
    expect(results, [true]);
    expect(forum.bodiesOf('assign'), hasLength(1));
    expect(assignSnackText(tester), assignTr.bgmIndex.assign.assigned(n: 1));
  });

  testWidgets('a second press of save while the first is on its way sends nothing', (tester) async {
    final answer = Completer<void>();
    final forum = AssignForum(hold: (op) => op == 'assign' ? answer.future : null);
    final results = <Object?>[];
    await pumpAssignPage(tester, BgmIndexAssignPage(tid: 1001, repository: forum.repository), results: results);
    await tester.tap(find.byKey(const ValueKey('bgm-assign-save')));
    await tester.pump();
    await tester.tap(find.byKey(const ValueKey('bgm-assign-save')), warnIfMissed: false);
    await tester.pump();
    expect(forum.bodiesOf('assign'), hasLength(1));
    answer.complete();
    await tester.pumpAndSettle();
    expect(forum.bodiesOf('assign'), hasLength(1));
    expect(results, [true]);
  });
}
