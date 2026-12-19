/// The page of the threads of the music boards linked to no release (music.js `open('u')`), and the layout of the
/// artist, work and unsorted pages:
///
/// - The threads, newest first, with their number; each opens its thread.
/// - Every thread of a board the member edits has its edit button whatever the manage mode (the page exists only to
///   sort them); the app bar's button opens the editor's list of unmatched threads. The threads still queued for
///   matching, counted here but listed under the editor's Queued tab, are said.
/// - Nothing to sort (an editor who sorted everything, a member who edits nothing and opened the link): a plain line
///   with a way to the wall, never a failure.
/// - Nothing overflows on a small phone with large text in the three languages with long names, nor in a wide window.
library;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tsdm_client/features/bgmmusic/repository/bgmmusic_repository.dart';
import 'package:tsdm_client/features/bgmmusic/utils/music_choices_store.dart';
import 'package:tsdm_client/features/bgmmusic/view/bgmmusic_artist_page.dart';
import 'package:tsdm_client/features/bgmmusic/view/bgmmusic_unsorted_page.dart';
import 'package:tsdm_client/features/bgmmusic/view/bgmmusic_work_page.dart';
import 'package:tsdm_client/features/bgmmusic/widgets/music_index_source.dart';
import 'package:tsdm_client/i18n/strings.g.dart';
import 'package:tsdm_client/routes/screen_paths.dart';
import 'package:tsdm_client/shared/models/data_saver_mode.dart';
import 'package:tsdm_client/widgets/failure_view.dart';

import 'fixtures/bgmmusic_p_pages.dart';
import 'fixtures/bgmmusic_pages.dart';

void main() {
  musicPagesSetUp();

  late MusicFakeForum forum;
  late MusicTestApp app;

  Future<void> show(
    WidgetTester tester, {
    Map<String, dynamic> Function() wall = musicEditorWall,
    int? fid = 20,
    AppLocale locale = AppLocale.zhCn,
  }) async {
    forum = MusicFakeForum(wall: wall);
    app = MusicTestApp(forum);
    await app.pump(
      tester,
      (repo) => BgmMusicUnsortedPage(
        fid: fid,
        repository: repo,
        dataSaver: DataSaverMode.always,
        currentUid: () => forum.uid,
      ),
      locale: locale,
      currentUid: () => forum.uid,
    );
  }

  const editor = ValueKey('bgmmusic-unsorted-editor');
  const empty = ValueKey('bgmmusic-unsorted-empty');

  group('the list', () {
    testWidgets('the unsorted threads only, newest first, with their number', (tester) async {
      await show(tester);
      expect(find.descendant(of: find.byType(AppBar), matching: find.text('未归类')), findsOneWidget);
      expect(musicTextOf(tester, 'bgmmusic-unsorted-sub'), '暂未匹配到条目的帖子');
      // Not "related threads": these are related to nothing.
      expect(musicTextOf(tester, 'bgmmusic-unsorted-title'), '帖子（2）');
      // The count holds the threads still queued for matching too, which the editor's Unmatched tab does not list:
      // said, with where they are (the sample editor wall has 2 queued).
      expect(musicTextOf(tester, 'bgmmusic-unsorted-pending'), '包括 2 个排队匹配中的帖子，它们在修正页的「排队中」，不在「未匹配」');
      // The plugin sends 1011 last though it is the older one; 1010 was posted two days after the sample's threads.
      expect(musicThreadsShown(tester), [1010, 1011]);
      await tester.pumpWidget(const SizedBox());
      await show(
        tester,
        wall: () {
          final w = musicEditorWall();
          for (final t in (w['threads'] as List).cast<Map<String, dynamic>>()) {
            if (t['id'] == 1011) t['d'] = 1800000000;
          }
          return w;
        },
      );
      expect(musicThreadsShown(tester), [1011, 1010]);
      await tester.pumpWidget(const SizedBox());
      // Nothing queued: no note.
      await show(tester, wall: () => musicEditorWall()..['pending'] = 0);
      expect(find.byKey(const ValueKey('bgmmusic-unsorted-pending')), findsNothing);
    });

    testWidgets('a pull reads the index again', (tester) async {
      await show(tester);
      expect(forum.walls, 1);
      await musicPull(tester, find.byKey(const ValueKey('bgmmusic-unsorted-list')));
      expect(forum.walls, 2);
    });

    testWidgets('a thread opens the thread page', (tester) async {
      await show(tester);
      await tester.tap(find.byKey(const ValueKey('bgmmusic-thread-1011')));
      await tester.pumpAndSettle();
      expect(app.opened, ['${ScreenPaths.threadV1}?tid=1011']);
    });
  });

  group('the edit buttons', () {
    testWidgets('on every thread of a board the member edits, without the manage mode', (tester) async {
      await show(tester);
      expect(BgmMusicMemory.manage, isFalse);
      expect(musicThreadsEditable(tester), [1010, 1011]);
      await tester.tap(find.byKey(const ValueKey('bgmmusic-thread-edit-1011')));
      await tester.pumpAndSettle();
      // The editor of the thread's board, with the index.
      expect(app.opened, ['/bgmMusicAssign/1011?fid=22']);
      expect(app.extras.single, isA<BgmMusicIndexSource>());
    });

    testWidgets('not on a thread of a board they do not edit', (tester) async {
      await show(
        tester,
        wall: () => musicEditorWall()
          ..['edit'] = {
            'url': 'plugin.php?id=bgmmusic:mod',
            'fids': [21],
          },
      );
      expect(musicThreadsShown(tester), [1010, 1011]);
      expect(musicThreadsEditable(tester), [1010]);
    });
  });

  group('the editor button', () {
    testWidgets("opens the editor's list of unmatched threads, for every board the member edits", (tester) async {
      await show(tester);
      expect(tester.widget<IconButton>(find.byKey(editor)).tooltip, '到修正页处理未归类的帖子');
      await tester.tap(find.byKey(editor));
      await tester.pumpAndSettle();
      // The page's board (20) is a category the member does not edit as such: no board is named.
      expect(app.opened, ['${ScreenPaths.bgmMusicEdit}?tab=unmatched']);
      expect(app.extras.single, isA<BgmMusicIndexSource>());
    });

    testWidgets('for the board of the page when the member edits it', (tester) async {
      await show(tester, fid: 21);
      await tester.tap(find.byKey(editor));
      await tester.pumpAndSettle();
      expect(app.opened, ['${ScreenPaths.bgmMusicEdit}?fid=21&tab=unmatched']);
    });
  });

  group('nothing to sort', () {
    testWidgets('an editor who sorted everything: a plain line, the editor still at hand', (tester) async {
      await show(
        tester,
        wall: () {
          final w = musicEditorWall();
          (w['threads'] as List).removeWhere((t) => ((t as Map)['sids'] as List).isEmpty);
          return w;
        },
      );
      expect(find.byKey(empty), findsOneWidget);
      expect(find.text('没有未归类的帖子'), findsOneWidget);
      expect(find.byType(FailureView), findsNothing);
      expect(find.byKey(editor), findsOneWidget);
      expect(musicThreadsShown(tester), isEmpty);
    });

    testWidgets('the line is pulled too: threads that came in meanwhile show', (tester) async {
      var sorted = true;
      await show(
        tester,
        wall: () {
          final w = musicEditorWall();
          if (sorted) (w['threads'] as List).removeWhere((t) => ((t as Map)['sids'] as List).isEmpty);
          return w;
        },
      );
      expect(find.byKey(empty), findsOneWidget);
      sorted = false;
      await musicPull(tester, find.byKey(empty));
      expect(forum.walls, 2);
      expect(musicThreadsShown(tester), [1010, 1011]);
    });

    testWidgets('a member who edits nothing opened the link: the same line, no editor, a way to the wall', (
      tester,
    ) async {
      await show(tester, wall: musicMemberWall);
      expect(find.byKey(empty), findsOneWidget);
      expect(find.byType(FailureView), findsNothing);
      expect(find.byKey(editor), findsNothing);
      await tester.tap(find.text('前往音乐墙'));
      await tester.pumpAndSettle();
      expect(app.router.state.uri.toString(), '${ScreenPaths.bgmMusicWall}?fid=20');
      expect(forum.walls, 1);
    });

    testWidgets('in English', (tester) async {
      await show(tester, wall: musicMemberWall, locale: AppLocale.en);
      expect(find.text('No unsorted threads'), findsOneWidget);
      await tester.pumpWidget(const SizedBox());
      await show(tester, locale: AppLocale.en);
      expect(musicTextOf(tester, 'bgmmusic-unsorted-title'), 'Threads (2)');
      await tester.pumpWidget(const SizedBox());
      await show(tester, wall: musicMemberWall, locale: AppLocale.en);
      expect(find.text('Go to the music wall'), findsOneWidget);
    });
  });

  group('layout', () {
    /// The three pages (and the states without content) of [wall] at [size]: scrolled to their end, nothing may
    /// overflow.
    Future<void> walk(WidgetTester tester, AppLocale locale, Size size, Map<String, dynamic> Function() wall) async {
      final pages = <String, Widget Function(BgmMusicRepository Function() repo)>{
        'bgmmusic-artist-list': (repo) =>
            BgmMusicArtistPage(aid: 9001, fid: 20, repository: repo, dataSaver: DataSaverMode.always),
        'bgmmusic-work-list': (repo) =>
            BgmMusicWorkPage(sid: 5001, fid: 20, repository: repo, dataSaver: DataSaverMode.always),
        'bgmmusic-unsorted-list': (repo) =>
            BgmMusicUnsortedPage(fid: 20, repository: repo, dataSaver: DataSaverMode.always),
        'bgmmusic-artist-not-found': (repo) =>
            BgmMusicArtistPage(aid: 4, fid: 20, repository: repo, dataSaver: DataSaverMode.always),
        'bgmmusic-work-not-found': (repo) =>
            BgmMusicWorkPage(sid: 4, fid: 20, repository: repo, dataSaver: DataSaverMode.always),
      };
      for (final MapEntry(key: key, value: page) in pages.entries) {
        BgmMusicMemory.manage = true;
        forum = MusicFakeForum(wall: wall);
        app = MusicTestApp(forum);
        await app.pump(tester, page, locale: locale, size: size, currentUid: () => forum.uid);
        final reason = '$key ${locale.languageTag} $size';
        expect(tester.takeException(), isNull, reason: reason);
        expect(find.byKey(ValueKey(key)), findsOneWidget, reason: reason);
        if (key.endsWith('-list')) {
          // Down to the end: the rows are built as they scroll into view.
          for (var i = 0; i < 6; i++) {
            await tester.drag(find.byKey(ValueKey(key)), const Offset(0, -500));
            await tester.pumpAndSettle();
            expect(tester.takeException(), isNull, reason: '$reason, scrolled $i');
          }
        }
        await tester.pumpWidget(const SizedBox());
      }
    }

    for (final locale in AppLocale.values) {
      testWidgets('a small phone with large text and long names: ${locale.languageTag}', (tester) async {
        tester.platformDispatcher.textScaleFactorTestValue = 1.3;
        addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
        await walk(tester, locale, const Size(360, 760), musicLongWall);
      });
    }

    testWidgets('a narrower phone still, and a wide window', (tester) async {
      tester.platformDispatcher.textScaleFactorTestValue = 1.3;
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      await walk(tester, AppLocale.en, const Size(320, 568), musicLongWall);
      tester.platformDispatcher.clearTextScaleFactorTestValue();
      await walk(tester, AppLocale.zhCn, const Size(1200, 800), musicLongWall);
      await walk(tester, AppLocale.en, const Size(1200, 800), musicEditorWall);
    });

    testWidgets('the empty state fits a short window with large text', (tester) async {
      tester.platformDispatcher.textScaleFactorTestValue = 1.3;
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      forum = MusicFakeForum(wall: musicMemberWall);
      app = MusicTestApp(forum);
      await app.pump(
        tester,
        (repo) => BgmMusicUnsortedPage(fid: 20, repository: repo, dataSaver: DataSaverMode.always),
        locale: AppLocale.en,
        size: const Size(360, 240),
        currentUid: () => forum.uid,
      );
      expect(tester.takeException(), isNull);
      expect(find.byKey(empty), findsOneWidget);
    });
  });
}
