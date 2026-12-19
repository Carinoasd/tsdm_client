/// The music editor's page, accounts and layout:
///
/// - Another account: the page starts over for it (its configuration, its list) on the tab, board and search shown.
///   A write cut short by the change says so: nothing was sent, or its outcome is unknown; the old page reads
///   nothing again.
/// - The link to the music wall goes back down to the wall the editor was opened from; opened from a link it opens a
///   wall of the board shown (of every music board when all are shown).
/// - Nothing overflows at 360 px with the text at 1.3 in the three languages; a wide window shows the check boxes
///   before selecting.
library;

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tsdm_client/features/bgmmusic/view/bgmmusic_edit_page.dart';
import 'package:tsdm_client/features/bgmmusic/view/bgmmusic_wall_page.dart';
import 'package:tsdm_client/features/bgmmusic/widgets/music_index_source.dart';
import 'package:tsdm_client/features/bgmmusic/widgets/music_scope.dart';
import 'package:tsdm_client/i18n/strings.g.dart';
import 'package:tsdm_client/routes/screen_paths.dart';
import 'package:tsdm_client/shared/models/data_saver_mode.dart';
import 'package:tsdm_client/widgets/failure_view.dart';

import 'fixtures/bgmmusic_e_edit.dart';
import 'fixtures/bgmmusic_mod_editor.dart';
import 'fixtures/bgmmusic_pages.dart';

void main() {
  musicEditSetUp();

  group('another account', () {
    testWidgets('the page starts over for it, on the tab, board and search shown', (tester) async {
      final edit = MusicEditForum();
      final app = await pumpMusicEdit(tester, edit, tab: 'excluded', fid: 21);
      await tester.enterText(musicEditKey('search'), 'Sample');
      await tester.testTextInput.receiveAction(TextInputAction.search);
      await tester.pumpAndSettle();
      await tester.longPress(musicEditKey('title-2008'));
      await tester.pumpAndSettle();
      expect(edit.gets, hasLength(1));
      final before = edit.bodiesOf('list').length;

      await musicEditSwitch(tester, app, edit, 1001);
      // Its own configuration and its own list.
      expect(edit.gets, hasLength(2));
      expect(edit.bodiesOf('list'), hasLength(before + 1));
      expect(edit.bodiesOf('list').last, {'tab': 'excluded', 'fid': '21', 'page': '1', 'kw': 'Sample'});
      expect(musicEditKey('row-2008'), findsOneWidget);
      expect(tester.widget<TextField>(musicEditKey('search')).controller!.text, 'Sample');
      // The selection of the account before is gone.
      expect(musicEditKey('selection-bar'), findsNothing);
    });

    testWidgets('an account that edits nothing: no editor, whatever was shown before', (tester) async {
      final edit = MusicEditForum();
      final app = await pumpMusicEdit(tester, edit);
      expect(musicEditKey('row-2002'), findsOneWidget);
      edit.page = bgmMusicSample('mod_page_denied.html');
      await musicEditSwitch(tester, app, edit, 1001);
      expect(find.text(musicTr.bgmMusic.edit.noEditor), findsOneWidget);
      expect(musicEditKey('row-2002'), findsNothing);
      expect(edit.bodiesOf('list'), hasLength(1));
    });

    testWidgets('a board the new account does not edit: every board it edits', (tester) async {
      final edit = MusicEditForum();
      final app = await pumpMusicEdit(tester, edit, fid: 22);
      expect(edit.bodiesOf('list').single['fid'], '22');
      edit.page = musicEditPage(forums: [(21, '音乐区')]);
      await musicEditSwitch(tester, app, edit, 1001);
      expect(edit.bodiesOf('list').last['fid'], '21');
      expect(tester.widget<DropdownButton<int>>(musicEditKey('forum')).value, 21);
    });

    testWidgets('a write after the change the page has not heard of: not sent, said so', (tester) async {
      final edit = MusicEditForum();
      await pumpMusicEdit(tester, edit);
      edit.uid = 1001;
      await tester.tap(musicEditKey('exclude-2001'));
      await tester.pumpAndSettle();
      expect(edit.bodiesOf('exclude'), isEmpty);
      expect(musicSnackText(tester), musicTr.general.accountChangedRetry);
      expect(edit.ops, ['list']);
    });

    testWidgets('a write answered after the change: its outcome is unknown; nothing read again', (tester) async {
      final answer = Completer<void>();
      final edit = MusicEditForum()..hold = (op, body) => op == 'exclude' ? answer.future : null;
      await pumpMusicEdit(tester, edit);
      await tester.tap(musicEditKey('exclude-2001'));
      await tester.pump();
      edit.uid = 1001;
      answer.complete();
      await tester.pumpAndSettle();
      expect(edit.bodiesOf('exclude'), hasLength(1));
      expect(musicSnackText(tester), musicTr.bgmMusic.errors.unknownOutcome);
      expect(find.text(musicTr.bgmMusic.actions.undo), findsNothing);
      // The page of the account that left reads nothing more with its own write.
      expect(edit.ops.where((op) => op == 'exclude'), hasLength(1));
      expect(edit.ops.first, 'list');
    });

    testWidgets('a list refused because the account left: a failure, no endless wait', (tester) async {
      final slow = Completer<void>();
      final edit = MusicEditForum()..hold = (op, body) => body['tab'] == 'matched' ? slow.future : null;
      await pumpMusicEdit(tester, edit);
      await tester.tap(musicEditKey('tab-matched'));
      await tester.pump();
      edit.uid = 1001;
      slow.complete();
      await tester.pumpAndSettle();
      expect(find.byType(FailureView), findsOneWidget);
      expect(find.byType(CircularProgressIndicator), findsNothing);
    });
  });

  group('the link to the music wall', () {
    BgmMusicIndexSource sourceOfWall(WidgetTester tester) {
      late BgmMusicSession session;
      void walk(Element el) {
        if (el is StatefulElement && el.state is BgmMusicSession) session = el.state as BgmMusicSession;
        el.visitChildElements(walk);
      }

      tester.element(find.byType(BgmMusicWallPage)).visitChildElements(walk);
      return session.source;
    }

    Future<MusicTestApp> showWall(WidgetTester tester, MusicEditForum edit) async {
      final forum = MusicFakeForum(wall: musicEditorWall);
      final app = MusicTestApp(forum);
      await app.pump(
        tester,
        (repo) => BgmMusicWallPage(
          fid: 20,
          repository: repo,
          dataSaver: DataSaverMode.always,
          currentUid: () => forum.uid,
        ),
        currentUid: () => forum.uid,
        pages: musicEditRoutes(edit),
      );
      return app;
    }

    testWidgets('opened from a wall: back down to that wall, no second wall', (tester) async {
      final edit = MusicEditForum();
      final app = await showWall(tester, edit);
      final source = sourceOfWall(tester);
      unawaited(app.router.pushNamed(ScreenPaths.bgmMusicEdit, queryParameters: {'fid': '21'}, extra: source));
      await tester.pumpAndSettle();
      expect(find.byType(BgmMusicEditPage), findsOneWidget);
      expect(edit.bodiesOf('list').single['fid'], '21');
      expect(find.byTooltip(musicTr.bgmMusic.edit.openWall), findsOneWidget);

      await tester.tap(musicEditKey('wall'));
      await tester.pumpAndSettle();
      expect(find.byType(BgmMusicEditPage), findsNothing);
      expect(find.byType(BgmMusicWallPage), findsOneWidget);
      expect(app.router.state.uri.path, '/');
      expect(app.forum.walls, 1, reason: 'the wall was not read a second time');
    });

    testWidgets('opened from a release page over the wall: back down to the wall too', (tester) async {
      final edit = MusicEditForum();
      final app = await showWall(tester, edit);
      final source = sourceOfWall(tester);
      unawaited(
        app.router.pushNamed(
          ScreenPaths.bgmMusicRelease,
          pathParameters: {'sid': '7001'},
          queryParameters: {'fid': '20'},
          extra: source,
        ),
      );
      await tester.pumpAndSettle();
      unawaited(app.router.pushNamed(ScreenPaths.bgmMusicEdit, extra: source));
      await tester.pumpAndSettle();
      await tester.tap(musicEditKey('wall'));
      await tester.pumpAndSettle();
      expect(app.router.state.uri.path, '/');
      expect(find.byType(BgmMusicWallPage), findsOneWidget);
      expect(app.forum.walls, 1);
    });

    testWidgets('opened from a link: a wall of every music board, or of the board shown', (tester) async {
      final edit = MusicEditForum();
      final walls = <String>[];
      final app = await pumpMusicEdit(
        tester,
        edit,
        pages: {
          ScreenPaths.bgmMusicWall: (state) {
            walls.add(state.uri.toString());
            return const Scaffold(body: Text('a wall'));
          },
        },
      );
      await tester.tap(musicEditKey('wall'));
      await tester.pumpAndSettle();
      expect(walls, [ScreenPaths.bgmMusicWall]);
      // The editor stays under the wall.
      await app.back(tester);
      expect(find.byType(BgmMusicEditPage), findsOneWidget);

      await tester.tap(musicEditKey('forum'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('音乐区').last);
      await tester.pumpAndSettle();
      await tester.tap(musicEditKey('wall'));
      await tester.pumpAndSettle();
      expect(walls.last, '${ScreenPaths.bgmMusicWall}?fid=21');
    });

    testWidgets('an extra that is no wall: a wall is opened', (tester) async {
      final walls = <String>[];
      await pumpMusicEdit(
        tester,
        MusicEditForum(),
        fromWall: 'not a source',
        pages: {
          ScreenPaths.bgmMusicWall: (state) {
            walls.add(state.uri.toString());
            return const Scaffold(body: Text('a wall'));
          },
        },
      );
      await tester.tap(musicEditKey('wall'));
      await tester.pumpAndSettle();
      expect(walls, hasLength(1));
    });
  });

  group('layout', () {
    /// A long title, a long board name and three releases: what a row may have to fit.
    Object? long(String op, Map<String, String> body) => op != 'list'
        ? MusicEditForum.defaultAnswer(op, body)
        : musicList(
            [
              musicRow(
                2101,
                fid: 22,
                status: body['tab'] == 'excluded' ? 4 : 1,
                subject:
                    '[示例][FLAC+MP3] Alice feat. Bob & Carol - A Very Long Sample Title That Goes On (Deluxe Edition)',
                title: 'A Very Long Sample Title That Goes On',
                artist: 'Alice feat. Bob & Carol',
                doubts: body['tab'] == 'doubt' ? ['分数接近门槛', '关联了 3 个发行'] : const [],
                links: body['tab'] == 'doubt' || body['tab'] == 'matched'
                    ? [
                        musicItem(7001, cn: '一张名字很长很长很长很长很长很长很长很长的示例专辑', artist: 'Alice、Bob、Carol'),
                        musicItem(7002, name: 'A Very Long Original Name Of A Release', cn: ''),
                        musicItem(3000000001),
                      ]
                    : const [],
                best: musicItem(7003, cn: '一张名字很长很长很长很长很长很长很长很长的候选专辑', score: 0.41),
                candidates: 12,
              ),
              musicRow(2102, status: body['tab'] == 'excluded' ? 5 : 3),
            ],
            total: 95,
            counts: const {'unmatched': 1234, 'pending': 56, 'matched': 7890, 'excluded': 12},
          );

    for (final locale in AppLocale.values) {
      testWidgets('360 px with large text, $locale: nothing overflows on any tab', (tester) async {
        tester.platformDispatcher.textScaleFactorTestValue = 1.3;
        addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
        final edit = MusicEditForum(
          page: musicEditPage(forums: [(21, '音乐区'), (22, '一个名字特别特别特别特别特别特别特别特别特别长的音乐版块')]),
          answer: long,
        );
        await pumpMusicEdit(tester, edit, locale: locale, size: const Size(360, 760));
        expect(tester.takeException(), isNull, reason: 'unmatched');
        // The board selector open, with its long name.
        await tester.tap(musicEditKey('forum'));
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull, reason: 'boards');
        await tester.tapAt(const Offset(5, 5));
        await tester.pumpAndSettle();
        for (final tab in ['doubt', 'pending', 'matched', 'excluded', 'log']) {
          await tester.ensureVisible(musicEditKey('tab-$tab'));
          await tester.tap(musicEditKey('tab-$tab'));
          await tester.pumpAndSettle();
          expect(tester.takeException(), isNull, reason: tab);
          if (tab == 'log') break;
          // The selection bar with every action of the tab.
          await tester.longPress(musicEditKey('title-2101'));
          await tester.pumpAndSettle();
          expect(musicEditKey('batch-assign'), findsOneWidget);
          expect(tester.takeException(), isNull, reason: '$tab, selecting');
          await tester.tap(musicEditKey('cancel-selection'));
          await tester.pumpAndSettle();
        }
      });

      testWidgets('360 px with large text, $locale: no editor, and a note over a stale list', (tester) async {
        tester.platformDispatcher.textScaleFactorTestValue = 1.3;
        addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
        await pumpMusicEdit(
          tester,
          MusicEditForum(page: bgmMusicSample('mod_page_denied.html')),
          locale: locale,
          size: const Size(360, 760),
        );
        expect(find.text(musicTr.bgmMusic.edit.noEditorDetail), findsOneWidget);
        expect(tester.takeException(), isNull);

        var busy = false;
        final edit = MusicEditForum(
          answer: (op, body) =>
              busy ? (status: 200, data: bgmMusicSample('mod_err_busy.json')) : MusicEditForum.defaultAnswer(op, body),
        );
        await pumpMusicEdit(tester, edit, locale: locale, size: const Size(360, 760));
        busy = true;
        await tester.tap(musicEditKey('refresh'));
        await tester.pumpAndSettle();
        expect(musicEditKey('stale'), findsOneWidget);
        expect(tester.takeException(), isNull);
      });
    }

    testWidgets('a wide window shows the check boxes before selecting; a narrow one only once selecting', (
      tester,
    ) async {
      await pumpMusicEdit(tester, MusicEditForum(answer: long), size: const Size(1200, 800));
      expect(musicEditKey('check-2101'), findsOneWidget);
      expect(tester.widget<Checkbox>(musicEditKey('check-2101')).value, isFalse);
      expect(tester.takeException(), isNull);
      // Checking one starts selecting; the rows keep their place.
      await tester.tap(musicEditKey('check-2102'));
      await tester.pumpAndSettle();
      expect(find.text(musicTr.bgmMusic.edit.selected(n: 1)), findsOneWidget);
      expect(tester.takeException(), isNull);

      await pumpMusicEdit(tester, MusicEditForum(answer: long), size: const Size(999, 800));
      expect(musicEditKey('check-2101'), findsNothing);
    });

    testWidgets("what opens a thread is a finger's target, a title of one line too", (tester) async {
      // On a phone the title is the only way to the thread from a row (`mod.js` `m-subj`) and from a log item; the log
      // lists them one under another.
      final edit = MusicEditForum();
      await pumpMusicEdit(tester, edit, size: const Size(400, 800));
      for (final tid in [2002, 2001]) {
        expect(tester.getSize(musicEditKey('title-$tid')).height, greaterThanOrEqualTo(40), reason: '$tid');
      }
      await tester.ensureVisible(musicEditKey('tab-log'));
      await tester.tap(musicEditKey('tab-log'));
      await tester.pumpAndSettle();
      final links = find.byWidgetPredicate(
        (w) => w.key is ValueKey<String> && (w.key! as ValueKey<String>).value.startsWith('bgmmusic-edit-log-thread-'),
      );
      expect(links, findsWidgets);
      for (final link in links.evaluate()) {
        expect(
          tester.getSize(find.byWidget(link.widget)).height,
          greaterThanOrEqualTo(40),
          reason: '${link.widget.key}',
        );
      }
    });

    testWidgets('screen readers: the long press hint; a title is a link unless selecting', (tester) async {
      final handle = tester.ensureSemantics();
      await pumpMusicEdit(tester, MusicEditForum());
      final row = tester.getSemantics(musicEditKey('title-2001'));
      expect(row.flagsCollection.isLink, isTrue);
      expect(
        find.byWidgetPredicate(
          (w) => w is Semantics && w.properties.hintOverrides?.onLongPressHint == musicTr.bgmMusic.edit.select,
        ),
        findsNWidgets(2),
      );
      await tester.longPress(musicEditKey('title-2001'));
      await tester.pumpAndSettle();
      expect(tester.getSemantics(musicEditKey('title-2001')).flagsCollection.isLink, isFalse);
      handle.dispose();
    });
  });
}
