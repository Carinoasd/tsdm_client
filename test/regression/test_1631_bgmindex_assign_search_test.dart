/// The search of the assignment page (`mod.js` `D.search`): a title, a Bangumi id or a link, with the web page's
/// limits 10, 25 (its default), 50 and 100.
///
/// - The search goes out as `op=search` with `kw` and `limit`; changing the limit searches again with it.
/// - A parsed name of the thread fills the search and runs it.
/// - The results are works to choose (cover, names, kind, date, episodes, summary); the plugin's `limited` is told.
/// - An empty search sends nothing and asks for a title; a failed search is told with a retry.
/// - A search answered after the list was changed to another (the candidates) is dropped.
library;

import 'dart:async';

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

  Future<void> openSearch(WidgetTester tester) async {
    await tester.tap(
      find.descendant(
        of: find.byKey(const ValueKey('bgm-assign-sources')),
        matching: find.text(assignTr.bgmIndex.assign.sources.search),
      ),
    );
    await tester.pumpAndSettle();
  }

  testWidgets('an id with a limit of 50, then a limit of 100', (tester) async {
    final forum = AssignForum(
      answer: (op, body) => op == 'search' && body['kw'] == '5003'
          ? (
              status: 200,
              data: {
                'items': [assignItem(5003, cn: '第三部作品')],
                'limited': false,
              },
            )
          : null,
    );
    await pumpAssignPage(tester, BgmIndexAssignPage(tid: 1001, repository: forum.repository));
    final tr = assignTr.bgmIndex.assign;
    await openSearch(tester);
    // The search box starts with the first parsed name, and the tab searches it at the default limit, 25.
    expect(forum.bodiesOf('search').single, containsPair('kw', '求 示例作品 1080p 资源'));
    expect(forum.bodiesOf('search').single['limit'], '25');

    await tester.tap(find.byKey(const ValueKey('bgm-assign-limit')));
    await tester.pumpAndSettle();
    await tester.tap(find.text(tr.limitValue(n: 50)).last);
    await tester.pumpAndSettle();
    expect(forum.bodiesOf('search').last['limit'], '50');

    await tester.enterText(find.byKey(const ValueKey('bgm-assign-query')), '5003');
    await tester.testTextInput.receiveAction(TextInputAction.search);
    await tester.pumpAndSettle();
    expect(forum.bodiesOf('search').last, allOf(containsPair('kw', '5003'), containsPair('limit', '50')));
    expect(find.byKey(const ValueKey('bgm-assign-item-5003')), findsOneWidget);
    expect(find.text('第三部作品'), findsOneWidget);
    expect(find.text('サンプル 5003'), findsOneWidget);
    expect(find.text('TV · 2024-04-05 · ${tr.episodes(n: 12)}'), findsOneWidget);
    expect(find.text('一段示例简介'), findsOneWidget);

    // A link of a subject goes out as typed: the plugin reads its id.
    await tester.enterText(find.byKey(const ValueKey('bgm-assign-query')), 'https://bgm.tv/subject/5003');
    await tester.tap(find.byKey(const ValueKey('bgm-assign-search')));
    await tester.pumpAndSettle();
    expect(forum.bodiesOf('search').last['kw'], 'https://bgm.tv/subject/5003');

    await tester.tap(find.byKey(const ValueKey('bgm-assign-limit')));
    await tester.pumpAndSettle();
    await tester.tap(find.text(tr.limitValue(n: 100)).last);
    await tester.pumpAndSettle();
    expect(forum.bodiesOf('search').last, containsPair('limit', '100'));

    // Choosing a result adds it to the works chosen.
    await tester.enterText(find.byKey(const ValueKey('bgm-assign-query')), '5003');
    await tester.tap(find.byKey(const ValueKey('bgm-assign-search')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('bgm-assign-check-5003')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('bgm-assign-chosen-5003')), findsOneWidget);
    expect(find.text(tr.save(n: 2)), findsOneWidget);
  });

  testWidgets("a parsed name searches; the plugin's limit is told", (tester) async {
    final forum = AssignForum();
    await pumpAssignPage(tester, BgmIndexAssignPage(tid: 1001, repository: forum.repository));
    await tester.tap(find.widgetWithText(ActionChip, '示例作品'));
    await tester.pumpAndSettle();
    expect(forum.bodiesOf('search').single, allOf(containsPair('kw', '示例作品'), containsPair('limit', '25')));
    expect(tester.widget<TextField>(find.byKey(const ValueKey('bgm-assign-query'))).controller!.text, '示例作品');
    // The sample answers limited.
    expect(find.byKey(const ValueKey('bgm-assign-items-limited')), findsOneWidget);
  });

  testWidgets('an empty search sends nothing; a failed one is told with a retry', (tester) async {
    var fail = true;
    final forum = AssignForum(
      answer: (op, body) => op == 'search' && fail ? (status: 500, data: '<html>error</html>') : null,
    );
    await pumpAssignPage(tester, BgmIndexAssignPage(tid: 1001, repository: forum.repository));
    final t = assignTr.bgmIndex;
    await openSearch(tester);
    expect(find.text(t.errors.failed), findsOneWidget);

    fail = false;
    await tester.tap(find.byKey(const ValueKey('bgm-assign-retry')));
    await tester.pumpAndSettle();
    expect(forum.bodiesOf('search'), hasLength(2));
    expect(find.byKey(const ValueKey('bgm-assign-item-5001')), findsOneWidget);

    await tester.enterText(find.byKey(const ValueKey('bgm-assign-query')), '   ');
    await tester.tap(find.byKey(const ValueKey('bgm-assign-search')));
    await tester.pumpAndSettle();
    expect(forum.bodiesOf('search'), hasLength(2));
    expect(find.text(t.assign.searchEmpty), findsOneWidget);
  });

  testWidgets('a slow search does not replace the candidates', (tester) async {
    final slow = Completer<void>();
    final forum = AssignForum(
      answer: (op, body) => op == 'search'
          ? (
              status: 200,
              data: {
                'items': [assignItem(5009, cn: '第九部作品')],
                'limited': false,
              },
            )
          : null,
      hold: (op) => op == 'search' ? slow.future : null,
    );
    await pumpAssignPage(tester, BgmIndexAssignPage(tid: 1001, repository: forum.repository));
    // The search tab searches the first parsed name; its answer is held (a spinner turns: no settling).
    await tester.tap(
      find.descendant(
        of: find.byKey(const ValueKey('bgm-assign-sources')),
        matching: find.text(assignTr.bgmIndex.assign.sources.search),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
    expect(forum.bodiesOf('search'), hasLength(1));
    await tester.tap(
      find.descendant(
        of: find.byKey(const ValueKey('bgm-assign-sources')),
        matching: find.text(assignTr.bgmIndex.assign.sources.candidates),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('bgm-assign-item-5002')), findsOneWidget);

    slow.complete();
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('bgm-assign-item-5002')), findsOneWidget);
    expect(find.byKey(const ValueKey('bgm-assign-item-5009')), findsNothing);
  });
}
