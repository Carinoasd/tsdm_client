/// The index editor's page (`bgmindex:mod`, the web page's `mod.js` list) as it loads and what it asks for:
///
/// - No configuration on the editor's page: "not an editor", with a way back, and no `op` is sent.
/// - The tabs of `mod.js` (`TABS`), with the counts of the list's answer; the doubt tab's count is its own total. The
///   route's tab opens (`queued` is the queued tab, `log` the log), else the unmatched tab.
/// - The forum selector: all boards first when there are several, the route's forum preselected, the only one when
///   there is one; a change asks the list of that forum from its first page. The search sends its words as `kw`.
/// - Paging by the answer's total and page size.
/// - A row: the title, #tid, the forum when there are several, the parsed names with the seasons and the film, the
///   reasons of a doubt, the best candidate with its score.
/// - An answer that comes after a newer one (a slow search, then another tab) is dropped.
library;

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:talker_flutter/talker_flutter.dart';
import 'package:tsdm_client/features/bgmindex/repository/bgmindex_repository.dart';
import 'package:tsdm_client/i18n/strings.g.dart';
import 'package:tsdm_client/instance.dart';

import 'bgmindex_edit_fakes.dart';

/// The tab whose label starts with [label] (the tab bar adds its position after it).
Finder _tabLabel(String label) => find.bySemanticsLabel(RegExp('^${RegExp.escape(label)}'));

void main() {
  setUpAll(() async {
    talker = TalkerFlutter.init(settings: TalkerSettings(enabled: false));
    await LocaleSettings.setLocale(AppLocale.zhCn);
  });
  setUp(BgmIndexRepository.resetMemory);

  testWidgets('no configuration: not an editor, a way back, no op sent', (tester) async {
    final forum = BgmEditForum(page: '<html><body><div id="messagetext">no</div></body></html>');
    await pumpBgmEdit(tester, forum);
    expect(find.text(bgmTr.bgmIndex.errors.notEditor), findsOneWidget);
    expect(find.byKey(const ValueKey('bgm-edit-back')), findsOneWidget);
    expect(find.byType(TabBar), findsNothing);
    expect(forum.posts, isEmpty);
  });

  testWidgets('the tabs with their counts; the doubt tab counts itself', (tester) async {
    final semantics = tester.ensureSemantics();
    final forum = BgmEditForum()
      ..answer = (op, body) => switch (body['tab']) {
        'doubt' => (
          status: 200,
          data: bgmList([
            bgmRow(1005, doubts: ['分数接近门槛']),
          ], total: 5),
        ),
        _ => BgmEditForum.defaultAnswer(op, body),
      };
    await pumpBgmEdit(tester, forum);
    final tabs = bgmTr.bgmIndex.edit.tabs;
    for (final name in [tabs.unmatched, tabs.doubt, tabs.pending, tabs.matched, tabs.excluded, tabs.log]) {
      expect(find.text(name), findsOneWidget);
    }
    expect(forum.ops, ['list']);
    expect(forum.bodiesOf('list').single, containsPair('tab', 'unmatched'));
    expect(forum.bodiesOf('list').single.containsKey('fid'), isFalse);
    expect(forum.bodiesOf('list').single['page'], '1');
    // The counts of the answer; none for the doubt tab yet.
    final tr = bgmTr.bgmIndex.edit;
    expect(_tabLabel(tr.tabCount(tab: tabs.unmatched, n: 3)), findsOneWidget);
    expect(_tabLabel(tr.tabCount(tab: tabs.pending, n: 2)), findsOneWidget);
    expect(_tabLabel(tr.tabCount(tab: tabs.matched, n: 4)), findsOneWidget);
    expect(_tabLabel(tr.tabCount(tab: tabs.excluded, n: 1)), findsOneWidget);
    expect(find.bySemanticsLabel(RegExp('^${tabs.doubt}，')), findsNothing);

    await tester.tap(find.byKey(const ValueKey('bgm-edit-tab-doubt')));
    await tester.pumpAndSettle();
    expect(forum.bodiesOf('list').last, containsPair('tab', 'doubt'));
    expect(_tabLabel(tr.tabCount(tab: tabs.doubt, n: 5)), findsOneWidget);
    expect(find.text('分数接近门槛'), findsOneWidget);
    expect(find.text(tr.confirmRow), findsOneWidget);

    // Kept on another tab.
    await tester.tap(find.byKey(const ValueKey('bgm-edit-tab-matched')));
    await tester.pumpAndSettle();
    expect(forum.bodiesOf('list').last, containsPair('tab', 'matched'));
    expect(_tabLabel(tr.tabCount(tab: tabs.doubt, n: 5)), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('bgm-edit-tab-log')));
    await tester.pumpAndSettle();
    expect(forum.ops.last, 'log');
    semantics.dispose();
  });

  testWidgets("the route's tab: queued is the queued tab, log the log", (tester) async {
    final forum = BgmEditForum();
    await pumpBgmEdit(tester, forum, tab: 'queued');
    expect(forum.bodiesOf('list').single, containsPair('tab', 'pending'));

    final log = BgmEditForum()
      ..answer = (op, body) => op == 'log' ? (status: 200, data: bgmSample('mod_log.json')) : null;
    await pumpBgmEdit(tester, log, tab: 'log');
    expect(log.ops, ['log']);
  });

  testWidgets('the forum selector and the search reach the list', (tester) async {
    final forum = BgmEditForum();
    await pumpBgmEdit(tester, forum);
    final tr = bgmTr.bgmIndex.edit;
    expect(find.text(tr.allForums), findsOneWidget);
    // Several forums: each row names its own.
    expect(find.textContaining('#1002 · 求助区'), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('bgm-edit-forum')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('求助区').last);
    await tester.pumpAndSettle();
    expect(forum.bodiesOf('list').last, allOf(containsPair('fid', '11'), containsPair('page', '1')));
    // A forum is shown: the poster wall is at hand.
    expect(find.byKey(const ValueKey('bgm-edit-wall')), findsOneWidget);

    await tester.enterText(find.byKey(const ValueKey('bgm-edit-search')), ' 示例 ');
    await tester.testTextInput.receiveAction(TextInputAction.search);
    await tester.pumpAndSettle();
    expect(forum.bodiesOf('list').last, allOf(containsPair('kw', '示例'), containsPair('fid', '11')));

    await tester.tap(find.byTooltip(tr.clearSearch));
    await tester.pumpAndSettle();
    expect(forum.bodiesOf('list').last.containsKey('kw'), isFalse);
  });

  testWidgets("an older tab's answer is dropped", (tester) async {
    // A search on the unmatched tab is slow; meanwhile the excluded tab is opened and answers at once. The search's
    // answer comes last: it must not put the unmatched rows under the excluded tab.
    final slow = Completer<void>();
    final forum = BgmEditForum()
      ..answer = (op, body) => op == 'list'
          ? (status: 200, data: bgmList([if (body['tab'] == 'excluded') bgmRow(2001) else bgmRow(1001)]))
          : BgmEditForum.defaultAnswer(op, body);
    await pumpBgmEdit(tester, forum);
    // Only the search's read is held: the excluded tab's read answers at once.
    forum.hold = (op) => op == 'list' && forum.bodiesOf('list').last['tab'] == 'unmatched' ? slow.future : null;
    await tester.enterText(find.byKey(const ValueKey('bgm-edit-search')), '示例');
    await tester.testTextInput.receiveAction(TextInputAction.search);
    await tester.pump();
    await tester.tap(find.byKey(const ValueKey('bgm-edit-tab-excluded')));
    await tester.pumpAndSettle();
    expect(find.text('[示例字幕组] 示例作品 2001'), findsOneWidget);

    slow.complete();
    await tester.pumpAndSettle();
    expect(forum.bodiesOf('list').map((e) => e['tab']), ['unmatched', 'unmatched', 'excluded']);
    expect(find.text('[示例字幕组] 示例作品 2001'), findsOneWidget);
    expect(find.text('[示例字幕组] 示例作品 1001'), findsNothing);
  });

  testWidgets("the route's forum is preselected; one forum is the only choice", (tester) async {
    final routed = BgmEditForum();
    await pumpBgmEdit(tester, routed, fid: 11);
    expect(routed.bodiesOf('list').single, containsPair('fid', '11'));

    // A forum the member may not edit: all of them.
    final other = BgmEditForum();
    await pumpBgmEdit(tester, other, fid: 99);
    expect(other.bodiesOf('list').single.containsKey('fid'), isFalse);

    final single = BgmEditForum(
      page: bgmEditorPage(
        bgmConf(forums: const [(10, '高清区')]),
      ),
    );
    await pumpBgmEdit(tester, single);
    expect(single.bodiesOf('list').single, containsPair('fid', '10'));
    expect(find.text(bgmTr.bgmIndex.edit.allForums), findsNothing);
    // One forum: the rows do not name it.
    expect(find.textContaining('#1001 · Alice'), findsOneWidget);
  });

  testWidgets('pages by the total', (tester) async {
    final forum = BgmEditForum()..answer = (op, body) => (status: 200, data: bgmList([bgmRow(1001)], total: 65));
    await pumpBgmEdit(tester, forum);
    final tr = bgmTr.bgmIndex.edit;
    expect(find.text(tr.pageOf(page: 1, pages: 3)), findsOneWidget);
    expect(find.text(tr.total(n: 65)), findsOneWidget);
    await tester.tap(find.byTooltip(tr.nextPage));
    await tester.pumpAndSettle();
    expect(forum.bodiesOf('list').last['page'], '2');
    expect(find.text(tr.pageOf(page: 2, pages: 3)), findsOneWidget);
    await tester.tap(find.byTooltip(tr.previousPage));
    await tester.pumpAndSettle();
    expect(forum.bodiesOf('list').last['page'], '1');
    // At the first page the button does nothing.
    final sent = forum.posts.length;
    await tester.tap(find.byTooltip(tr.previousPage));
    await tester.pumpAndSettle();
    expect(forum.posts, hasLength(sent));
  });

  testWidgets('a row: parsed names, seasons, film, doubts, best candidate', (tester) async {
    final forum = BgmEditForum()
      ..answer = (op, body) => (
        status: 200,
        data: bgmList([
          bgmRow(
            1001,
            names: const ['示例作品', '另一名', '第三名'],
            se: const [2, 3],
            movie: true,
            best: bgmItem(5001, cn: '候选作品', score: 0.81),
          ),
          bgmRow(
            1002,
            names: const ['单季'],
            se: const [2, null],
            links: [bgmItem(5002, cn: '已连作品')],
          ),
        ]),
      );
    await pumpBgmEdit(tester, forum);
    final t = bgmTr.bgmIndex;
    expect(find.text('[示例字幕组] 示例作品 1001'), findsOneWidget);
    expect(
      find.text(
        [t.edit.parsed(names: '示例作品 | 另一名'), t.edit.season(range: '2-3'), t.kinds.movie].join(' · '),
      ),
      findsOneWidget,
    );
    expect(find.text([t.edit.parsed(names: '单季'), t.edit.season(range: '2')].join(' · ')), findsOneWidget);
    expect(find.text('候选作品'), findsOneWidget);
    expect(find.text(t.edit.score(score: '0.81')), findsOneWidget);
    expect(find.text(t.edit.bestCandidate), findsOneWidget);
    // A linked row shows its subject, not a candidate.
    expect(find.text('已连作品'), findsOneWidget);
    expect(find.text('TV · 2024'), findsNWidgets(2));
  });

  testWidgets('the doubt count is kept only for the forum, the search and no write since', (tester) async {
    final semantics = tester.ensureSemantics();
    final forum = BgmEditForum()
      ..answer = (op, body) => switch ((op, body['tab'], body['fid'], body['kw'])) {
        ('list', 'doubt', null, null) => (
          status: 200,
          data: bgmList([
            bgmRow(1005, doubts: ['x']),
          ], total: 5),
        ),
        ('list', 'doubt', '11', null) => (
          status: 200,
          data: bgmList([
            bgmRow(1006, doubts: ['x']),
          ], total: 2),
        ),
        _ => BgmEditForum.defaultAnswer(op, body),
      };
    final tabs = bgmTr.bgmIndex.edit.tabs;
    final tr = bgmTr.bgmIndex.edit;
    Finder doubtCount() => find.bySemanticsLabel(RegExp('^${RegExp.escape(tabs.doubt)}，'));
    Future<void> tab(String name) async {
      await tester.tap(find.byKey(ValueKey('bgm-edit-tab-$name')));
      await tester.pumpAndSettle();
    }

    // Another forum: the count of all forums is not this forum's.
    await pumpBgmEdit(tester, forum, tab: 'doubt');
    expect(_tabLabel(tr.tabCount(tab: tabs.doubt, n: 5)), findsOneWidget);
    await tab('unmatched');
    expect(_tabLabel(tr.tabCount(tab: tabs.doubt, n: 5)), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('bgm-edit-forum')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('求助区').last);
    await tester.pumpAndSettle();
    expect(forum.bodiesOf('list').last, containsPair('fid', '11'));
    expect(doubtCount(), findsNothing);
    // Read again for this forum: its own figure.
    await tab('doubt');
    expect(_tabLabel(tr.tabCount(tab: tabs.doubt, n: 2)), findsOneWidget);

    // A search counts other threads.
    await tab('unmatched');
    expect(_tabLabel(tr.tabCount(tab: tabs.doubt, n: 2)), findsOneWidget);
    await tester.enterText(find.byKey(const ValueKey('bgm-edit-search')), '示例');
    await tester.testTextInput.receiveAction(TextInputAction.search);
    await tester.pumpAndSettle();
    expect(doubtCount(), findsNothing);
    await tester.tap(find.byTooltip(tr.clearSearch));
    await tester.pumpAndSettle();
    expect(doubtCount(), findsNothing);

    // A write may move threads into or out of the doubt tab.
    await tab('doubt');
    await tab('unmatched');
    expect(_tabLabel(tr.tabCount(tab: tabs.doubt, n: 2)), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('bgm-edit-exclude-1001')));
    await tester.pumpAndSettle();
    expect(forum.ops.last, 'list');
    expect(doubtCount(), findsNothing);
    semantics.dispose();
  });
}
