/// The editor's page of a work: fetching it again and moving all its threads (`mod.js` `S.open`'s 重新获取资料 and
/// 整部搬移, `op=refresh` and `op=move`).
///
/// - A refresh answered `ok: 0` fetched nothing, and says so; `limited` tells that some data comes later. A refresh
///   is no batch: no undo. The work is read again after it.
/// - Nothing fetched because Bangumi limited the plugin says so too (try later).
/// - A move searches a target starting with the work's own name; the work itself is listed but cannot be chosen.
///   Before anything is sent, a dialog tells how many threads move where; `op=move` then goes with `sid` and the
///   targets, told with an undo, and the page closes naming the first target. Cancelled, nothing is sent.
library;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:talker_flutter/talker_flutter.dart';
import 'package:tsdm_client/features/bgmindex/repository/bgmindex_repository.dart';
import 'package:tsdm_client/features/bgmindex/view/bgmindex_work_edit_page.dart';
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

  testWidgets('a refresh that fetched nothing, and one Bangumi limited', (tester) async {
    var answer = <String, Object?>{'ok': 0, 'limited': false};
    final forum = AssignForum(answer: (op, body) => op == 'refresh' ? (status: 200, data: answer) : null);
    await pumpAssignPage(tester, BgmIndexWorkEditPage(sid: 5001, repository: forum.repository));
    final t = assignTr.bgmIndex;
    final tr = t.workEdit;

    await tester.tap(find.byKey(const ValueKey('bgm-work-refresh')));
    await tester.pumpAndSettle();
    expect(forum.bodiesOf('refresh').single['sid'], '5001');
    expect(assignSnackText(tester), tr.refreshNothing);
    expect(find.text(t.actions.undo), findsNothing);
    expect(forum.bodiesOf('subject'), hasLength(2));

    answer = {'ok': 1, 'limited': true};
    await tester.tap(find.byKey(const ValueKey('bgm-work-refresh')));
    await tester.pumpAndSettle();
    expect(assignSnackText(tester), tr.refreshLimited);

    answer = {'ok': 1, 'limited': false};
    await tester.tap(find.byKey(const ValueKey('bgm-work-refresh')));
    await tester.pumpAndSettle();
    expect(assignSnackText(tester), tr.refreshed);
  });

  testWidgets('a move: the work itself refused, the target confirmed, and the undo', (tester) async {
    final forum = AssignForum(
      answer: (op, body) => switch (op) {
        'search' => (
          status: 200,
          data: {
            'items': [assignItem(5001), assignItem(5002, cn: '另一部作品')],
            'limited': false,
          },
        ),
        'move' => (status: 200, data: {'n': 1, 'batch': 9}),
        _ => null,
      },
    );
    final results = <Object?>[];
    await pumpAssignPage(tester, BgmIndexWorkEditPage(sid: 5001, repository: forum.repository), results: results);
    final t = assignTr.bgmIndex;
    final tr = t.workEdit;

    await tester.tap(find.byKey(const ValueKey('bgm-work-move')));
    await tester.pumpAndSettle();
    // Searched with the work's own name.
    expect(forum.bodiesOf('search').single['kw'], '示例作品');
    // The work itself cannot be chosen.
    expect(find.text(tr.moveSelf), findsOneWidget);
    expect(tester.widget<Checkbox>(find.byKey(const ValueKey('bgm-assign-check-5001'))).onChanged, isNull);
    await tester.tap(find.byKey(const ValueKey('bgm-assign-item-5001')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('bgm-move-chosen-5001')), findsNothing);
    expect(tester.widget<ButtonStyleButton>(find.byKey(const ValueKey('bgm-move-next'))).onPressed, isNull);

    await tester.tap(find.byKey(const ValueKey('bgm-assign-check-5002')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('bgm-move-chosen-5002')), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('bgm-move-next')));
    await tester.pumpAndSettle();

    // Asked first: cancelled sends nothing.
    expect(find.text(tr.moveConfirmTitle(n: 1)), findsOneWidget);
    expect(find.text(tr.moveConfirmBody(from: '示例作品', to: '另一部作品')), findsOneWidget);
    await tester.tap(find.text(assignTr.general.cancel));
    await tester.pumpAndSettle();
    expect(forum.bodiesOf('move'), isEmpty);

    await tester.tap(find.byKey(const ValueKey('bgm-work-move')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('bgm-assign-check-5002')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('bgm-move-next')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('bgm-work-move-yes')));
    await tester.pumpAndSettle();
    expect(forum.bodiesOf('move').single, allOf(containsPair('sid', '5001'), containsPair('sids', '5002')));
    expect(assignSnackText(tester), tr.moved(n: 1));
    // The work has no thread left: the page closes, naming the work they went to for the work page under it.
    expect(results, [isA<BgmIndexMoved>().having((e) => e.sid, 'sid', 5002)]);
    expect(find.byKey(const ValueKey('bgm-work-move')), findsNothing);

    await tester.tap(find.text(t.actions.undo));
    await tester.pumpAndSettle();
    expect(forum.bodiesOf('undo').single['batch'], '9');
  });

  testWidgets('a refresh that fetched nothing because Bangumi limited it says to try later', (tester) async {
    final forum = AssignForum(
      answer: (op, body) => op == 'refresh' ? (status: 200, data: {'ok': 0, 'limited': true}) : null,
    );
    await pumpAssignPage(tester, BgmIndexWorkEditPage(sid: 5001, repository: forum.repository));
    final t = assignTr;
    await tester.tap(find.byKey(const ValueKey('bgm-work-refresh')));
    await tester.pumpAndSettle();
    expect(
      assignSnackText(tester),
      t.general.withNote(text: t.bgmIndex.workEdit.refreshNothing, note: t.bgmIndex.errors.limited),
    );
  });
}
