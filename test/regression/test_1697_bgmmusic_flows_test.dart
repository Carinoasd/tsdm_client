/// Walks through the pages of the music index together, as no test of one page can:
///
/// - From the wall to a release, from it to an artist and to a work, and back to the wall: every page shows the
///   wall's index, handed on page to page (the same source), so the index is read once.
/// - An editor goes from the wall to the unsorted threads, to the editor's list and to the assign page of a thread,
///   saves, and goes back down to the wall, which reads the index again once and shows the thread sorted.
/// - The account changes while a release is open over the wall: the release reads the index of the new account at
///   once; the wall under it starts over when it shows again, keeping its search.
/// - The one read after an edit from a release gets no answer (a maintenance page): the release says so and shows
///   what it showed; the wall under it reads again once on top, rather than staying stale.
/// - The only thread of a release is given another release from that release's page: the page follows the thread to
///   it, and back once the edit is undone.
library;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:talker_flutter/talker_flutter.dart';
import 'package:tsdm_client/features/bgmmusic/repository/bgmmusic_mod_repository.dart';
import 'package:tsdm_client/features/bgmmusic/repository/bgmmusic_shared.dart';
import 'package:tsdm_client/features/bgmmusic/view/bgmmusic_artist_page.dart';
import 'package:tsdm_client/features/bgmmusic/view/bgmmusic_assign_page.dart';
import 'package:tsdm_client/features/bgmmusic/view/bgmmusic_edit_page.dart';
import 'package:tsdm_client/features/bgmmusic/view/bgmmusic_release_page.dart';
import 'package:tsdm_client/features/bgmmusic/view/bgmmusic_unsorted_page.dart';
import 'package:tsdm_client/features/bgmmusic/view/bgmmusic_wall_page.dart';
import 'package:tsdm_client/features/bgmmusic/view/bgmmusic_work_page.dart';
import 'package:tsdm_client/features/bgmmusic/widgets/music_index_source.dart';
import 'package:tsdm_client/features/bgmmusic/widgets/music_tiles.dart';
import 'package:tsdm_client/instance.dart';
import 'package:tsdm_client/routes/screen_paths.dart';
import 'package:tsdm_client/shared/models/data_saver_mode.dart';

import 'fixtures/bgmmusic_e_edit.dart';
import 'fixtures/bgmmusic_pages.dart';
import 'fixtures/bgmmusic_r_release.dart';
import 'fixtures/bgmmusic_s_assign.dart';
import 'fixtures/bgmmusic_w_wall.dart';

Finder _key(String key) => find.byKey(ValueKey(key));

/// The number of threads on the wall's card [id].
int _badge(WidgetTester tester, String id) =>
    tester.widget<BgmMusicCover>(find.descendant(of: wallCard(id), matching: find.byType(BgmMusicCover))).badge!;

Future<void> _tap(WidgetTester tester, Finder finder) async {
  await tester.ensureVisible(finder);
  await tester.pumpAndSettle();
  await tester.tap(finder);
  await tester.pumpAndSettle();
}

/// The editor's wall with its first unsorted thread numbered 2002, the thread of the plugin's samples of the editor
/// (`mod_thread.json`); with [sorted] that thread is linked to release 7001, as the plugin answers after the save.
Map<String, dynamic> _editorWall({bool sorted = false}) {
  final wall = musicEditorWall();
  final thread = (wall['threads'] as List).cast<Map<String, dynamic>>().firstWhere((t) => t['id'] == 1010);
  thread['id'] = 2002;
  if (sorted) thread['sids'] = [7001];
  return wall;
}

/// The editor's wall with thread [tid] moved to release [to] when [moved] says so: its release [from] then has no
/// thread left and the plugin leaves it out (api.inc.php lists only releases with threads).
Map<String, dynamic> _wallMoved({required bool moved, required int tid, required int from, required int to}) {
  final wall = musicEditorWall();
  if (!moved) return wall;
  final thread = (wall['threads'] as List).cast<Map<String, dynamic>>().firstWhere((t) => t['id'] == tid);
  thread['sids'] = [to];
  (wall['releases'] as Map).remove('$from');
  return wall;
}

/// The wall of the forum of [app], its manage mode on, with a stand-in assign page whose `save` runs [save] (the
/// write as the plugin carries it out) and closes with `true`, as the real page does after a write.
Future<void> _pumpEditorWall(WidgetTester tester, MusicTestApp app, VoidCallback save) async {
  await app.pump(
    tester,
    (repo) => BgmMusicWallPage(fid: 20, repository: repo, dataSaver: DataSaverMode.always, currentUid: () => 1000),
    currentUid: () => 1000,
    pages: {
      ScreenPaths.bgmMusicAssign: (state) => Scaffold(
        appBar: AppBar(title: const Text('assign')),
        body: Builder(
          builder: (context) => TextButton(
            key: const ValueKey('stand-in-save'),
            onPressed: () {
              save();
              bgmMusicChanges.value++;
              Navigator.of(context).pop(true);
            },
            child: const Text('save'),
          ),
        ),
      ),
    },
  );
  await _tap(tester, wallKey('manage'));
}

void main() {
  setUpAll(() async {
    talker = TalkerFlutter.init(settings: TalkerSettings(enabled: false));
    await musicLoadLocales();
  });
  setUp(() {
    musicReleaseSetUp();
    BgmMusicModRepository.resetMemory();
  });
  tearDown(() {
    musicReleaseTearDown();
    snackbarKey.currentState?.clearSnackBars();
  });

  testWidgets('the wall, a release, its artist and its work, and back: the index read once', (tester) async {
    final forum = MusicFakeForum(wall: musicMemberWall);
    final app = MusicTestApp(forum);
    await pumpWall(tester, app);
    expect(forum.walls, 1);

    await _tap(tester, wallCard('r7002'));
    final release = tester.widget<BgmMusicReleasePage>(find.byType(BgmMusicReleasePage));
    expect(release.sid, 7002);
    final source = release.initialData;
    expect(source, isA<BgmMusicIndexSource>());

    await _tap(tester, _key('bgmmusic-release-artist-9001'));
    final artist = tester.widget<BgmMusicArtistPage>(find.byType(BgmMusicArtistPage));
    expect(artist.aid, 9001);
    expect(artist.initialData, same(source), reason: 'the release page hands on the source it was given');
    await app.back(tester);

    await _tap(tester, _key('bgmmusic-release-work-5003'));
    final work = tester.widget<BgmMusicWorkPage>(find.byType(BgmMusicWorkPage));
    expect(work.sid, 5003);
    expect(work.initialData, same(source));
    await app.back(tester);
    await app.back(tester);

    expect(find.byType(BgmMusicReleasePage), findsNothing);
    expect(wallCard('r7002'), findsOneWidget);
    expect(forum.walls, 1, reason: 'every page showed the index the wall read');
    expect((source! as BgmMusicIndexSource).disposed, isFalse, reason: 'the wall still holds it');
    // Only the details of the release and of the artist, which the index does not have, were asked.
    expect(forum.gets.where((u) => !u.contains('do=list')).map((u) => RegExp(r'do=(\w+)').firstMatch(u)!.group(1)), [
      'release',
      'artist',
    ]);
  });

  testWidgets(
    "an editor: the wall, the unsorted threads, the editor's list, a thread assigned, and back down to the wall",
    (tester) async {
      var sorted = false;
      final forum = MusicFakeForum(wall: () => _editorWall(sorted: sorted));
      final app = MusicTestApp(forum);
      final edit = MusicEditForum(
        answer: (op, body) => switch (op) {
          // The list of unmatched threads: thread 2002 until it is assigned.
          'list' => musicList(
            [
              if (!sorted) musicRow(2002, title: 'Sample Single', artist: 'Alice'),
            ],
            counts: {'unmatched': sorted ? 0 : 1},
          ),
          'thread' || 'search' || 'related' => AssignEditor.defaultAnswer(op, body),
          'assign' => () {
            sorted = true;
            return AssignEditor.defaultAnswer(op, body);
          }(),
          _ => MusicEditForum.defaultAnswer(op, body),
        },
      );
      await app.pump(
        tester,
        (repo) => BgmMusicWallPage(
          fid: 20,
          repository: repo,
          dataSaver: DataSaverMode.always,
          currentUid: () => forum.uid,
        ),
        currentUid: () => forum.uid,
        pages: musicEditRoutes(edit, {
          ScreenPaths.bgmMusicAssign: (state) =>
              BgmMusicAssignPage.fromRoute(state, repository: edit.current, dataSaver: DataSaverMode.always),
        }),
      );
      expect(onCard('unsorted', '2'), findsOneWidget);
      final threadsOf7001 = _badge(tester, 'r7001');

      await _tap(tester, wallCard('unsorted'));
      expect(find.byType(BgmMusicUnsortedPage), findsOneWidget);
      await _tap(tester, _key('bgmmusic-unsorted-editor'));
      final editor = tester.widget<BgmMusicEditPage>(find.byType(BgmMusicEditPage));
      expect(editor.tab, 'unmatched');
      expect(editor.fromWall, isA<BgmMusicIndexSource>(), reason: 'the editor knows the wall under it');
      expect(_key('bgmmusic-edit-row-2002'), findsOneWidget);

      await _tap(tester, _key('bgmmusic-edit-assign-2002'));
      expect(find.byType(BgmMusicAssignPage), findsOneWidget);
      await assignPick(tester, 's7001');
      await _tap(tester, assignKey('save'));
      expect(edit.bodiesOf('assign').single, {'tids': '2002', 'sids': '7001', 'urls': ''});
      expect(find.byType(BgmMusicAssignPage), findsNothing, reason: 'the last thread of the list: the page closed');
      expect(_key('bgmmusic-edit-row-2002'), findsNothing, reason: 'the list was read again');
      expect(forum.walls, 1, reason: 'no page showing the index is on top yet');

      // Back down to the wall it came from, not another wall over the editor.
      await _tap(tester, _key('bgmmusic-edit-wall'));
      expect(find.byType(BgmMusicEditPage), findsNothing);
      expect(find.byType(BgmMusicUnsortedPage), findsNothing);
      expect(find.byType(BgmMusicWallPage), findsOneWidget);
      expect(forum.walls, 2, reason: 'the index changed: read again once, by the wall');
      expect(onCard('unsorted', '1'), findsOneWidget);
      expect(_badge(tester, 'r7001'), threadsOf7001 + 1, reason: "the thread is now the release's");
    },
  );

  testWidgets('the account changes while a release is open over the wall', (tester) async {
    // Account 1000 edits boards 21 and 22; account 1001 is a member.
    late final MusicFakeForum forum;
    forum = MusicFakeForum(wall: () => forum.uid == 1000 ? musicEditorWall() : musicMemberWall());
    final app = MusicTestApp(forum);
    await pumpWall(tester, app);
    await _tap(tester, wallKey('manage'));
    await wallSearch(tester, 'サンプル');
    final cards = wallCards(tester);
    expect(cards, contains('r7002'));

    await _tap(tester, wallCard('r7002'));
    expect(_key('bgmmusic-release-manage'), findsOneWidget);
    expect(_key('bgmmusic-release-fix'), findsOneWidget, reason: 'the manage mode of account 1000');
    final source =
        tester.widget<BgmMusicReleasePage>(find.byType(BgmMusicReleasePage)).initialData! as BgmMusicIndexSource;

    app.auth.switchTo(1001);
    await tester.pumpAndSettle();
    // The release reads the index of 1001 at once and still shows release 7002, without the editor's side.
    expect(forum.walls, 2);
    expect(musicTextOf(tester, 'bgmmusic-release-name'), isNotEmpty);
    expect(tester.widget<BgmMusicReleasePage>(find.byType(BgmMusicReleasePage)).sid, 7002);
    expect(_key('bgmmusic-release-manage'), findsNothing);
    expect(_key('bgmmusic-release-fix'), findsNothing);
    expect(source.disposed, isFalse, reason: 'the wall under it still holds it');

    await app.back(tester);
    // The wall starts over for 1001 once it shows: its own read, no editor's side, the search kept.
    expect(forum.walls, 3);
    expect(source.disposed, isTrue);
    expect(wallKey('manage'), findsNothing);
    expect(wallCard('unsorted'), findsNothing);
    expect(tester.widget<TextField>(wallKey('search')).controller?.text, 'サンプル');
    expect(wallCards(tester), cards.where((c) => c != 'unsorted').toList());
  });

  testWidgets('the read after an edit from a release gets no answer: told, and the wall under it reads again', (
    tester,
  ) async {
    var moved = false;
    var maintenance = false;
    final forum = MusicFakeForum(
      wall: () {
        if (maintenance) {
          maintenance = false;
          return (status: 200, data: '<html>maintenance</html>');
        }
        return _wallMoved(moved: moved, tid: 1002, from: 7002, to: 3000000001);
      },
    );
    final app = MusicTestApp(forum);
    await _pumpEditorWall(tester, app, () {
      moved = true;
      maintenance = true;
    });
    final before = _badge(tester, 'r3000000001');
    await _tap(tester, wallCard('r7002'));
    await _tap(tester, _key('bgmmusic-thread-edit-1002'));
    await _tap(tester, _key('stand-in-save'));

    // The release read once, got a maintenance page: it shows what it showed, and says the read failed.
    expect(forum.walls, 2);
    expect(find.byType(BgmMusicReleasePage), findsOneWidget);
    expect(_key('bgmmusic-release-7002'), findsOneWidget);
    expect(find.text('加载失败'), findsOneWidget);

    // Back on the wall: the edit was never read, so the wall reads it now.
    await app.back(tester);
    expect(forum.walls, 3);
    expect(wallCard('r7002'), findsNothing);
    expect(_badge(tester, 'r3000000001'), before + 1);
  });

  testWidgets("the only thread of a release given another release from the release's page: the page follows it", (
    tester,
  ) async {
    var moved = false;
    final forum = MusicFakeForum(wall: () => _wallMoved(moved: moved, tid: 1004, from: 7004, to: 3000000001));
    final app = MusicTestApp(forum);
    await _pumpEditorWall(tester, app, () => moved = true);
    await _tap(tester, wallCard('r7004'));
    await _tap(tester, _key('bgmmusic-thread-edit-1004'));
    await _tap(tester, _key('stand-in-save'));

    expect(forum.walls, 2);
    expect(_key('bgmmusic-release-missing'), findsNothing);
    expect(_key('bgmmusic-release-3000000001'), findsOneWidget, reason: 'the release the thread is in now');

    // Undone (the message's Undo, after the page closed): back to the release whose thread came back.
    moved = false;
    bgmMusicChanges.value++;
    await tester.pumpAndSettle();
    expect(forum.walls, 3);
    expect(_key('bgmmusic-release-7004'), findsOneWidget);
  });
}
