/// Excluding a thread from the assignment page, as the web page's 「排除此帖」 does it (`mod.js`
/// `D.saveWith([])`): an assignment to no work, `op=assign` with `sids` empty, which the plugin turns into an
/// exclusion. Told as 「已排除 n 帖」 with an undo; the page closes with `true`.
library;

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

  testWidgets('exclude from the menu, and its undo', (tester) async {
    final forum = AssignForum();
    final results = <Object?>[];
    await pumpAssignPage(tester, BgmIndexAssignPage(tid: 1001, repository: forum.repository()), results: results);
    final t = assignTr.bgmIndex;

    await tester.tap(find.byTooltip(t.assign.more));
    await tester.pumpAndSettle();
    await tester.tap(find.text(t.assign.excludeThread));
    await tester.pumpAndSettle();

    expect(forum.bodiesOf('assign').single, allOf(containsPair('tids', '1001'), containsPair('sids', '')));
    expect(forum.bodiesOf('exclude'), isEmpty);
    expect(results, [true]);
    expect(assignSnackText(tester), t.assign.excluded(n: 1));

    await tester.tap(find.text(t.actions.undo));
    await tester.pumpAndSettle();
    expect(forum.bodiesOf('undo').single['batch'], '7');
    expect(assignSnackText(tester), t.assign.undone(n: 1));
  });

  testWidgets('an undo that left items tells them', (tester) async {
    final forum = AssignForum(answer: (op, body) => op == 'undo' ? (status: 200, data: {'n': 0, 'skip': 1}) : null);
    await pumpAssignPage(tester, BgmIndexAssignPage(tid: 1001, repository: forum.repository()));
    final t = assignTr.bgmIndex;
    await tester.tap(find.byTooltip(t.assign.more));
    await tester.pumpAndSettle();
    await tester.tap(find.text(t.assign.excludeThread));
    await tester.pumpAndSettle();
    await tester.tap(find.text(t.actions.undo));
    await tester.pumpAndSettle();
    expect(assignSnackText(tester), t.assign.undoneSkipped(n: 0, skipped: 1));
  });
}
