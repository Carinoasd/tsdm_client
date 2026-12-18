/// After an edit made from a work page, the work page reads the whole wall once (`do=list`, up to 5000 threads) and
/// gives that read to the wall it was opened from as soon as it starts (`BgmIndexWorkData.onRead`): going back shows it
/// without downloading the wall a second time, waiting for it when it is still out.
///
/// The wall takes only the answer to its own question, asked since the last change through the app: not one of
/// another account (a work page starts over for a new account at once, the wall under it only once shown), forum or
/// thread type, nor one asked before a later change; nor any while another account is logged in than the wall's (a
/// cookie changed without the account stream telling). It reads the wall itself then, as before, and so it does when
/// the work page's read brought no wall. A load of its own still out when it takes one was asked earlier: its answer
/// is dropped; a refresh while it waits drops the work page's.
library;

import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:talker_flutter/talker_flutter.dart';
import 'package:tsdm_client/features/bgmindex/models/bgmindex.dart';
import 'package:tsdm_client/features/bgmindex/repository/bgmindex_repository.dart';
import 'package:tsdm_client/features/bgmindex/utils/wall_choices_store.dart';
import 'package:tsdm_client/features/bgmindex/utils/wall_logic.dart';
import 'package:tsdm_client/features/bgmindex/view/bgmindex_wall_page.dart';
import 'package:tsdm_client/features/bgmindex/widgets/wall_controller.dart';
import 'package:tsdm_client/features/bgmindex/widgets/work_summary.dart';
import 'package:tsdm_client/instance.dart';
import 'package:tsdm_client/shared/models/data_saver_mode.dart';

import 'fixtures/bgmindex_pages.dart';

Finder _poster(Object sid) => find.byKey(ValueKey('bgmindex-poster-$sid'));

/// The editor's wall after an edit: work 5003 gone, its thread moved to 5002 alone.
Map<String, dynamic> _edited() {
  final wall = bgmEditorWall();
  (wall['subjects'] as Map).remove('5003');
  for (final t in (wall['threads'] as List).cast<Map<String, dynamic>>()) {
    if ((t['sids'] as List).contains(5003)) t['sids'] = [5002];
  }
  return wall;
}

BgmIndexWallIndex _index(Map<String, dynamic> wall) => BgmIndexWallIndex(decodeBgmIndexWall(jsonEncode(wall))!);

void main() {
  setUpAll(() async {
    talker = TalkerFlutter.init(settings: TalkerSettings(enabled: false));
    await bgmLoadLocales();
  });

  setUp(() {
    BgmIndexRepository.resetMemory();
    BgmIndexWallMemory.reset();
    BgmIndexWallMemory.store = BgmIndexWallChoicesStore.memory();
    resetWorkSummaries();
    BgmIndexWallMemory.manage = true;
  });

  group('the pages', () {
    /// The wall of forum 10, work 5001 opened from it, and the work's edit page (a stand-in) opened from that.
    Future<BgmTestApp> editFromWork(WidgetTester tester, BgmFakeForum forum) async {
      final app = BgmTestApp(forum);
      await app.pump(tester, (repo) => BgmIndexWallPage(fid: 10, repository: repo, dataSaver: DataSaverMode.always));
      expect(_poster(5003), findsOneWidget);
      await tester.tap(_poster(5001));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('bgmindex-work-fix-subject')));
      await tester.pumpAndSettle();
      expect(app.opened.last, '/bgmIndexWorkEdit/5001');
      return app;
    }

    /// Back one page while a read is out (the progress bar never settles).
    Future<void> backWhileLoading(WidgetTester tester, BgmTestApp app) async {
      app.router.pop();
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
    }

    testWidgets('an edit made from a work page: one download, the wall shows it once back', (tester) async {
      final forum = BgmFakeForum(wall: bgmEditorWall);
      final app = await editFromWork(tester, forum);
      expect(forum.walls, 1);
      // Saved there.
      forum.wall = _edited;
      BgmIndexRepository.changes.value++;
      await app.back(tester);
      expect(forum.walls, 2, reason: 'the work page reads the wall');

      await app.back(tester);
      expect(forum.walls, 2, reason: 'the wall takes what the work page read');
      expect(find.byType(BgmIndexWallPage), findsOneWidget);
      expect(_poster(5003), findsNothing, reason: 'the wall shown is the one read after the edit');
      expect(_poster(5002), findsOneWidget);
      // Back without a change: still nothing read.
      await tester.tap(_poster(5001));
      await tester.pumpAndSettle();
      await app.back(tester);
      expect(forum.walls, 2);
    });

    testWidgets('back before the work page read the wall: the wall waits for that read, one download', (tester) async {
      final forum = BgmFakeForum(wall: bgmEditorWall);
      final app = await editFromWork(tester, forum);
      final held = Completer<Object?>();
      forum.wall = () => held.future;
      BgmIndexRepository.changes.value++;
      await backWhileLoading(tester, app);
      expect(forum.walls, 2, reason: 'the work page reads the wall');
      // Back again at once, before the answer came.
      await backWhileLoading(tester, app);
      expect(find.byType(BgmIndexWallPage), findsOneWidget);
      expect(forum.walls, 2, reason: 'the wall waits for the read still out');

      held.complete(_edited());
      await tester.pumpAndSettle();
      expect(forum.walls, 2);
      expect(_poster(5003), findsNothing);
      expect(_poster(5002), findsOneWidget);
    });

    testWidgets('a change after the work page read the wall: the wall reads it itself', (tester) async {
      final forum = BgmFakeForum(wall: bgmEditorWall);
      final app = await editFromWork(tester, forum);
      BgmIndexRepository.changes.value++;
      await app.back(tester);
      expect(forum.walls, 2);
      // Another save on the edit page, then straight down to the wall: the work page does not show (nor read) again.
      await tester.tap(find.byKey(const ValueKey('bgmindex-work-fix-subject')));
      await tester.pumpAndSettle();
      forum.wall = _edited;
      BgmIndexRepository.changes.value++;
      app.router.routerDelegate.navigatorKey.currentState!.popUntil((route) => route.isFirst);
      await tester.pumpAndSettle();
      expect(forum.walls, 3, reason: 'what the work page read is older than the last change');
      expect(_poster(5003), findsNothing);
    });

    testWidgets('the account changed under the work page: the wall starts over for the new account', (tester) async {
      final forum = BgmFakeForum(wall: bgmEditorWall);
      final app = BgmTestApp(forum);
      await app.pump(tester, (repo) => BgmIndexWallPage(fid: 10, repository: repo, dataSaver: DataSaverMode.always));
      await tester.tap(_poster(5001));
      await tester.pumpAndSettle();
      // Logged in as another member without the account stream telling (a cookie changed): the work page finds it on
      // its next load (an undo pressed elsewhere) and starts over for that member, who edits nothing.
      forum
        ..uid = 1001
        ..wall = bgmMemberWall;
      BgmIndexRepository.changes.value++;
      await tester.pumpAndSettle();
      expect(forum.walls, 2, reason: 'the work page reads the wall of the new account');
      expect(find.byKey(const ValueKey('bgmindex-work-manage')), findsNothing);

      await app.back(tester);
      expect(forum.walls, 3, reason: 'the wall of the account before starts over and reads its own');
      expect(find.byKey(const ValueKey('bgmindex-wall-manage')), findsNothing);
      expect(_poster('unsorted'), findsNothing);
    });

    testWidgets("changed and changed back while the work page was on top: the wall does not take the other's read", (
      tester,
    ) async {
      final forum = BgmFakeForum(wall: bgmEditorWall);
      final app = BgmTestApp(forum);
      await app.pump(tester, (repo) => BgmIndexWallPage(fid: 10, repository: repo, dataSaver: DataSaverMode.always));
      await tester.tap(_poster(5001));
      await tester.pumpAndSettle();
      // Another member for a while, unannounced: the work page starts over for them and reads their wall.
      forum
        ..uid = 1001
        ..wall = bgmMemberWall;
      BgmIndexRepository.changes.value++;
      await tester.pumpAndSettle();
      expect(forum.walls, 2);
      expect(find.byKey(const ValueKey('bgmindex-work-manage')), findsNothing);
      // The editor again, unannounced: the wall's own account is the one logged in when it shows.
      forum
        ..uid = 1000
        ..wall = bgmEditorWall;

      await app.back(tester);
      expect(forum.walls, 3, reason: "the member's wall the work page read is not this wall's: it reads its own");
      expect(find.byKey(const ValueKey('bgmindex-wall-manage')), findsOneWidget);
      expect(_poster('unsorted'), findsOneWidget);
    });

    testWidgets('the account changed after the work page read the wall: the wall starts over for it', (tester) async {
      final forum = BgmFakeForum(wall: bgmEditorWall);
      final app = await editFromWork(tester, forum);
      forum.wall = _edited;
      BgmIndexRepository.changes.value++;
      await app.back(tester);
      expect(forum.walls, 2);
      // Another member logged in now, without the account stream telling (a cookie changed).
      forum
        ..uid = 1001
        ..wall = bgmMemberWall;

      await app.back(tester);
      expect(forum.walls, 3, reason: "not the editor's wall the work page read: the member's, read for them");
      expect(find.byKey(const ValueKey('bgmindex-wall-manage')), findsNothing);
      expect(_poster('unsorted'), findsNothing);
    });
  });

  group('the wall controller', () {
    late BgmFakeForum forum;
    late BgmIndexWallController wall;
    late int restarts;

    setUp(() async {
      restarts = 0;
      forum = BgmFakeForum(wall: bgmEditorWall);
      wall = BgmIndexWallController(
        repository: forum.repo(),
        fid: 10,
        dataSaver: DataSaverMode.always,
        onAccountChanged: () => restarts++,
      );
      addTearDown(wall.dispose);
      await wall.load();
      expect(forum.walls, 1);
    });

    /// A wall a work page reads for account [uid], forum [fid] and type [typeId], asked for now; [index] its answer
    /// (one already read by default).
    BgmIndexWallRead read({int uid = 1000, int fid = 10, int? typeId, Future<BgmIndexWallIndex?>? index}) =>
        BgmIndexWallRead(
          uid: uid,
          fid: fid,
          typeId: typeId,
          askedAt: BgmIndexRepository.changes.value,
          index: index ?? Future.value(_index(_edited())),
        );

    test('its own question, asked since the last change: shown, nothing read', () async {
      BgmIndexRepository.changes.value++;
      final shown = _index(_edited());
      wall
        ..offer(read(index: Future.value(shown)))
        ..reloadIfChanged();
      await pumpEventQueue();
      expect(forum.walls, 1);
      expect(wall.index, same(shown));
      expect(wall.readAt, BgmIndexRepository.changes.value);
      expect(wall.loading, isFalse);
      // Taken once: nothing changed since, nothing read.
      wall.reloadIfChanged();
      await pumpEventQueue();
      expect(forum.walls, 1);
    });

    test('still out: waited for, then shown, nothing read', () async {
      BgmIndexRepository.changes.value++;
      final pending = Completer<BgmIndexWallIndex?>();
      wall
        ..offer(read(index: pending.future))
        ..reloadIfChanged();
      await pumpEventQueue();
      expect(wall.loading, isTrue);
      final shown = _index(_edited());
      pending.complete(shown);
      await pumpEventQueue();
      expect(wall.index, same(shown));
      expect(wall.loading, isFalse);
      expect(forum.walls, 1);
    });

    for (final (name, uid, fid, typeId) in [
      ('another account', 1001, 10, null),
      ('another forum', 1000, 11, null),
      ('another thread type', 1000, 10, 5),
    ]) {
      test('$name: read again', () async {
        BgmIndexRepository.changes.value++;
        final shown = _index(_edited());
        wall
          ..offer(read(uid: uid, fid: fid, typeId: typeId, index: Future.value(shown)))
          ..reloadIfChanged();
        await pumpEventQueue();
        expect(forum.walls, 2);
        expect(wall.index, isNot(same(shown)));
      });
    }

    test('asked before a later change: read again', () async {
      BgmIndexRepository.changes.value++;
      final shown = _index(_edited());
      wall.offer(read(index: Future.value(shown)));
      BgmIndexRepository.changes.value++;
      wall.reloadIfChanged();
      await pumpEventQueue();
      expect(forum.walls, 2);
      expect(wall.index, isNot(same(shown)));
    });

    test('no wall came for the work page: read again', () async {
      BgmIndexRepository.changes.value++;
      wall
        ..offer(read(index: Future.value()))
        ..reloadIfChanged();
      await pumpEventQueue();
      expect(forum.walls, 2);
      expect(wall.loading, isFalse);
    });

    test('another account logged in since, unannounced: not taken, the wall starts over', () async {
      BgmIndexRepository.changes.value++;
      final shown = _index(_edited());
      wall.offer(read(index: Future.value(shown)));
      forum.uid = 1001;
      wall.reloadIfChanged();
      await pumpEventQueue();
      expect(restarts, 1);
      expect(wall.index, isNot(same(shown)));
    });

    test('another account logged in while waiting, unannounced: not taken, the wall starts over', () async {
      BgmIndexRepository.changes.value++;
      final pending = Completer<BgmIndexWallIndex?>();
      wall
        ..offer(read(index: pending.future))
        ..reloadIfChanged();
      await pumpEventQueue();
      forum.uid = 1001;
      final shown = _index(_edited());
      pending.complete(shown);
      await pumpEventQueue();
      expect(restarts, 1);
      expect(wall.index, isNot(same(shown)));
    });

    test('a load of its own still out when one is taken: its answer is dropped', () async {
      final held = Completer<Object?>();
      forum.wall = () => held.future;
      unawaited(wall.load());
      await pumpEventQueue();
      expect(wall.loading, isTrue);
      BgmIndexRepository.changes.value++;
      final shown = _index(_edited());
      wall
        ..offer(read(index: Future.value(shown)))
        ..reloadIfChanged();
      await pumpEventQueue();
      expect(wall.loading, isFalse);
      expect(wall.index, same(shown));
      held.complete(bgmEditorWall());
      await pumpEventQueue();
      expect(wall.index, same(shown), reason: 'the answer of the older load is dropped');
      expect(wall.loading, isFalse);
    });

    test("a refresh while waiting: the work page's answer is dropped", () async {
      BgmIndexRepository.changes.value++;
      final pending = Completer<BgmIndexWallIndex?>();
      wall
        ..offer(read(index: pending.future))
        ..reloadIfChanged();
      await wall.load();
      expect(forum.walls, 2);
      final own = wall.index;
      pending.complete(_index(_edited()));
      await pumpEventQueue();
      expect(wall.index, same(own));
      expect(wall.loading, isFalse);
    });

    test('closed: an offer does not throw', () {
      final closed = BgmIndexWallController(repository: forum.repo(), fid: 10, dataSaver: DataSaverMode.always)
        ..dispose();
      expect(() => closed.offer(read()), returnsNormally);
    });
  });
}
