/// `busy` (HTTP 200 `{"error":"busy"}`: another editor is changing the index, nothing was changed) on the assignment
/// page and the work's page: told as "try again later", sent once, nothing read again, and the page stays as it was
/// (the works chosen, the text written), so the member can press again later. Other refusals are told in their
/// words: `bad_subject` with Bangumi's limit noted; any other refusal of a write as a failed change (操作失败).
library;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:talker_flutter/talker_flutter.dart';
import 'package:tsdm_client/features/bgmindex/repository/bgmindex_repository.dart';
import 'package:tsdm_client/features/bgmindex/view/bgmindex_assign_page.dart';
import 'package:tsdm_client/features/bgmindex/view/bgmindex_work_edit_page.dart';
import 'package:tsdm_client/i18n/strings.g.dart';
import 'package:tsdm_client/instance.dart';

import 'bgmindex_assign_fakes.dart';

const BgmIndexHttp _busy = (status: 200, data: {'error': 'busy'});

void main() {
  setUpAll(() async {
    talker = TalkerFlutter.init(settings: TalkerSettings(enabled: false));
    await LocaleSettings.setLocale(AppLocale.zhCn);
  });
  setUp(BgmIndexRepository.resetMemory);
  tearDown(() => snackbarKey.currentState?.clearSnackBars());

  testWidgets('a save while another editor is busy, then again', (tester) async {
    var busy = true;
    final forum = AssignForum(answer: (op, body) => op == 'assign' && busy ? _busy : null);
    final results = <Object?>[];
    await pumpAssignPage(tester, BgmIndexAssignPage(tid: 1001, repository: forum.repository()), results: results);
    final t = assignTr.bgmIndex;

    await tester.tap(find.byKey(const ValueKey('bgm-assign-check-5002')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('bgm-assign-save')));
    await tester.pumpAndSettle();
    expect(assignSnackText(tester), t.errors.busy);
    expect(forum.bodiesOf('assign'), hasLength(1));
    expect(forum.bodiesOf('thread'), hasLength(1));
    expect(results, isEmpty);
    expect(find.byKey(const ValueKey('bgm-assign-chosen-5002')), findsOneWidget);

    busy = false;
    await tester.tap(find.byKey(const ValueKey('bgm-assign-save')));
    await tester.pumpAndSettle();
    expect(forum.bodiesOf('assign'), hasLength(2));
    expect(forum.bodiesOf('assign').last['sids'], '5001,5002');
    expect(results, [true]);
  });

  testWidgets('the menu writes while busy', (tester) async {
    final forum = AssignForum(answer: (op, body) => op == 'assign' || op == 'rematch' ? _busy : null);
    final results = <Object?>[];
    await pumpAssignPage(tester, BgmIndexAssignPage(tid: 1001, repository: forum.repository()), results: results);
    final t = assignTr.bgmIndex;
    for (final label in [t.assign.excludeThread, t.actions.rematch]) {
      await tester.tap(find.byTooltip(t.assign.more));
      await tester.pumpAndSettle();
      await tester.tap(find.text(label));
      await tester.pumpAndSettle();
      expect(assignSnackText(tester), t.errors.busy);
    }
    expect(forum.ops.where((op) => op == 'assign' || op == 'rematch'), ['assign', 'rematch']);
    expect(forum.bodiesOf('thread'), hasLength(1));
    expect(results, isEmpty);
  });

  testWidgets("a work's save while busy keeps the text; a bad subject notes the limit", (tester) async {
    final forum = AssignForum(
      answer: (op, body) => switch (op) {
        'override' => _busy,
        'move' => (status: 200, data: {'error': 'bad_subject', 'limited': true}),
        'search' => (
          status: 200,
          data: {
            'items': [assignItem(5002, cn: '另一部作品')],
            'limited': false,
          },
        ),
        _ => null,
      },
    );
    await pumpAssignPage(tester, BgmIndexWorkEditPage(sid: 5001, repository: forum.repository()));
    final t = assignTr;
    await tester.enterText(find.byKey(const ValueKey('bgm-work-field-name_en')), 'Edited');
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('bgm-work-save')));
    await tester.pumpAndSettle();
    expect(assignSnackText(tester), t.bgmIndex.errors.busy);
    expect(forum.bodiesOf('override'), hasLength(1));
    expect(forum.bodiesOf('subject'), hasLength(1));
    expect(
      tester.widget<TextField>(find.byKey(const ValueKey('bgm-work-field-name_en'))).controller!.text,
      'Edited',
    );

    await tester.tap(find.byKey(const ValueKey('bgm-work-move')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('bgm-assign-check-5002')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('bgm-move-next')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('bgm-work-move-yes')));
    await tester.pumpAndSettle();
    expect(
      assignSnackText(tester),
      t.general.withNote(text: t.bgmIndex.errors.badSubject, note: t.bgmIndex.errors.limited),
    );
    expect(forum.bodiesOf('move'), hasLength(1));
  });

  testWidgets('a write refused for another reason is a failed change, not a failed load', (tester) async {
    final forum = AssignForum(
      answer: (op, body) => op == 'assign' ? (status: 200, data: {'error': 'something_else'}) : null,
    );
    await pumpAssignPage(tester, BgmIndexAssignPage(tid: 1001, repository: forum.repository()));
    final t = assignTr.bgmIndex;
    await tester.tap(find.byKey(const ValueKey('bgm-assign-save')));
    await tester.pumpAndSettle();
    expect(assignSnackText(tester), t.assign.writeFailed);
    expect(assignSnackText(tester), isNot(t.errors.failed));
    expect(forum.bodiesOf('assign'), hasLength(1));
  });
}
