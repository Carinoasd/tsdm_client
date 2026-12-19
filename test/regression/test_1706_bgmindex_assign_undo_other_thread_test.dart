/// The undo of a write on the assignment page reads again only the thread it was for.
///
/// - Opened from a row, a save goes on with the next thread of the list; the member starts picking for it, then
///   presses the undo of the thread before on its toast. The undo concerns the thread no longer shown: the one shown
///   is not read again, so what was picked for it stays and the list of works keeps the tab the member chose.
/// - An undo while the thread written to is still shown (a rematch keeps the page on it) reads it again as before.
library;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:talker_flutter/talker_flutter.dart';
import 'package:tsdm_client/features/bgmindex/repository/bgmindex_repository.dart';
import 'package:tsdm_client/features/bgmindex/view/bgmindex_assign_page.dart';
import 'package:tsdm_client/features/bgmindex/widgets/assign_scope.dart';
import 'package:tsdm_client/i18n/strings.g.dart';
import 'package:tsdm_client/instance.dart';

import 'bgmindex_assign_fakes.dart';

Finder _key(String key) => find.byKey(ValueKey(key));

Finder _tab(String name) => find.descendant(of: _key('bgm-assign-sources'), matching: find.text(name));

/// The tab of the list of works selected now.
AssignSource _source(WidgetTester tester) =>
    tester.widget<SegmentedButton<AssignSource>>(_key('bgm-assign-sources')).selected.single;

void main() {
  setUpAll(() async {
    talker = TalkerFlutter.init(settings: TalkerSettings(enabled: false));
    await LocaleSettings.setLocale(AppLocale.zhCn);
  });
  setUp(BgmIndexRepository.resetMemory);
  tearDown(() => snackbarKey.currentState?.clearSnackBars());

  testWidgets('the undo of the thread before leaves the thread shown as the member left it', (tester) async {
    final forum = AssignForum();
    await pumpAssignPage(tester, BgmIndexAssignPage(tid: 1001, next: const [1002], repository: forum.repository));
    final t = assignTr.bgmIndex;

    // Save the first thread: the page goes on with the next one, the toast of the save with its undo still shown.
    await tester.tap(_key('bgm-assign-save'));
    await tester.pumpAndSettle();
    expect(forum.bodiesOf('assign').single['tids'], '1001');
    expect(forum.bodiesOf('thread').map((e) => e['tid']), ['1001', '1002']);
    expect(find.text(t.actions.undo), findsOneWidget);

    // The member picks a work for the second thread from the related tab.
    await tester.tap(_tab(t.assign.sources.related));
    await tester.pumpAndSettle();
    await tester.tap(_key('bgm-assign-check-5002'));
    await tester.pumpAndSettle();
    expect(_key('bgm-assign-chosen-5002'), findsOneWidget);
    expect(_source(tester), AssignSource.related);

    await tester.tap(find.text(t.actions.undo));
    await tester.pumpAndSettle();
    expect(forum.bodiesOf('undo').single['batch'], '7');
    expect(assignSnackText(tester), t.edit.undone(n: 1));
    // The thread shown is not read again: the pick and the tab stay.
    expect(forum.bodiesOf('thread').map((e) => e['tid']), ['1001', '1002']);
    expect(_key('bgm-assign-chosen-5002'), findsOneWidget);
    expect(_source(tester), AssignSource.related);
  });

  testWidgets('the undo of the thread still shown reads it again', (tester) async {
    final forum = AssignForum();
    await pumpAssignPage(tester, BgmIndexAssignPage(tid: 1001, next: const [1002], repository: forum.repository));
    final t = assignTr.bgmIndex;

    // A rematch keeps the page on the thread and reads it again.
    await tester.tap(find.byTooltip(t.assign.more));
    await tester.pumpAndSettle();
    await tester.tap(find.text(t.actions.rematch));
    await tester.pumpAndSettle();
    expect(forum.bodiesOf('thread').map((e) => e['tid']), ['1001', '1001']);

    await tester.tap(_tab(t.assign.sources.related));
    await tester.pumpAndSettle();
    await tester.tap(_key('bgm-assign-check-5002'));
    await tester.pumpAndSettle();
    expect(_key('bgm-assign-chosen-5002'), findsOneWidget);

    await tester.tap(find.text(t.actions.undo));
    await tester.pumpAndSettle();
    expect(forum.bodiesOf('undo').single['batch'], '10');
    // Read again: the works linked now are the ones chosen, and the candidates show.
    expect(forum.bodiesOf('thread').map((e) => e['tid']), ['1001', '1001', '1001']);
    expect(_key('bgm-assign-chosen-5002'), findsNothing);
    expect(_source(tester), AssignSource.candidates);
  });
}
