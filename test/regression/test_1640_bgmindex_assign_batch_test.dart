/// The web editor's batch and sequential flows on the assignment page (`mod.js` `L.drawBulk`, `D.open`, `D.next`),
/// opened from the editor's list through the real route:
///
/// - 「指定条目…」 on a selection opens the page for every selected thread: no `op=thread`, the title 「批量指定 · N 帖」,
///   the search started with the first selected row's first parsed name, one `op=assign` with every thread; back on the
///   list the selection ends and the tab is read again. Left without a write, the selection stays (`mod.js` `D.close`).
/// - Opened from a row, the page has a Skip action, and a save or an exclude goes on with the next row's thread
///   instead of returning to the list; the page closes after the last row, and the list is read again.
/// - After the same-name step the page closes, as the web page's dialog does.
/// - The route's query parameters are built and read by the page alone.
library;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:talker_flutter/talker_flutter.dart';
import 'package:tsdm_client/features/bgmindex/repository/bgmindex_repository.dart';
import 'package:tsdm_client/features/bgmindex/view/bgmindex_assign_page.dart';
import 'package:tsdm_client/i18n/strings.g.dart';
import 'package:tsdm_client/instance.dart';

import 'bgmindex_assign_fakes.dart';
import 'bgmindex_edit_fakes.dart';

/// Three unmatched threads with parsed names; every other `op` as the assignment page's fake answers it.
BgmIndexHttp? _answer(String op, Map<String, String> body, {List<Object?> same = const []}) => switch (op) {
  'list' => (
    status: 200,
    data: bgmList([
      bgmRow(1001, names: ['第一部']),
      bgmRow(1002, names: ['第二部', '别名']),
      bgmRow(1003, names: ['第三部']),
    ]),
  ),
  'assign' => (
    status: 200,
    data: {
      'n': (body['tids'] ?? '').split(',').length,
      'batch': 7,
      'sids': (body['sids'] ?? '').split(',').where((e) => e.isNotEmpty).map(int.parse).toList(),
      'same': same,
      'partial': false,
    },
  ),
  _ => AssignForum.defaultAnswer(op, body),
};

Finder _key(String key) => find.byKey(ValueKey(key));

void main() {
  setUpAll(() async {
    talker = TalkerFlutter.init(settings: TalkerSettings(enabled: false));
    await LocaleSettings.setLocale(AppLocale.zhCn);
  });
  setUp(BgmIndexRepository.resetMemory);
  tearDown(() => snackbarKey.currentState?.clearSnackBars());

  group('the route contract', () {
    test('several threads, their search, the rows after', () {
      expect(BgmIndexAssignPage.routeQuery(fid: 10, tids: [1001, 1002], query: '第二部'), {
        'fid': '10',
        'tids': '1001,1002',
        'q': '第二部',
      });
      expect(BgmIndexAssignPage.routeQuery(fid: 0, next: [1002, 1003]), {'next': '1002,1003'});
      // One thread is no batch: neither its ids nor a search go along.
      expect(BgmIndexAssignPage.routeQuery(tids: [1001], query: 'x'), isEmpty);
      expect(BgmIndexAssignPage.idsOf('1001, 1002,,x,-3,1003'), [1001, 1002, 1003]);
      expect(BgmIndexAssignPage.idsOf(null), isEmpty);
    });
  });

  testWidgets('assigning the selection together', (tester) async {
    final forum = BgmEditForum()..answer = _answer;
    final router = await pumpBgmEditRouted(tester, forum);
    final tr = bgmTr.bgmIndex;

    // Selected out of order; the search takes the first row of the list's names.
    await tester.longPress(find.text('[示例字幕组] 示例作品 1002'));
    await tester.pumpAndSettle();
    await tester.tap(_key('bgm-edit-check-1001'));
    await tester.tap(_key('bgm-edit-check-1003'));
    await tester.pumpAndSettle();
    await tester.tap(_key('bgm-edit-batch-assign'));
    await tester.pumpAndSettle();

    expect(router.state.uri.queryParameters, containsPair('tids', '1001,1002,1003'));
    expect(find.text(tr.assign.batchTitle(n: 3)), findsOneWidget);
    expect(_key('bgm-assign-batch'), findsOneWidget);
    // No thread is read: no first floor, links, candidates, rematch or thread link.
    expect(forum.ops, isNot(contains('thread')));
    expect(_key('bgm-assign-thread'), findsNothing);
    expect(_key('bgm-assign-open-thread'), findsNothing);
    expect(find.text(tr.assign.sources.candidates), findsNothing);
    expect(forum.bodiesOf('search').single['kw'], '第一部');

    await tester.tap(_key('bgm-assign-item-5001'));
    await tester.pumpAndSettle();
    await tester.tap(_key('bgm-assign-save'));
    await tester.pumpAndSettle();

    final assign = forum.bodiesOf('assign').single;
    expect(assign['tids'], '1001,1002,1003');
    expect(assign['sids'], '5001');
    expect(bgmSnackText(tester), tr.assign.assigned(n: 3));
    // Back on the list: the selection ended and the tab was read again.
    expect(router.state.uri.path, '/');
    expect(_key('bgm-edit-selection-bar'), findsNothing);
    expect(forum.ops.where((op) => op == 'list'), hasLength(2));
    expect(forum.ops.last, 'list');

    // The undo of the toast takes back the batch.
    await tester.tap(find.text(tr.actions.undo));
    await tester.pumpAndSettle();
    expect(forum.bodiesOf('undo').single['batch'], '7');
  });

  testWidgets('the selection stays when the page is left without a write', (tester) async {
    final forum = BgmEditForum()..answer = _answer;
    final router = await pumpBgmEditRouted(tester, forum);
    await tester.longPress(find.text('[示例字幕组] 示例作品 1001'));
    await tester.pumpAndSettle();
    await tester.tap(_key('bgm-edit-check-1003'));
    await tester.pumpAndSettle();
    await tester.tap(_key('bgm-edit-batch-assign'));
    await tester.pumpAndSettle();
    expect(find.text(bgmTr.bgmIndex.assign.batchTitle(n: 2)), findsOneWidget);

    await tester.pageBack();
    await tester.pumpAndSettle();
    expect(router.state.uri.path, '/');
    expect(forum.bodiesOf('assign'), isEmpty);
    expect(_key('bgm-edit-selection-bar'), findsOneWidget);
    expect(find.text(bgmTr.bgmIndex.edit.selected(n: 2)), findsOneWidget);
  });

  testWidgets('excluding the selection together', (tester) async {
    final forum = BgmEditForum()..answer = _answer;
    await pumpBgmEditRouted(tester, forum);
    await tester.longPress(find.text('[示例字幕组] 示例作品 1001'));
    await tester.pumpAndSettle();
    await tester.tap(_key('bgm-edit-check-1002'));
    await tester.pumpAndSettle();
    await tester.tap(_key('bgm-edit-batch-assign'));
    await tester.pumpAndSettle();

    await tester.tap(_key('bgm-assign-menu'));
    await tester.pumpAndSettle();
    expect(_key('bgm-assign-rematch'), findsNothing);
    expect(find.text(bgmTr.bgmIndex.assign.excludeBatch(n: 2)), findsOneWidget);
    await tester.tap(_key('bgm-assign-exclude'));
    await tester.pumpAndSettle();
    expect(forum.bodiesOf('assign').single, allOf(containsPair('tids', '1001,1002'), containsPair('sids', '')));
    expect(find.byType(BgmIndexAssignPage), findsNothing);
  });

  testWidgets('one selected thread opens as one thread', (tester) async {
    final forum = BgmEditForum()..answer = _answer;
    final router = await pumpBgmEditRouted(tester, forum);
    await tester.longPress(find.text('[示例字幕组] 示例作品 1002'));
    await tester.pumpAndSettle();
    await tester.tap(_key('bgm-edit-batch-assign'));
    await tester.pumpAndSettle();
    expect(router.state.uri.toString(), '/bgmIndexAssign/1002?fid=10');
    expect(forum.bodiesOf('thread').single['tid'], '1002');
    expect(_key('bgm-assign-skip'), findsNothing);
  });

  testWidgets('from a row: save, skip and the last row', (tester) async {
    final forum = BgmEditForum()..answer = _answer;
    final router = await pumpBgmEditRouted(tester, forum);
    await tester.tap(_key('bgm-edit-assign-1001'));
    await tester.pumpAndSettle();
    expect(router.state.uri.queryParameters, containsPair('next', '1002,1003'));
    expect(forum.bodiesOf('thread').map((e) => e['tid']), ['1001']);

    // Save: the next row's thread, the page still open.
    await tester.tap(_key('bgm-assign-save'));
    await tester.pumpAndSettle();
    expect(forum.bodiesOf('assign').single['tids'], '1001');
    expect(forum.bodiesOf('thread').map((e) => e['tid']), ['1001', '1002']);
    expect(find.byType(BgmIndexAssignPage), findsOneWidget);
    expect(forum.ops.where((op) => op == 'list'), hasLength(1));

    // Skip: the next one, nothing written.
    await tester.tap(_key('bgm-assign-skip'));
    await tester.pumpAndSettle();
    expect(forum.bodiesOf('thread').map((e) => e['tid']), ['1001', '1002', '1003']);
    expect(forum.bodiesOf('assign'), hasLength(1));

    // The last row's save closes the page; the list is read again.
    await tester.tap(_key('bgm-assign-save'));
    await tester.pumpAndSettle();
    expect(forum.bodiesOf('assign').map((e) => e['tids']), ['1001', '1003']);
    expect(find.byType(BgmIndexAssignPage), findsNothing);
    expect(forum.ops.last, 'list');
  });

  testWidgets('from a row: an exclude goes on, a skip on the last row closes', (tester) async {
    final forum = BgmEditForum()..answer = _answer;
    await pumpBgmEditRouted(tester, forum);
    await tester.tap(_key('bgm-edit-assign-1002'));
    await tester.pumpAndSettle();
    await tester.tap(_key('bgm-assign-menu'));
    await tester.pumpAndSettle();
    await tester.tap(_key('bgm-assign-exclude'));
    await tester.pumpAndSettle();
    expect(forum.bodiesOf('assign').single, allOf(containsPair('tids', '1002'), containsPair('sids', '')));
    expect(forum.bodiesOf('thread').map((e) => e['tid']), ['1002', '1003']);

    // The Skip button stays on the last row (a focused one never goes) and closes there.
    expect(_key('bgm-assign-skip'), findsOneWidget);
    await tester.tap(_key('bgm-assign-skip'));
    await tester.pumpAndSettle();
    expect(find.byType(BgmIndexAssignPage), findsNothing);
  });

  testWidgets('from a row: the same-name step closes the page', (tester) async {
    final forum = BgmEditForum()
      ..answer = (op, body) => _answer(
        op,
        body,
        same: [
          {'tid': 1003, 'subject': '[示例字幕组] 示例作品 1003'},
        ],
      );
    await pumpBgmEditRouted(tester, forum);
    await tester.tap(_key('bgm-edit-assign-1001'));
    await tester.pumpAndSettle();
    await tester.tap(_key('bgm-assign-save'));
    await tester.pumpAndSettle();
    await tester.tap(_key('bgm-assign-same-apply'));
    await tester.pumpAndSettle();
    expect(forum.bodiesOf('assign').map((e) => e['tids']), ['1001', '1003']);
    expect(forum.bodiesOf('thread').map((e) => e['tid']), ['1001']);
    expect(find.byType(BgmIndexAssignPage), findsNothing);
    expect(forum.ops.last, 'list');
  });

  testWidgets('opened elsewhere (the wall), no Skip and a save closes', (tester) async {
    final forum = AssignForum();
    final results = <Object?>[];
    await pumpAssignPage(tester, BgmIndexAssignPage(tid: 1001, repository: forum.repository), results: results);
    expect(_key('bgm-assign-skip'), findsNothing);
    await tester.tap(_key('bgm-assign-save'));
    await tester.pumpAndSettle();
    expect(results, [true]);
  });
}
