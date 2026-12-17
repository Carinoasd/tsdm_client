/// Matching a thread again from the assignment page (`op=rematch`): the plugin's new works and their match are told
/// with an undo, the thread is read again to show them (linked and chosen), and the page stays. Bangumi's limit is
/// told with it; a match that found nothing says so. Back closes the page with `true` afterwards.
library;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:talker_flutter/talker_flutter.dart';
import 'package:tsdm_client/features/bgmindex/repository/bgmindex_repository.dart';
import 'package:tsdm_client/features/bgmindex/view/bgmindex_assign_page.dart';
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

  Future<void> rematch(WidgetTester tester) async {
    await tester.tap(find.byTooltip(assignTr.bgmIndex.assign.more));
    await tester.pumpAndSettle();
    await tester.tap(find.text(assignTr.bgmIndex.actions.rematch));
    await tester.pumpAndSettle();
  }

  testWidgets('the new works shown, the page kept, back closes with a result', (tester) async {
    var rematched = false;
    final forum = AssignForum(
      answer: (op, body) {
        if (op == 'rematch') rematched = true;
        if (op == 'thread' && rematched) {
          return (
            status: 200,
            data: {
              ...assignSample('mod_thread.json'),
              'links': [assignItem(5002, cn: '另一部作品')],
            },
          );
        }
        return null;
      },
    );
    final results = <Object?>[];
    await pumpAssignPage(tester, BgmIndexAssignPage(tid: 1001, repository: forum.repository()), results: results);
    final t = assignTr.bgmIndex;

    await rematch(tester);
    expect(forum.bodiesOf('rematch').single['tid'], '1001');
    expect(assignSnackText(tester), t.assign.rematched(n: 1, score: '0.91'));
    expect(find.text(t.actions.undo), findsOneWidget);
    expect(forum.bodiesOf('thread'), hasLength(2));
    expect(find.byKey(const ValueKey('bgm-assign-link-5002')), findsOneWidget);
    expect(find.byKey(const ValueKey('bgm-assign-chosen-5002')), findsOneWidget);
    expect(find.byKey(const ValueKey('bgm-assign-chosen-5001')), findsNothing);
    expect(results, isEmpty);

    await tester.pageBack();
    await tester.pumpAndSettle();
    expect(results, [true]);
  });

  testWidgets('nothing found, while Bangumi limits the plugin', (tester) async {
    final forum = AssignForum(
      answer: (op, body) =>
          op == 'rematch' ? (status: 200, data: {'sids': <int>[], 'score': 0, 'batch': 11, 'limited': true}) : null,
    );
    await pumpAssignPage(tester, BgmIndexAssignPage(tid: 1001, repository: forum.repository()));
    final t = assignTr;
    await rematch(tester);
    expect(
      assignSnackText(tester),
      t.general.withNote(text: t.bgmIndex.assign.rematchedNone, note: t.bgmIndex.errors.limited),
    );
  });
}
