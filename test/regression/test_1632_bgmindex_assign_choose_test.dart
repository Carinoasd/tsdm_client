/// Choosing works on the assignment page (`mod.js` `D.toggle`, `D.pillsDraw`, `D.wallDraw`, `D.related`).
///
/// - Several works can be chosen (a thread may cover several seasons); they are listed in the order chosen, each
///   with a button removing it, and the save counts them.
/// - The season row of the first work chosen is previewed from `op=series` (asked once per work): each season with
///   its threads, the chosen ones marked "n+". Removing the first work previews the next one's row.
/// - The works of the same series: `op=related` for a work, its relation (续集…) shown; with nothing chosen the tab
///   asks to choose a work first.
library;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:talker_flutter/talker_flutter.dart';
import 'package:tsdm_client/features/bgmindex/repository/bgmindex_repository.dart';
import 'package:tsdm_client/features/bgmindex/view/bgmindex_assign_page.dart';
import 'package:tsdm_client/i18n/strings.g.dart';
import 'package:tsdm_client/instance.dart';

import 'bgmindex_assign_fakes.dart';

Finder _tab(String name) =>
    find.descendant(of: find.byKey(const ValueKey('bgm-assign-sources')), matching: find.text(name));

void main() {
  setUpAll(() async {
    talker = TalkerFlutter.init(settings: TalkerSettings(enabled: false));
    await LocaleSettings.setLocale(AppLocale.zhCn);
  });
  setUp(BgmIndexRepository.resetMemory);
  tearDown(() => snackbarKey.currentState?.clearSnackBars());

  testWidgets('two works chosen, and the season row of the first', (tester) async {
    final forum = AssignForum(
      answer: (op, body) => op == 'series' && body['sids'] == '5002'
          ? (
              status: 200,
              data: {
                'series': {
                  '5002': [assignItem(5002, cn: '另一部作品', n: 2), assignItem(5004, cn: '续篇', n: 0)],
                },
              },
            )
          : null,
    );
    await pumpAssignPage(tester, BgmIndexAssignPage(tid: 1001, repository: forum.repository()));
    final tr = assignTr.bgmIndex.assign;

    // The row of the work linked now.
    expect(forum.bodiesOf('series').single['sids'], '5001');
    expect(find.byKey(const ValueKey('bgm-assign-seasons')), findsOneWidget);
    expect(
      tester.getSemantics(find.byKey(const ValueKey('bgm-assign-season-5001'))).label,
      tr.seasonChosen(name: '示例作品', n: 1),
    );
    expect(
      tester.getSemantics(find.byKey(const ValueKey('bgm-assign-season-5002'))).label,
      tr.seasonThreads(name: '另一部作品', n: 0),
    );
    expect(find.text('1+'), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('bgm-assign-item-5002')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('bgm-assign-chosen-5002')), findsOneWidget);
    expect(find.text(tr.chosen(n: 2)), findsOneWidget);
    expect(find.text(tr.save(n: 2)), findsOneWidget);
    // Still the first work's row, not asked again; both marked now.
    expect(forum.bodiesOf('series'), hasLength(1));
    expect(
      tester.getSemantics(find.byKey(const ValueKey('bgm-assign-season-5002'))).label,
      tr.seasonChosen(name: '另一部作品', n: 0),
    );

    // The order chosen is kept: removing the first makes the second the poster, and its row is asked.
    await tester.tap(find.byTooltip(tr.remove(name: '示例作品')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('bgm-assign-chosen-5001')), findsNothing);
    expect(forum.bodiesOf('series').last['sids'], '5002');
    expect(find.byKey(const ValueKey('bgm-assign-season-5004')), findsOneWidget);
    expect(find.text(tr.save(n: 1)), findsOneWidget);

    // Choosing it again puts it last.
    await tester.tap(find.byKey(const ValueKey('bgm-assign-check-5001')));
    await tester.pumpAndSettle();
    final chips = tester.widgetList<InputChip>(find.byType(InputChip)).map((c) => c.key).toList();
    expect(chips, [const ValueKey('bgm-assign-chosen-5002'), const ValueKey('bgm-assign-chosen-5001')]);
  });

  testWidgets('the works related to a work, and the tab without a work chosen', (tester) async {
    final forum = AssignForum(
      answer: (op, body) =>
          op == 'thread' ? (status: 200, data: {...assignSample('mod_thread.json'), 'links': <Object?>[]}) : null,
    );
    await pumpAssignPage(tester, BgmIndexAssignPage(tid: 1001, repository: forum.repository()));
    final tr = assignTr.bgmIndex.assign;

    await tester.tap(_tab(tr.sources.related));
    await tester.pumpAndSettle();
    expect(find.text(tr.pickFirst), findsOneWidget);
    expect(forum.bodiesOf('related'), isEmpty);

    await tester.tap(_tab(tr.sources.candidates));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('bgm-assign-related-5001')));
    await tester.pumpAndSettle();
    expect(forum.bodiesOf('related').single['sid'], '5001');
    expect(find.text(tr.relatedOf(name: '示例作品')), findsOneWidget);
    expect(find.text('续集 · TV · 2022-10-08 · ${tr.episodes(n: 12)}'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('bgm-assign-check-5002')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('bgm-assign-chosen-5002')), findsOneWidget);

    // With a work chosen, the tab lists the first one's.
    await tester.tap(_tab(tr.sources.candidates));
    await tester.pumpAndSettle();
    await tester.tap(_tab(tr.sources.related));
    await tester.pumpAndSettle();
    expect(forum.bodiesOf('related').last['sid'], '5002');
  });
}
