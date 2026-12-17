/// The assignment page of the index editor (`mod.js` `D.open` for one thread): what it shows to judge the thread by.
///
/// - `op=thread` is asked once: the first floor (title, author, date, replies, views, text), the works linked now,
///   the names parsed from the title as chips that search, and the candidates with their match and summary.
/// - The works linked now start as the works chosen, as the web page's dialog picks them.
/// - The plugin's `limited` shows Bangumi's limit; a thread without candidates searches its first parsed name.
/// - A thread the member may not edit (`no_thread`) is told with a retry.
/// - The page fits a narrow phone.
library;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:talker_flutter/talker_flutter.dart';
import 'package:tsdm_client/features/bgmindex/repository/bgmindex_repository.dart';
import 'package:tsdm_client/features/bgmindex/view/bgmindex_assign_page.dart';
import 'package:tsdm_client/i18n/strings.g.dart';
import 'package:tsdm_client/instance.dart';
import 'package:tsdm_client/widgets/failure_view.dart';

import 'bgmindex_assign_fakes.dart';

void main() {
  setUpAll(() async {
    talker = TalkerFlutter.init(settings: TalkerSettings(enabled: false));
    await LocaleSettings.setLocale(AppLocale.zhCn);
  });
  setUp(BgmIndexRepository.resetMemory);
  tearDown(() => snackbarKey.currentState?.clearSnackBars());

  testWidgets('the first floor, the links, the parsed names and the candidates', (tester) async {
    final forum = AssignForum();
    await pumpAssignPage(tester, BgmIndexAssignPage(tid: 1001, repository: forum.repository()));
    final tr = assignTr.bgmIndex.assign;

    expect(forum.bodiesOf('thread').single['tid'], '1001');
    expect(forum.bodiesOf('thread').single['formhash'], 'XXXXXXXX');
    expect(find.text('求 示例作品 BD 1080p 资源'), findsOneWidget);
    expect(find.text('Alice · 2026-12-17 · ${tr.stats(replies: 0, views: 1)}'), findsOneWidget);
    expect(find.text('求 示例作品 BD 1080p，有字幕最好。'), findsOneWidget);

    // Linked now, and chosen to start with.
    expect(find.byKey(const ValueKey('bgm-assign-link-5001')), findsOneWidget);
    expect(find.byKey(const ValueKey('bgm-assign-chosen-5001')), findsOneWidget);
    expect(find.text(tr.chosen(n: 1)), findsOneWidget);
    expect(find.text(tr.save(n: 1)), findsOneWidget);

    // The parsed names.
    expect(find.byKey(const ValueKey('bgm-assign-name-0')), findsOneWidget);
    expect(find.widgetWithText(ActionChip, '示例作品'), findsOneWidget);

    // The candidates, with their match and summary; the first is checked.
    expect(find.byKey(const ValueKey('bgm-assign-item-5001')), findsOneWidget);
    expect(find.byKey(const ValueKey('bgm-assign-item-5002')), findsOneWidget);
    expect(find.text(assignTr.bgmIndex.edit.score(score: '0.88')), findsOneWidget);
    expect(find.text(assignTr.bgmIndex.edit.score(score: '0.75')), findsOneWidget);
    expect(find.text('另一段简介…'), findsOneWidget);
    expect(tester.widget<Checkbox>(find.byKey(const ValueKey('bgm-assign-check-5001'))).value, isTrue);
    expect(tester.widget<Checkbox>(find.byKey(const ValueKey('bgm-assign-check-5002'))).value, isFalse);
    expect(find.byKey(const ValueKey('bgm-assign-limited')), findsNothing);

    // Every icon button tells what it does.
    for (final button in tester.widgetList<IconButton>(find.byType(IconButton))) {
      expect(button.tooltip, isNotNull);
    }
    expect(forum.ops.where((op) => op != 'series'), ['thread']);
  });

  testWidgets("Bangumi's limit, and a thread without candidates searching its first name", (tester) async {
    final forum = AssignForum(
      answer: (op, body) => op == 'thread'
          ? (
              status: 200,
              data: {
                ...assignSample('mod_thread.json'),
                'links': <Object?>[],
                'cands': <Object?>[],
                'limited': true,
              },
            )
          : null,
    );
    await pumpAssignPage(tester, BgmIndexAssignPage(tid: 1001, repository: forum.repository()));
    final t = assignTr.bgmIndex;

    expect(find.byKey(const ValueKey('bgm-assign-limited')), findsOneWidget);
    expect(find.text(t.errors.limited), findsWidgets);
    expect(find.text(t.assign.currentNone), findsOneWidget);
    expect(find.byKey(const ValueKey('bgm-assign-none-chosen')), findsOneWidget);
    expect(forum.bodiesOf('search').single['kw'], '求 示例作品 1080p 资源');
    expect(find.text('求 示例作品 1080p 资源'), findsWidgets);
    expect(find.byKey(const ValueKey('bgm-assign-item-5001')), findsOneWidget);
    // Nothing chosen: nothing to save.
    expect(tester.widget<ButtonStyleButton>(find.byKey(const ValueKey('bgm-assign-save'))).onPressed, isNull);
  });

  testWidgets('a thread out of reach is told, with a retry', (tester) async {
    var refuse = true;
    final forum = AssignForum(
      answer: (op, body) => op == 'thread' && refuse ? (status: 403, data: {'error': 'no_thread'}) : null,
    );
    await pumpAssignPage(tester, BgmIndexAssignPage(tid: 1001, repository: forum.repository()));
    expect(find.text(assignTr.bgmIndex.errors.noThread), findsOneWidget);

    refuse = false;
    await tester.tap(find.byKey(failureRetryKey));
    await tester.pumpAndSettle();
    expect(forum.bodiesOf('thread'), hasLength(2));
    expect(find.byKey(const ValueKey('bgm-assign-thread')), findsOneWidget);
  });

  testWidgets('a narrow phone: the page and its search fit', (tester) async {
    final forum = AssignForum();
    await pumpAssignPage(
      tester,
      BgmIndexAssignPage(tid: 1001, repository: forum.repository()),
      size: const Size(320, 640),
    );
    expect(tester.takeException(), isNull);
    await tester.scrollUntilVisible(
      find.byKey(const ValueKey('bgm-assign-sources')),
      200,
      scrollable: find
          .descendant(of: find.byKey(const ValueKey('bgm-assign-list')), matching: find.byType(Scrollable))
          .first,
    );
    await tester.tap(
      find.descendant(
        of: find.byKey(const ValueKey('bgm-assign-sources')),
        matching: find.text(assignTr.bgmIndex.assign.sources.search),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('bgm-assign-limit')), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
