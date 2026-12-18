/// When the poster wall and the work page of the Bangumi index plugin read the index again, with a fake forum:
///
/// - Another account (a login, a switch): the page starts over for it, the wall of the account before and its rights
///   gone, also when the account changed under a request (no spinner for good) or without the account stream telling
///   (the refresh, the retry of a guest asked to log in).
/// - The index changed through the app ([BgmIndexRepository.changes], a write or an undo pressed after its page
///   closed): the page on top reads it again at once, a page under it once shown again (a wall under a work page
///   takes what the work page read); nothing is read again for a page closed without a change.
/// - A load asked for while one is out runs after it; the work shown gone after an edit goes back to the wall; a
///   summary changed on the work's edit page shows.
library;

import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:talker_flutter/talker_flutter.dart';
import 'package:tsdm_client/features/bgmindex/repository/bgmindex_repository.dart';
import 'package:tsdm_client/features/bgmindex/utils/wall_choices_store.dart';
import 'package:tsdm_client/features/bgmindex/view/bgmindex_wall_page.dart';
import 'package:tsdm_client/features/bgmindex/view/bgmindex_work_page.dart';
import 'package:tsdm_client/features/bgmindex/widgets/wall_controller.dart';
import 'package:tsdm_client/features/bgmindex/widgets/work_summary.dart';
import 'package:tsdm_client/i18n/strings.g.dart';
import 'package:tsdm_client/instance.dart';
import 'package:tsdm_client/shared/models/data_saver_mode.dart';
import 'package:tsdm_client/widgets/failure_view.dart';

import 'fixtures/bgmindex_pages.dart';

Translations get tr => LocaleSettings.instance.currentTranslations;

Finder _poster(Object sid) => find.byKey(ValueKey('bgmindex-poster-$sid'));

const ValueKey<String> _manage = ValueKey('bgmindex-wall-manage');

void main() {
  setUpAll(() async {
    talker = TalkerFlutter.init(settings: TalkerSettings(enabled: false));
    await bgmLoadLocales();
  });

  setUp(() {
    BgmIndexRepository.resetMemory();
    BgmIndexWallMemory.reset();
    // The choices are kept in memory: none of these tests reads or writes the files of a real directory.
    BgmIndexWallMemory.store = BgmIndexWallChoicesStore.memory();
    resetWorkSummaries();
  });

  Future<BgmTestApp> wall(WidgetTester tester, BgmFakeForum forum) async {
    final app = BgmTestApp(forum);
    await app.pump(
      tester,
      (repo) => BgmIndexWallPage(fid: 10, repository: repo, dataSaver: DataSaverMode.always),
    );
    return app;
  }

  group('another account', () {
    testWidgets('switched to: the wall starts over for it, its rights with it, the filters kept', (tester) async {
      final forum = BgmFakeForum(wall: bgmEditorWall);
      final app = await wall(tester, forum);
      expect(find.byKey(_manage), findsOneWidget);
      await tester.enterText(find.byKey(const ValueKey('bgmindex-wall-search')), 'another');
      await tester.pump(const Duration(milliseconds: 200));
      await tester.pumpAndSettle();
      forum.wall = bgmMemberWall;
      app.auth.switchTo(1001);
      await tester.pumpAndSettle();
      expect(forum.walls, 2);
      expect(find.byKey(_manage), findsNothing);
      expect(_poster('unsorted'), findsNothing);
      expect(_poster(5002), findsOneWidget);
      expect(_poster(5001), findsNothing, reason: 'the search kept');
      expect(find.byKey(const ValueKey('bgmindex-active-query')), findsOneWidget);
    });

    testWidgets('changed without the account stream telling: the refresh starts over for it', (tester) async {
      final forum = BgmFakeForum(wall: bgmEditorWall);
      await wall(tester, forum);
      forum
        ..uid = 1001
        ..wall = bgmMemberWall;
      await tester.tap(find.byKey(const ValueKey('bgmindex-wall-refresh')));
      await tester.pumpAndSettle();
      expect(forum.walls, 2);
      expect(find.byKey(_manage), findsNothing);
      expect(_poster('unsorted'), findsNothing);
    });

    testWidgets('changed while the first wall was asked for: no spinner for good', (tester) async {
      late final BgmFakeForum forum;
      forum = BgmFakeForum(
        wall: () {
          // The answer arrives for the account before.
          if (forum.walls == 1) forum.uid = 1001;
          return bgmMemberWall();
        },
      );
      await wall(tester, forum);
      expect(find.byType(CircularProgressIndicator), findsNothing);
      expect(forum.walls, 2);
      expect(_poster(5001), findsOneWidget);
    });

    testWidgets('a guest asked to log in: once logged in, the retry shows the wall', (tester) async {
      final forum = BgmFakeForum(wall: () => (status: 403, data: '{"error":"no_permission","login":true}'))..uid = 0;
      await wall(tester, forum);
      expect(find.byKey(failureLoginKey), findsOneWidget);
      // Logged in elsewhere (another page, a cookie): the wall's repository belongs to the guest.
      forum
        ..uid = 1000
        ..wall = bgmMemberWall;
      await tester.tap(find.byKey(failureRetryKey));
      await tester.pumpAndSettle();
      expect(forum.walls, 2);
      expect(_poster(5001), findsOneWidget);
      expect(find.byKey(failureLoginKey), findsNothing);
    });

    testWidgets('the work page starts over for it: no edit button of the account before', (tester) async {
      BgmIndexWallMemory.manage = true;
      final forum = BgmFakeForum(wall: bgmEditorWall);
      final app = await wall(tester, forum);
      await tester.tap(_poster(5001));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('bgmindex-thread-edit-1001')), findsOneWidget);
      expect(forum.walls, 1);
      forum.wall = bgmMemberWall;
      app.auth.switchTo(1001);
      await tester.pumpAndSettle();
      expect(forum.walls, 2, reason: 'the work page reads the wall for the new account');
      expect(find.byKey(const ValueKey('bgmindex-thread-edit-1001')), findsNothing);
      expect(find.byKey(const ValueKey('bgmindex-work-manage')), findsNothing);
      // The wall under it starts over once shown again.
      await app.back(tester);
      expect(forum.walls, 3);
      expect(find.byKey(_manage), findsNothing);
    });
  });

  group('the index changed', () {
    testWidgets('an undo pressed after its page closed: the page on top reads again, the wall once shown', (
      tester,
    ) async {
      final forum = BgmFakeForum(wall: bgmEditorWall);
      final app = await wall(tester, forum);
      BgmIndexRepository.changes.value++;
      await tester.pumpAndSettle();
      expect(forum.walls, 2, reason: 'the wall on top');
      await tester.tap(_poster(5001));
      await tester.pumpAndSettle();
      expect(forum.walls, 2, reason: 'the work page uses the wall it was given');
      BgmIndexRepository.changes.value++;
      await tester.pumpAndSettle();
      expect(forum.walls, 3, reason: 'the work page on top, not the wall under it');
      await app.back(tester);
      expect(forum.walls, 3, reason: 'the wall shows what the work page read');
      // Back without a change: nothing again.
      await tester.tap(_poster(5001));
      await tester.pumpAndSettle();
      await app.back(tester);
      expect(forum.walls, 3);
    });

    testWidgets('a change while the work page is loading: read again once that load ends', (tester) async {
      Completer<Object?>? held;
      final forum = BgmFakeForum(wall: () => held?.future ?? bgmEditorWall());
      final app = BgmTestApp(forum);
      await app.pump(
        tester,
        (repo) => BgmIndexWorkPage(sid: 5001, fid: 10, repository: repo, dataSaver: DataSaverMode.always),
      );
      expect(forum.walls, 1);
      held = Completer();
      unawaited(tester.state<RefreshIndicatorState>(find.byType(RefreshIndicator)).show());
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
      expect(forum.walls, 2, reason: 'pulled to refresh');
      BgmIndexRepository.changes.value++;
      await tester.pump();
      expect(forum.walls, 2, reason: 'one load at a time');
      final first = held;
      held = null;
      first.complete(bgmEditorWall());
      await tester.pumpAndSettle();
      expect(forum.walls, 3);
    });

    testWidgets('the work gone after an edit (moved as a whole): back to the wall with a message', (tester) async {
      BgmIndexWallMemory.manage = true;
      final forum = BgmFakeForum(wall: bgmEditorWall);
      final app = await wall(tester, forum);
      await tester.tap(_poster(5001));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('bgmindex-work-fix-subject')));
      await tester.pumpAndSettle();
      expect(app.opened.last, '/bgmIndexWorkEdit/5001');
      // Its threads moved to 5002, which the wall now holds alone.
      forum.wall = () {
        final w = bgmEditorWall();
        (w['subjects'] as Map).remove('5001');
        for (final t in (w['threads'] as List).cast<Map<String, dynamic>>()) {
          if ((t['sids'] as List).contains(5001)) t['sids'] = [5002];
        }
        return w;
      };
      BgmIndexRepository.changes.value++;
      await app.back(tester);
      expect(find.text(tr.bgmIndex.work.gone), findsOneWidget);
      expect(app.router.state.uri.toString(), '/');
      expect(find.byType(FailureView), findsNothing);
      expect(_poster(5001), findsNothing);
      expect(_poster(5002), findsOneWidget);
    });

    testWidgets("a summary saved on the work's edit page shows once back", (tester) async {
      BgmIndexWallMemory.manage = true;
      var summary = '旧的简介';
      final forum = BgmFakeForum(
        wall: bgmEditorWall,
        subject: (sid) => (
          status: 200,
          data: jsonEncode({
            'id': sid,
            'summary': {'cn': summary},
          }),
        ),
      );
      final app = await wall(tester, forum);
      await tester.tap(_poster(5001));
      await tester.pumpAndSettle();
      expect(find.text('旧的简介'), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('bgmindex-work-fix-subject')));
      await tester.pumpAndSettle();
      summary = '新的简介';
      BgmIndexRepository.changes.value++;
      await app.back(tester);
      expect(find.text('新的简介'), findsOneWidget);
      expect(find.text('旧的简介'), findsNothing);
    });
  });
}
