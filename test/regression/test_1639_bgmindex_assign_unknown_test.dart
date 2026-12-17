/// A write without an answer (a timeout, the connection lost): it may or may not have been carried out. It is told
/// as such and never sent again; what the page shows is read again so the member sees what is there, and the page
/// closes with `true` afterwards so the page under it reads its list too. The same for an answer that is no JSON.
/// When that reading fails too, a note with a retry stands over what was shown, which may be out of date.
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

void main() {
  setUpAll(() async {
    talker = TalkerFlutter.init(settings: TalkerSettings(enabled: false));
    await LocaleSettings.setLocale(AppLocale.zhCn);
  });
  setUp(BgmIndexRepository.resetMemory);
  tearDown(() => snackbarKey.currentState?.clearSnackBars());

  testWidgets('a save without an answer: not resent, the thread read again', (tester) async {
    final forum = AssignForum(answer: (op, body) => op == 'assign' ? AssignForum.none : null);
    final results = <Object?>[];
    await pumpAssignPage(tester, BgmIndexAssignPage(tid: 1001, repository: forum.repository()), results: results);
    final t = assignTr.bgmIndex;

    await tester.tap(find.byKey(const ValueKey('bgm-assign-save')));
    await tester.pumpAndSettle();
    expect(assignSnackText(tester), t.errors.unknownOutcome);
    expect(forum.bodiesOf('assign'), hasLength(1));
    expect(forum.bodiesOf('thread'), hasLength(2));
    expect(find.byKey(const ValueKey('bgm-assign-save')), findsOneWidget);
    expect(results, isEmpty);

    await tester.pageBack();
    await tester.pumpAndSettle();
    expect(results, [true]);
    expect(forum.bodiesOf('assign'), hasLength(1));
  });

  testWidgets('an exclusion answered by a page that is no JSON', (tester) async {
    final forum = AssignForum(
      answer: (op, body) => op == 'assign' ? (status: 502, data: '<html>Bad gateway</html>') : null,
    );
    await pumpAssignPage(tester, BgmIndexAssignPage(tid: 1001, repository: forum.repository()));
    final t = assignTr.bgmIndex;
    await tester.tap(find.byTooltip(t.assign.more));
    await tester.pumpAndSettle();
    await tester.tap(find.text(t.assign.excludeThread));
    await tester.pumpAndSettle();
    expect(assignSnackText(tester), t.errors.unknownOutcome);
    expect(forum.bodiesOf('assign'), hasLength(1));
    expect(forum.bodiesOf('thread'), hasLength(2));
  });

  testWidgets("a work's save and move without an answer: the work read again", (tester) async {
    final forum = AssignForum(
      answer: (op, body) => switch (op) {
        'override' || 'move' => AssignForum.none,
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
    final results = <Object?>[];
    await pumpAssignPage(tester, BgmIndexWorkEditPage(sid: 5001, repository: forum.repository()), results: results);
    final t = assignTr.bgmIndex;
    await tester.enterText(find.byKey(const ValueKey('bgm-work-field-name_en')), 'Edited');
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('bgm-work-save')));
    await tester.pumpAndSettle();
    expect(assignSnackText(tester), t.errors.unknownOutcome);
    expect(forum.bodiesOf('override'), hasLength(1));
    expect(forum.bodiesOf('subject'), hasLength(2));
    // The text written stays: what the forum has is read under it.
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
    expect(assignSnackText(tester), t.errors.unknownOutcome);
    expect(forum.bodiesOf('move'), hasLength(1));
    expect(forum.bodiesOf('subject'), hasLength(3));
  });

  testWidgets('a save without an answer and the thread not read again: a retry over the old thread', (tester) async {
    var threads = 0;
    final forum = AssignForum(
      answer: (op, body) {
        if (op == 'assign') return AssignForum.none;
        if (op == 'thread' && ++threads == 2) return AssignForum.none;
        return null;
      },
    );
    await pumpAssignPage(tester, BgmIndexAssignPage(tid: 1001, repository: forum.repository()));
    await tester.tap(find.byKey(const ValueKey('bgm-assign-save')));
    await tester.pumpAndSettle();
    expect(forum.bodiesOf('thread'), hasLength(2));
    expect(find.byKey(const ValueKey('bgm-reload-failed')), findsOneWidget);
    expect(find.textContaining(assignTr.bgmIndex.assign.reloadFailed), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('bgm-reload-retry')));
    await tester.pumpAndSettle();
    expect(forum.bodiesOf('thread'), hasLength(3));
    expect(find.byKey(const ValueKey('bgm-reload-failed')), findsNothing);
    expect(forum.bodiesOf('assign'), hasLength(1));
  });

  testWidgets("a work's save without an answer and the work not read again: a retry", (tester) async {
    var subjects = 0;
    final forum = AssignForum(
      answer: (op, body) {
        if (op == 'override') return AssignForum.none;
        if (op == 'subject' && ++subjects == 2) return AssignForum.none;
        return null;
      },
    );
    await pumpAssignPage(tester, BgmIndexWorkEditPage(sid: 5001, repository: forum.repository()));
    await tester.enterText(find.byKey(const ValueKey('bgm-work-field-name_en')), 'Edited');
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('bgm-work-save')));
    await tester.pumpAndSettle();
    expect(forum.bodiesOf('subject'), hasLength(2));
    expect(find.textContaining(assignTr.bgmIndex.workEdit.reloadFailed), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('bgm-reload-retry')));
    await tester.pumpAndSettle();
    expect(forum.bodiesOf('subject'), hasLength(3));
    expect(find.byKey(const ValueKey('bgm-reload-failed')), findsNothing);
    expect(forum.bodiesOf('override'), hasLength(1));
  });
}
