/// The editor's pages and the index changing under them:
///
/// - The list reads its tab again when the index changed (`BgmIndexRepository.changes`): a save on the assignment
///   page, an undo pressed after that page closed, a write of another page; once when it shows again, and not at all
///   when nothing was written.
/// - Opened from a poster wall, its link back to the wall pops back to that wall.
/// - Another account: the list, the assignment page and a work's page are built afresh for it (the tab and the thread
///   shown stay); a load refused for it shows a failure rather than an endless spinner; a write cut short says so.
library;

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:talker_flutter/talker_flutter.dart';
import 'package:tsdm_client/features/bgmindex/repository/bgmindex_repository.dart';
import 'package:tsdm_client/features/bgmindex/view/bgmindex_assign_page.dart';
import 'package:tsdm_client/features/bgmindex/view/bgmindex_work_edit_page.dart';
import 'package:tsdm_client/features/bgmindex/widgets/bgmindex_shared.dart';
import 'package:tsdm_client/i18n/strings.g.dart';
import 'package:tsdm_client/instance.dart';
import 'package:tsdm_client/routes/screen_paths.dart';
import 'package:tsdm_client/widgets/failure_view.dart';

import 'bgmindex_assign_fakes.dart';
import 'bgmindex_edit_fakes.dart';

Finder _key(String key) => find.byKey(ValueKey(key));

/// The editor's three threads; every other `op` as the assignment page's fake answers it.
BgmIndexHttp? _answer(String op, Map<String, String> body) => switch (op) {
  'list' => BgmEditForum.defaultAnswer(op, body),
  _ => AssignForum.defaultAnswer(op, body),
};

int _lists(BgmEditForum forum) => forum.bodiesOf('list').length;

void main() {
  setUpAll(() async {
    talker = TalkerFlutter.init(settings: TalkerSettings(enabled: false));
    await LocaleSettings.setLocale(AppLocale.zhCn);
  });
  setUp(BgmIndexRepository.resetMemory);
  tearDown(() => snackbarKey.currentState?.clearSnackBars());

  group('the list follows the index', () {
    testWidgets('an undo pressed after the assignment page closed', (tester) async {
      final forum = BgmEditForum()..answer = _answer;
      await pumpBgmEditRouted(tester, forum);
      await tester.tap(_key('bgm-edit-assign-1003'));
      await tester.pumpAndSettle();
      await tester.tap(_key('bgm-assign-save'));
      await tester.pumpAndSettle();
      expect(find.byType(BgmIndexAssignPage), findsNothing);
      expect(_lists(forum), 2);

      await tester.tap(find.text(bgmTr.bgmIndex.actions.undo));
      await tester.pumpAndSettle();
      expect(forum.ops.sublist(forum.ops.length - 2), ['undo', 'list']);
      expect(_lists(forum), 3);
    });

    testWidgets('nothing written there: nothing read again', (tester) async {
      final forum = BgmEditForum()..answer = _answer;
      final router = await pumpBgmEditRouted(tester, forum);
      await tester.tap(_key('bgm-edit-assign-1001'));
      await tester.pumpAndSettle();
      router.pop();
      await tester.pumpAndSettle();
      expect(_lists(forum), 1);
    });

    testWidgets('changes while covered: read once when it shows; at once when on top', (tester) async {
      final forum = BgmEditForum()..answer = _answer;
      final router = await pumpBgmEditRouted(tester, forum);
      await tester.tap(_key('bgm-edit-assign-1001'));
      await tester.pumpAndSettle();
      BgmIndexRepository.changes.value++;
      BgmIndexRepository.changes.value++;
      await tester.pumpAndSettle();
      expect(_lists(forum), 1);
      router.pop();
      await tester.pumpAndSettle();
      expect(_lists(forum), 2);

      BgmIndexRepository.changes.value++;
      await tester.pumpAndSettle();
      expect(_lists(forum), 3);
    });
  });

  group('the link back to the wall', () {
    Widget wall(BuildContext context, int fid) => Scaffold(
      body: TextButton(
        key: const ValueKey('open-editor'),
        onPressed: () async => context.pushNamed(
          ScreenPaths.bgmIndexEdit,
          queryParameters: {'fid': '10'},
          extra: BgmIndexFromWall(fid, route: ModalRoute.of(context)),
        ),
        child: const Text('the wall below'),
      ),
    );

    testWidgets("opened from this forum's wall: back to it", (tester) async {
      final forum = BgmEditForum()..answer = _answer;
      await pumpBgmEditRouted(tester, forum, home: (context) => wall(context, 10));
      await tester.tap(_key('open-editor'));
      await tester.pumpAndSettle();
      await tester.tap(_key('bgm-edit-wall'));
      await tester.pumpAndSettle();
      expect(find.text('the wall below'), findsOneWidget);
      expect(find.text('wall 10'), findsNothing);
    });

    testWidgets('another forum shown: a wall of it', (tester) async {
      final forum = BgmEditForum()..answer = _answer;
      await pumpBgmEditRouted(tester, forum, home: (context) => wall(context, 11));
      await tester.tap(_key('open-editor'));
      await tester.pumpAndSettle();
      await tester.tap(_key('bgm-edit-wall'));
      await tester.pumpAndSettle();
      expect(find.text('wall 10'), findsOneWidget);
    });
  });

  group('another account', () {
    testWidgets('the list is read again for it, on the same tab', (tester) async {
      final accounts = BgmAccounts();
      final forum = BgmEditForum()..answer = _answer;
      await pumpBgmEdit(tester, forum, tab: 'excluded', accounts: accounts);
      expect(forum.bodiesOf('list').single['tab'], 'excluded');

      forum.uid = 1001;
      accounts.switchTo(1001);
      await tester.pumpAndSettle();
      expect(forum.gets, hasLength(2));
      expect(forum.bodiesOf('list'), hasLength(2));
      expect(forum.bodiesOf('list').last['tab'], 'excluded');
      expect(_key('bgm-edit-row-1001'), findsOneWidget);
    });

    testWidgets('a write cut short says so', (tester) async {
      final forum = BgmEditForum()..answer = _answer;
      await pumpBgmEdit(tester, forum);
      // The account changed; the page has not heard of it yet.
      forum.uid = 1001;
      await tester.tap(_key('bgm-edit-exclude-1001'));
      await tester.pumpAndSettle();
      expect(forum.bodiesOf('exclude'), isEmpty);
      expect(bgmSnackText(tester), bgmTr.general.accountChangedRetry);
    });

    testWidgets('the configuration refused for it: a failure, no spinner', (tester) async {
      final page = Completer<void>();
      final forum = BgmEditForum()
        ..answer = _answer
        ..holdPage = (() => page.future);
      await pumpBgmEdit(tester, forum, settle: false);
      forum.uid = 1001;
      page.complete();
      await tester.pumpAndSettle();
      expect(find.byType(FailureView), findsOneWidget);
      expect(find.byType(CircularProgressIndicator), findsNothing);
    });

    testWidgets('the assignment page: the thread read again for it; a save cut short says so', (tester) async {
      final accounts = BgmAccounts();
      final forum = AssignForum();
      await pumpAssignPage(
        tester,
        BgmIndexAssignPage(tid: 1002, repository: forum.repository),
        accounts: accounts,
      );
      expect(forum.bodiesOf('thread').single['tid'], '1002');
      forum.uid = 1001;
      await tester.tap(_key('bgm-assign-save'));
      await tester.pumpAndSettle();
      expect(forum.bodiesOf('assign'), isEmpty);
      expect(assignSnackText(tester), assignTr.general.accountChangedRetry);

      accounts.switchTo(1001);
      await tester.pumpAndSettle();
      expect(forum.bodiesOf('thread').map((e) => e['tid']), ['1002', '1002']);
      await tester.tap(_key('bgm-assign-save'));
      await tester.pumpAndSettle();
      expect(forum.bodiesOf('assign').single['tids'], '1002');
    });

    testWidgets('the assignment page: a thread refused for it shows a failure', (tester) async {
      final thread = Completer<void>();
      final forum = AssignForum(hold: (op) => op == 'thread' ? thread.future : null);
      await pumpAssignPage(tester, BgmIndexAssignPage(tid: 1001, repository: forum.repository), settle: false);
      forum.uid = 1001;
      thread.complete();
      await tester.pumpAndSettle();
      expect(find.byType(FailureView), findsOneWidget);
      expect(find.byType(CircularProgressIndicator), findsNothing);
    });

    testWidgets("a work's page: a save cut short says so; read again for the new account", (tester) async {
      final accounts = BgmAccounts();
      final forum = AssignForum();
      await pumpAssignPage(
        tester,
        BgmIndexWorkEditPage(sid: 5001, repository: forum.repository),
        accounts: accounts,
      );
      await tester.enterText(_key('bgm-work-field-name_tw'), '示例名稱');
      forum.uid = 1001;
      await tester.tap(_key('bgm-work-save'));
      await tester.pumpAndSettle();
      expect(forum.bodiesOf('override'), isEmpty);
      expect(assignSnackText(tester), assignTr.general.accountChangedRetry);

      accounts.switchTo(1001);
      await tester.pumpAndSettle();
      expect(forum.bodiesOf('subject'), hasLength(2));
    });
  });
}
