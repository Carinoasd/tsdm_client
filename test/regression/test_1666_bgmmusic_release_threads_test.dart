/// The release page of the music index, its threads and the editor's side (music.js `threadList`, `releaseView`'s
/// "修改名称 / 整批搬移"):
///
/// - The threads of the release, counted, newest first; each with what it is (Hi-Res, its thread type, MV), its
///   board, and for an audio thread of a release with two editions the edition it probably is; a thread read before
///   is dimmed; a tap opens the thread.
/// - A member who edits nothing has no manage switch and no edit button. An editor has the switch (kept for the
///   account); in the manage mode a thread of a board they edit has its edit button, which opens the thread's
///   releases for that board, and a release with a thread in such a board has the button that opens its edit page.
/// - When that page closes after every thread was moved away, the page shows the release they went to, also one that
///   only comes with the read that follows; any other way of closing leaves the page as it is.
library;

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:talker_flutter/talker_flutter.dart';
import 'package:tsdm_client/features/bgmmusic/repository/bgmmusic_shared.dart';
import 'package:tsdm_client/features/bgmmusic/utils/music_choices_store.dart';
import 'package:tsdm_client/features/bgmmusic/widgets/music_index_source.dart';
import 'package:tsdm_client/features/bgmmusic/widgets/music_shared.dart';
import 'package:tsdm_client/instance.dart';
import 'package:tsdm_client/routes/screen_paths.dart';

import 'fixtures/bgmmusic_pages.dart';
import 'fixtures/bgmmusic_r_release.dart';

Finder _key(String key) => find.byKey(ValueKey(key));

/// The editor's wall for a member who edits only the boards [fids].
Map<String, dynamic> _editorOf(List<int> fids) =>
    musicEditorWall()..['edit'] = {'url': 'plugin.php?id=bgmmusic:mod', 'fids': fids};

/// Stands in for the edit page of a release: closes with [result] after a write (which moves the index's changes).
class _EditStandIn extends StatelessWidget {
  const _EditStandIn(this.result);

  final Object? result;

  @override
  Widget build(BuildContext context) => Scaffold(
    body: Center(
      child: TextButton(
        key: const ValueKey('stand-in-close'),
        onPressed: () {
          if (result != null) bgmMusicChanges.value++;
          context.pop(result);
        },
        child: const Text('close'),
      ),
    ),
  );
}

void main() {
  setUpAll(() async {
    talker = TalkerFlutter.init(settings: TalkerSettings(enabled: false));
    await musicLoadLocales();
  });
  setUp(musicReleaseSetUp);
  tearDown(musicReleaseTearDown);

  Finder inRow(int tid, String text) => find.descendant(of: _key('bgmmusic-thread-$tid'), matching: find.text(text));

  group('the threads', () {
    testWidgets('counted, newest first; the main release of a same-name group lists its versions threads too', (
      tester,
    ) async {
      await musicShowRelease(tester, MusicFakeForum(wall: musicMemberWall));
      expect(find.text('相关帖子（4）'), findsOneWidget);
      final tops = [
        for (final tid in [1001, 1002, 1003, 1007]) tester.getTopLeft(_key('bgmmusic-thread-$tid')).dy,
      ];
      expect(tops, [...tops]..sort(), reason: 'by posting date, newest first');
      expect(tops.first, greaterThan(tester.getTopLeft(find.text('相关帖子（4）')).dy));
      expect(_key('bgmmusic-thread-1004'), findsNothing);
    });

    testWidgets('what each is, its board, and the edition it probably is', (tester) async {
      await musicShowRelease(tester, MusicFakeForum(wall: musicMemberWall));
      expect(inRow(1001, 'Hi-Res'), findsOneWidget);
      expect(inRow(1001, '音乐分享'), findsOneWidget);
      // Dated the day of the download edition, in lossless.
      expect(inRow(1001, '配信版'), findsOneWidget);
      expect(inRow(1002, 'MP3 & AAC'), findsOneWidget, reason: "the thread type's name, decoded");
      expect(inRow(1003, 'MV'), findsOneWidget);
      expect(inRow(1003, 'MV & Live'), findsOneWidget);
      expect(inRow(1003, '配信版'), findsNothing, reason: 'a video is no edition');
      expect(inRow(1003, 'CD版'), findsNothing);
      expect(inRow(1007, '无损'), findsOneWidget);
    });

    testWidgets('a release with one edition: no edition tag', (tester) async {
      await musicShowRelease(tester, MusicFakeForum(wall: musicMemberWall), sid: 7002);
      expect(find.text('相关帖子（1）'), findsOneWidget);
      expect(inRow(1002, 'MP3 & AAC'), findsOneWidget);
      expect(inRow(1002, '配信版'), findsNothing);
      expect(inRow(1002, 'CD版'), findsNothing);
    });

    testWidgets('a thread read before is dimmed', (tester) async {
      await musicShowRelease(tester, MusicFakeForum(wall: musicMemberWall), read: {1002});
      Color? colorOf(int tid) => tester
          .widget<RichText>(
            find.descendant(
              of: _key('bgmmusic-thread-$tid'),
              matching: find.byWidgetPredicate((w) => w is RichText && w.text.toPlainText().contains('示例歌手')),
            ),
          )
          .text
          .style
          ?.color;
      expect(colorOf(1002)!.a, lessThan(colorOf(1001)?.a ?? 1));
    });

    testWidgets('a tap opens the thread', (tester) async {
      final app = await musicShowRelease(tester, MusicFakeForum(wall: musicMemberWall));
      await tester.tap(find.textContaining('[MV] サンプルシングル'));
      await tester.pumpAndSettle();
      expect(app.opened, ['${ScreenPaths.threadV1}?tid=1003']);
    });

    testWidgets('the focus a text of the page held is let go: back from the thread, it is not taken again', (
      tester,
    ) async {
      final app = await musicShowRelease(tester, MusicFakeForum(wall: musicMemberWall));
      final name = find.descendant(of: _key('bgmmusic-release-name'), matching: find.byType(EditableText));
      FocusNode focusOf() => tester.widget<EditableText>(name).focusNode;
      await tester.tap(name);
      await tester.pumpAndSettle();
      expect(focusOf().hasFocus, isTrue, reason: 'the name took the focus');
      await tester.tap(find.textContaining('[MV] サンプルシングル'));
      await tester.pumpAndSettle();
      await app.back(tester);
      expect(focusOf().hasFocus, isFalse);
    });
  });

  group('a member who edits nothing', () {
    testWidgets('has no manage switch, no edit button, even with the manage mode kept on', (tester) async {
      BgmMusicMemory.manage = true;
      await musicShowRelease(tester, MusicFakeForum(wall: musicMemberWall));
      expect(_key('bgmmusic-release-manage'), findsNothing);
      expect(_key('bgmmusic-release-fix'), findsNothing);
      expect(_key('bgmmusic-thread-edit-1001'), findsNothing);
    });
  });

  group('an editor', () {
    testWidgets('the manage switch shows the edit buttons and is kept', (tester) async {
      await musicShowRelease(tester, MusicFakeForum(wall: musicEditorWall));
      final toggle = _key('bgmmusic-release-manage');
      expect(tester.widget<IconButton>(toggle).tooltip, '管理');
      expect(tester.widget<IconButton>(toggle).isSelected, isFalse);
      expect(_key('bgmmusic-release-fix'), findsNothing);
      expect(_key('bgmmusic-thread-edit-1001'), findsNothing);
      await tester.tap(toggle);
      await tester.pumpAndSettle();
      expect(BgmMusicMemory.manage, isTrue);
      expect(tester.widget<IconButton>(toggle).isSelected, isTrue);
      expect(find.descendant(of: _key('bgmmusic-release-fix'), matching: find.text('修改名称 / 整批搬移')), findsOneWidget);
      for (final tid in [1001, 1002, 1003, 1007]) {
        expect(_key('bgmmusic-thread-edit-$tid'), findsOneWidget);
      }
      await tester.tap(toggle);
      await tester.pumpAndSettle();
      expect(BgmMusicMemory.manage, isFalse);
      expect(_key('bgmmusic-release-fix'), findsNothing);
      expect(_key('bgmmusic-thread-edit-1001'), findsNothing);
    });

    testWidgets("the edit buttons only on threads of boards the member edits; one opens the thread's releases", (
      tester,
    ) async {
      BgmMusicMemory.manage = true;
      final forum = MusicFakeForum(wall: () => _editorOf([21]));
      final app = await musicShowRelease(tester, forum);
      expect(_key('bgmmusic-thread-edit-1001'), findsOneWidget);
      expect(_key('bgmmusic-thread-edit-1003'), findsNothing, reason: 'board 22 is not theirs');
      await tester.tap(_key('bgmmusic-thread-edit-1001'));
      await tester.pumpAndSettle();
      expect(app.opened, ['/bgmMusicAssign/1001?fid=21']);
      expect(app.extras.single, isA<BgmMusicIndexSource>(), reason: 'the index is handed over');
      await app.back(tester);
      expect(forum.walls, 1, reason: 'nothing was written');
    });

    testWidgets('the release has its edit button when one of its threads is in a board they edit', (tester) async {
      BgmMusicMemory.manage = true;
      final forum = MusicFakeForum(wall: () => _editorOf([22]));
      final app = await musicShowRelease(tester, forum);
      // 7001 has the video of board 22.
      await tester.tap(_key('bgmmusic-release-fix'));
      await tester.pumpAndSettle();
      // The page's board (the category 20) is none they edit: the editor is asked for every board of theirs.
      expect(app.opened, ['/bgmMusicReleaseEdit/7001']);
      expect(app.extras.single, isA<BgmMusicIndexSource>());
      await app.back(tester);
      expect(musicTextOf(tester, 'bgmmusic-release-name'), '示例单曲');
      await tester.pumpWidget(const SizedBox());
      musicReleaseSetUp();
      BgmMusicMemory.manage = true;
      // 7003's only thread is in board 21.
      await musicShowRelease(tester, MusicFakeForum(wall: () => _editorOf([22])), sid: 7003);
      expect(_key('bgmmusic-release-manage'), findsOneWidget);
      expect(_key('bgmmusic-release-fix'), findsNothing);
    });

    testWidgets("opened for a board they edit, the edit page is that board's", (tester) async {
      BgmMusicMemory.manage = true;
      final wall = _editorOf([21])
        ..['forum'] = {'fid': 21, 'name': '音乐分享'}
        ..['forums'] = <String, dynamic>{};
      final app = await musicShowRelease(tester, MusicFakeForum(wall: () => wall), fid: 21);
      await tester.tap(_key('bgmmusic-release-fix'));
      await tester.pumpAndSettle();
      expect(app.opened, ['/bgmMusicReleaseEdit/7001?fid=21']);
    });
  });

  group('after the edit page of the release', () {
    Map<String, Widget Function(GoRouterState)> closingWith(Object? result) => {
      ScreenPaths.bgmMusicReleaseEdit: (_) => _EditStandIn(result),
    };

    Future<void> editAndClose(WidgetTester tester) async {
      await tester.tap(_key('bgmmusic-release-fix'));
      await tester.pumpAndSettle();
      await tester.tap(_key('stand-in-close'));
    }

    testWidgets('every thread moved away: the page shows the release they went to', (tester) async {
      BgmMusicMemory.manage = true;
      final forum = MusicFakeForum(wall: musicEditorWall);
      final app = await musicShowRelease(tester, forum, pages: closingWith(const BgmMusicMoved(7003)));
      await editAndClose(tester);
      await tester.pumpAndSettle();
      expect(musicTextOf(tester, 'bgmmusic-release-name'), '示例原声集');
      expect(find.widgetWithText(AppBar, '示例原声集'), findsOneWidget);
      expect(_key('bgmmusic-thread-1005'), findsOneWidget);
      expect(_key('bgmmusic-thread-1001'), findsNothing);
      expect(app.router.state.uri.toString(), '/', reason: 'shown in place, no page pushed');
      expect(forum.walls, 2, reason: 'the index is read again once');
      expect(musicDetailsAsked(forum), [7001, 7003]);
    });

    testWidgets('a release that only comes with the read that follows is waited for, not called missing', (
      tester,
    ) async {
      BgmMusicMemory.manage = true;
      var wall = musicEditorWall();
      final held = Completer<Object?>();
      var reads = 0;
      final forum = MusicFakeForum(wall: () => reads++ == 0 ? wall : held.future);
      await musicShowRelease(tester, forum, pages: closingWith(const BgmMusicMoved(8888)));
      await editAndClose(tester);
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
      expect(_key('bgmmusic-release-missing'), findsNothing);
      expect(find.byType(CircularProgressIndicator), findsOneWidget);
      // The threads of 7001 went to 8888, a release of another board's wall until now.
      wall = musicEditorWall();
      (wall['releases'] as Map<String, dynamic>)['8888'] = {'id': 8888, 'ja': 'Moved Target', 'src': 'bgm'};
      for (final t in wall['threads'] as List) {
        final sids = (t as Map<String, dynamic>)['sids'] as List;
        if (sids.contains(7001)) t['sids'] = [8888];
      }
      held.complete(wall);
      await tester.pumpAndSettle();
      expect(musicTextOf(tester, 'bgmmusic-release-name'), 'Moved Target');
      expect(_key('bgmmusic-thread-1001'), findsOneWidget);
      expect(reads, 2);
    });

    testWidgets('a release the index still does not have afterwards: said so, no endless wait', (tester) async {
      BgmMusicMemory.manage = true;
      final forum = MusicFakeForum(wall: musicEditorWall);
      await musicShowRelease(tester, forum, pages: closingWith(const BgmMusicMoved(8888)));
      await editAndClose(tester);
      await tester.pumpAndSettle();
      expect(_key('bgmmusic-release-missing'), findsOneWidget);
      expect(find.byType(CircularProgressIndicator), findsNothing);
    });

    testWidgets('the route naming another release: the page shows it, also after a move', (tester) async {
      BgmMusicMemory.manage = true;
      final forum = MusicFakeForum(wall: musicEditorWall);
      final route = ValueNotifier(7001);
      addTearDown(route.dispose);
      await musicShowRelease(tester, forum, route: route, pages: closingWith(const BgmMusicMoved(7003)));
      route.value = 7002;
      await tester.pumpAndSettle();
      expect(find.widgetWithText(AppBar, '示例专辑'), findsOneWidget);
      expect(musicTextOf(tester, 'bgmmusic-release-name'), '示例专辑');
      expect(musicDetailsAsked(forum), [7001, 7002]);
      // Moved away from 7002 to 7003, then the route names 7001 again: the route wins over the move.
      await editAndClose(tester);
      await tester.pumpAndSettle();
      expect(musicTextOf(tester, 'bgmmusic-release-name'), '示例原声集');
      route.value = 7001;
      await tester.pumpAndSettle();
      expect(find.widgetWithText(AppBar, '示例单曲'), findsOneWidget);
      expect(musicTextOf(tester, 'bgmmusic-release-name'), '示例单曲');
      expect(musicDetailsAsked(forum), [7001, 7002, 7003, 7001]);
    });

    testWidgets('the release shown is kept when the page starts over for another account', (tester) async {
      BgmMusicMemory.manage = true;
      final forum = MusicFakeForum(wall: musicEditorWall);
      final app = await musicShowRelease(tester, forum, pages: closingWith(const BgmMusicMoved(7003)));
      await editAndClose(tester);
      await tester.pumpAndSettle();
      app.auth.switchTo(1001);
      await tester.pumpAndSettle();
      expect(musicTextOf(tester, 'bgmmusic-release-name'), '示例原声集');
    });

    for (final (name, result) in [('a write that moved nothing', true), ('nothing written', null)]) {
      testWidgets('closed otherwise ($name): the page stays on its release', (tester) async {
        BgmMusicMemory.manage = true;
        final forum = MusicFakeForum(wall: musicEditorWall);
        await musicShowRelease(tester, forum, pages: closingWith(result));
        await editAndClose(tester);
        await tester.pumpAndSettle();
        expect(musicTextOf(tester, 'bgmmusic-release-name'), '示例单曲');
        expect(forum.walls, result == null ? 1 : 2, reason: 'read again only after a write');
      });
    }
  });
}
