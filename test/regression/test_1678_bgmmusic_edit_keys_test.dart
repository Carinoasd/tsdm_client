/// The keys and the selection of the music editor's lists (`mod.js` keydown), and opening the assignment page:
///
/// - J / K or the arrows move a cursor over the rows (a screen reader hears the thread); Space selects the row; E
///   opens its assignment; Enter takes the best candidate of a row that has one and no release; X excludes, restores
///   a thread an editor excluded on the excluded tab, and does nothing on a thread the plugin skipped. N and P turn
///   the page, F5 reads it again. No key acts while a text field has the focus, and none on the log.
/// - The keys still work after the button that was pressed went with its row or its bar.
/// - The assignment page is opened for one thread with the rest of the page as `next`, or for the threads selected
///   with `tids` and what the plugin read from the first one's title ("title artist") as `q`; the editor's own route
///   extra goes with it. Closed with `true` the tab is read again (once) and the selection ends; closed without, the
///   tab is not read and the selection stays. A search field does not keep the focus over the page it opens.
library;

import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tsdm_client/features/bgmmusic/repository/bgmmusic_shared.dart';
import 'package:tsdm_client/routes/screen_paths.dart';

import 'fixtures/bgmmusic_e_edit.dart';
import 'fixtures/bgmmusic_pages.dart';

Future<void> _key(WidgetTester tester, LogicalKeyboardKey key) async {
  await tester.sendKeyEvent(key);
  await tester.pumpAndSettle();
}

bool _onPage() => FocusManager.instance.primaryFocus?.debugLabel == 'BgmMusicEditPage.keys';

/// The assignment pages opened, each as its path and its query parameters.
List<List<Object>> _assigned(MusicTestApp app) => [
  for (final uri in app.opened.map(Uri.parse))
    if (uri.path.startsWith('/bgmMusicAssign/')) [uri.path, uri.queryParameters],
];

void main() {
  musicEditSetUp();

  group('the keys', () {
    testWidgets('move, take the best candidate, select, exclude', (tester) async {
      final edit = MusicEditForum();
      await pumpMusicEdit(tester, edit);
      expect(_onPage(), isTrue);
      expect(musicEditKey('cursor-2002'), findsNothing);

      await _key(tester, LogicalKeyboardKey.keyJ);
      expect(musicEditKey('cursor-2002'), findsOneWidget);
      await _key(tester, LogicalKeyboardKey.enter);
      expect(edit.bodiesOf('best').single, {'tids': '2002'});

      await _key(tester, LogicalKeyboardKey.arrowDown);
      expect(musicEditKey('cursor-2001'), findsOneWidget);
      expect(musicEditKey('cursor-2002'), findsNothing);
      // The last row: the cursor stays.
      await _key(tester, LogicalKeyboardKey.keyJ);
      expect(musicEditKey('cursor-2001'), findsOneWidget);
      // 2001 has no best candidate: Enter does nothing.
      await _key(tester, LogicalKeyboardKey.enter);
      expect(edit.bodiesOf('best'), hasLength(1));

      await _key(tester, LogicalKeyboardKey.space);
      expect(find.text(musicTr.bgmMusic.edit.selected(n: 1)), findsOneWidget);
      expect(tester.widget<Checkbox>(musicEditKey('check-2001')).value, isTrue);
      await _key(tester, LogicalKeyboardKey.space);
      expect(musicEditKey('selection-bar'), findsNothing);

      await _key(tester, LogicalKeyboardKey.keyK);
      expect(musicEditKey('cursor-2002'), findsOneWidget);
      await _key(tester, LogicalKeyboardKey.arrowUp);
      expect(musicEditKey('cursor-2002'), findsOneWidget);
      await _key(tester, LogicalKeyboardKey.keyX);
      expect(edit.bodiesOf('exclude').single, {'tids': '2002'});
      expect(edit.bodiesOf('requeue'), isEmpty);
    });

    testWidgets('no cursor yet: only J and K act', (tester) async {
      final edit = MusicEditForum();
      final app = await pumpMusicEdit(tester, edit);
      for (final key in [
        LogicalKeyboardKey.keyX,
        LogicalKeyboardKey.keyE,
        LogicalKeyboardKey.enter,
        LogicalKeyboardKey.space,
      ]) {
        await _key(tester, key);
      }
      expect(edit.ops, ['list']);
      expect(app.opened, isEmpty);
      expect(musicEditKey('selection-bar'), findsNothing);
      // K first points at the first row.
      await _key(tester, LogicalKeyboardKey.keyK);
      expect(musicEditKey('cursor-2002'), findsOneWidget);
    });

    testWidgets('Enter on a row that has a release takes nothing', (tester) async {
      // `mod.js` takes the best candidate on Enter only for `r.best && !r.links.length`: a match made before (maybe
      // by hand) is not replaced by the automatic candidate. Row 2006 has both.
      final edit = MusicEditForum();
      await pumpMusicEdit(tester, edit, tab: 'matched');
      await _key(tester, LogicalKeyboardKey.keyJ);
      await _key(tester, LogicalKeyboardKey.keyJ);
      expect(musicEditKey('cursor-2006'), findsOneWidget);
      await _key(tester, LogicalKeyboardKey.enter);
      expect(edit.ops, ['list']);
      await _key(tester, LogicalKeyboardKey.keyX);
      expect(edit.bodiesOf('exclude').single, {'tids': '2006'});
    });

    testWidgets('X on the excluded tab: restores an excluded thread, nothing on a skipped one', (tester) async {
      final edit = MusicEditForum();
      await pumpMusicEdit(tester, edit, tab: 'excluded');
      // 2009 was skipped by the plugin (status 4).
      await _key(tester, LogicalKeyboardKey.keyJ);
      expect(musicEditKey('cursor-2009'), findsOneWidget);
      await _key(tester, LogicalKeyboardKey.keyX);
      expect(edit.ops, ['list']);
      // 2008 was excluded by an editor (status 5).
      await _key(tester, LogicalKeyboardKey.keyJ);
      await _key(tester, LogicalKeyboardKey.keyX);
      expect(edit.bodiesOf('requeue').single, {'tids': '2008'});
      expect(edit.bodiesOf('exclude'), isEmpty);
      expect(edit.bodiesOf('rematch'), isEmpty);
    });

    testWidgets('X on the doubt tab excludes', (tester) async {
      final edit = MusicEditForum();
      await pumpMusicEdit(tester, edit, tab: 'doubt');
      await _key(tester, LogicalKeyboardKey.keyJ);
      await _key(tester, LogicalKeyboardKey.keyX);
      expect(edit.bodiesOf('exclude').single, {'tids': '2003'});
    });

    testWidgets('E opens the assignment of the row', (tester) async {
      final app = await pumpMusicEdit(tester, MusicEditForum());
      await _key(tester, LogicalKeyboardKey.keyJ);
      await _key(tester, LogicalKeyboardKey.keyE);
      expect(_assigned(app).single, [
        '/bgmMusicAssign/2002',
        {'fid': '22', 'next': '2001'},
      ]);
    });

    testWidgets('a screen reader hears the thread the cursor moves to', (tester) async {
      await pumpMusicEdit(tester, MusicEditForum());
      tester.takeAnnouncements();
      await _key(tester, LogicalKeyboardKey.keyJ);
      expect(tester.takeAnnouncements(), [
        isAccessibilityAnnouncement('[示例] Alice - Sample Single & B-side <FLAC>'),
      ]);
      await _key(tester, LogicalKeyboardKey.keyJ);
      expect(tester.takeAnnouncements(), [isAccessibilityAnnouncement('没有解析出名称的帖子')]);
    });

    testWidgets('the search box takes the keys as typing', (tester) async {
      final edit = MusicEditForum();
      final app = await pumpMusicEdit(tester, edit);
      await _key(tester, LogicalKeyboardKey.keyJ);
      await tester.tap(musicEditKey('search'));
      await tester.pumpAndSettle();
      expect(_onPage(), isFalse);
      for (final key in [
        LogicalKeyboardKey.keyJ,
        LogicalKeyboardKey.keyK,
        LogicalKeyboardKey.keyX,
        LogicalKeyboardKey.keyE,
        LogicalKeyboardKey.space,
      ]) {
        await _key(tester, key);
      }
      // The cursor did not move, nothing was written, opened or selected.
      expect(musicEditKey('cursor-2002'), findsOneWidget);
      expect(edit.ops, ['list']);
      expect(app.opened, isEmpty);
      expect(musicEditKey('selection-bar'), findsNothing);
    });

    testWidgets('a search sent with Enter gives the keys back', (tester) async {
      // The field lets the focus go when the search is sent; it would stay on the route, above the page's keys.
      final edit = MusicEditForum();
      await pumpMusicEdit(tester, edit);
      await tester.tap(musicEditKey('search'));
      await tester.enterText(musicEditKey('search'), 'Sample');
      await tester.testTextInput.receiveAction(TextInputAction.search);
      await tester.pumpAndSettle();
      expect(edit.bodiesOf('list').last['kw'], 'Sample');
      expect(_onPage(), isTrue);
      await _key(tester, LogicalKeyboardKey.keyJ);
      expect(musicEditKey('cursor-2002'), findsOneWidget);
      await _key(tester, LogicalKeyboardKey.keyX);
      expect(edit.bodiesOf('exclude').single, {'tids': '2002'});
    });

    testWidgets('a click outside the search field on a desktop gives the keys back', (tester) async {
      debugDefaultTargetPlatformOverride = TargetPlatform.linux;
      try {
        await pumpMusicEdit(tester, MusicEditForum());
        await tester.tap(musicEditKey('search'), kind: PointerDeviceKind.mouse);
        await tester.pumpAndSettle();
        expect(_onPage(), isFalse);
        // Somewhere that takes no focus of its own: the total under the rows.
        await tester.tap(musicEditKey('total'), kind: PointerDeviceKind.mouse);
        await tester.pumpAndSettle();
        expect(_onPage(), isTrue);
        await _key(tester, LogicalKeyboardKey.keyJ);
        expect(musicEditKey('cursor-2002'), findsOneWidget);
      } finally {
        debugDefaultTargetPlatformOverride = null;
      }
    });

    testWidgets('a tap on a row, outside its links and buttons, puts the cursor there', (tester) async {
      // `mod.js` `L.row`: a click on the row that is not on a link, button or check box calls `L.focus(i)`.
      final edit = MusicEditForum();
      final app = await pumpMusicEdit(tester, edit);
      await tester.tap(musicEditKey('search'));
      await tester.pumpAndSettle();
      await tester.tap(find.textContaining('#2001 ·'));
      await tester.pumpAndSettle();
      expect(musicEditKey('cursor-2001'), findsOneWidget);
      expect(_onPage(), isTrue);
      expect(app.opened, isEmpty);
      await _key(tester, LogicalKeyboardKey.keyK);
      expect(musicEditKey('cursor-2002'), findsOneWidget);
      // While selecting a tap selects instead.
      await tester.longPress(find.textContaining('#2001 ·'));
      await tester.pumpAndSettle();
      expect(musicEditKey('cursor-2002'), findsOneWidget);
      expect(tester.widget<Checkbox>(musicEditKey('check-2001')).value, isTrue);
    });

    testWidgets('no key of the lists on the log', (tester) async {
      final edit = MusicEditForum();
      final app = await pumpMusicEdit(tester, edit, tab: 'log');
      for (final key in [LogicalKeyboardKey.keyJ, LogicalKeyboardKey.keyX, LogicalKeyboardKey.keyE]) {
        await _key(tester, key);
      }
      expect(edit.ops, ['log']);
      expect(app.opened, isEmpty);
    });

    testWidgets('N and P turn the page from its top; F5 reads it again', (tester) async {
      List<Map<String, Object?>> rows(int from) => [for (var tid = from; tid < from + 30; tid++) musicRow(tid)];
      final edit = MusicEditForum(
        answer: (op, body) => op == 'list'
            ? musicList(rows(body['page'] == '2' ? 2231 : 2201), total: 60)
            : MusicEditForum.defaultAnswer(op, body),
      );
      await pumpMusicEdit(tester, edit, shortcuts: true, size: const Size(900, 700));
      final list = find.descendant(
        of: find.byKey(const PageStorageKey('bgmmusic-edit-list-unmatched')),
        matching: find.byType(Scrollable),
      );
      await tester.scrollUntilVisible(musicEditKey('next'), 300, scrollable: list);
      expect(tester.state<ScrollableState>(list).position.pixels, greaterThan(0));
      await tester.tap(musicEditKey('next'));
      await tester.pumpAndSettle();
      // Another page starts at its top: its first rows are in view.
      expect(tester.state<ScrollableState>(list).position.pixels, 0);
      expect(musicEditKey('row-2231'), findsOneWidget);

      // Pressed by touch: the focus stays on the page, whose keys work on.
      expect(_onPage(), isTrue);
      await _key(tester, LogicalKeyboardKey.keyP);
      expect(edit.bodiesOf('list').last['page'], '1');
      await _key(tester, LogicalKeyboardKey.keyN);
      expect(edit.bodiesOf('list').last['page'], '2');
      final before = edit.bodiesOf('list').length;
      await _key(tester, LogicalKeyboardKey.f5);
      expect(edit.bodiesOf('list'), hasLength(before + 1));
      expect(edit.bodiesOf('list').last['page'], '2');
    });

    testWidgets('another board or search starts the list at its top', (tester) async {
      List<Map<String, Object?>> rows(int from) => [for (var tid = from; tid < from + 30; tid++) musicRow(tid)];
      final edit = MusicEditForum(answer: (op, body) => musicList(rows(body['kw'] == null ? 2201 : 2301)));
      await pumpMusicEdit(tester, edit, size: const Size(900, 700));
      final list = find.descendant(
        of: find.byKey(const PageStorageKey('bgmmusic-edit-list-unmatched')),
        matching: find.byType(Scrollable),
      );
      await tester.drag(list, const Offset(0, -900));
      await tester.pumpAndSettle();
      expect(tester.state<ScrollableState>(list).position.pixels, greaterThan(0));
      await tester.enterText(musicEditKey('search'), 'Sample');
      await tester.testTextInput.receiveAction(TextInputAction.search);
      await tester.pumpAndSettle();
      expect(tester.state<ScrollableState>(list).position.pixels, 0);
      expect(musicEditKey('row-2301'), findsOneWidget);
    });
  });

  group('the keys after a pressed button went', () {
    testWidgets('a button of a row that left the tab', (tester) async {
      var rows = [musicRow(2101), musicRow(2102), musicRow(2103)];
      final edit = MusicEditForum(
        answer: (op, body) {
          if (op == 'list') return musicList(rows);
          rows = [musicRow(2102), musicRow(2103)];
          return MusicEditForum.defaultAnswer(op, body);
        },
      );
      await pumpMusicEdit(tester, edit);
      // Pressed with the keyboard: the button has the focus when its row goes.
      Focus.of(
        tester.element(find.descendant(of: musicEditKey('exclude-2101'), matching: find.byType(Text))),
      ).requestFocus();
      await tester.pumpAndSettle();
      expect(_onPage(), isFalse);
      await _key(tester, LogicalKeyboardKey.enter);
      expect(edit.bodiesOf('exclude').single, {'tids': '2101'});
      expect(musicEditKey('row-2101'), findsNothing);
      // The page's keys work on: J moves the cursor.
      await _key(tester, LogicalKeyboardKey.keyJ);
      expect(find.byWidgetPredicate((w) => '${w.key}'.contains('bgmmusic-edit-cursor-')), findsOneWidget);
      await _key(tester, LogicalKeyboardKey.keyX);
      expect(edit.bodiesOf('exclude'), hasLength(2));
    });

    testWidgets('a button of the selection bar', (tester) async {
      final edit = MusicEditForum();
      await pumpMusicEdit(tester, edit);
      await tester.longPress(musicEditKey('title-2001'));
      await tester.pumpAndSettle();
      Focus.of(
        tester.element(find.descendant(of: musicEditKey('batch-exclude'), matching: find.byType(Text))),
      ).requestFocus();
      await tester.pumpAndSettle();
      await _key(tester, LogicalKeyboardKey.enter);
      expect(edit.bodiesOf('exclude').single, {'tids': '2001'});
      expect(musicEditKey('selection-bar'), findsNothing);
      expect(_onPage(), isTrue);
      await _key(tester, LogicalKeyboardKey.keyJ);
      expect(musicEditKey('cursor-2002'), findsOneWidget);
    });

    testWidgets('ending the selection from the bar leaves the focus on the page', (tester) async {
      await pumpMusicEdit(tester, MusicEditForum());
      await tester.longPress(musicEditKey('title-2001'));
      await tester.pumpAndSettle();
      Focus.of(
        tester.element(find.descendant(of: musicEditKey('cancel-selection'), matching: find.byType(Icon))),
      ).requestFocus();
      await tester.pumpAndSettle();
      expect(_onPage(), isFalse);
      await _key(tester, LogicalKeyboardKey.enter);
      expect(musicEditKey('selection-bar'), findsNothing);
      expect(_onPage(), isTrue);
    });
  });

  group('opening the assignment page', () {
    testWidgets('one thread: its board and the rest of the page as next', (tester) async {
      const origin = 'the page that opened the editor';
      final app = await pumpMusicEdit(tester, MusicEditForum(), tab: 'matched', fromWall: origin);
      await tester.tap(musicEditKey('assign-2007'));
      await tester.pumpAndSettle();
      expect(_assigned(app).single, [
        '/bgmMusicAssign/2007',
        {'fid': '21', 'next': '2006,2003'},
      ]);
      // The editor hands its own extra on.
      expect(app.extras.single, origin);
      await app.back(tester);

      await tester.tap(musicEditKey('assign-2006'));
      await tester.pumpAndSettle();
      expect(_assigned(app).last, [
        '/bgmMusicAssign/2006',
        {'fid': '21', 'next': '2003'},
      ]);
      await app.back(tester);

      // The last row: nothing after it.
      await tester.tap(musicEditKey('assign-2003'));
      await tester.pumpAndSettle();
      expect(_assigned(app).last, [
        '/bgmMusicAssign/2003',
        {'fid': '21'},
      ]);
    });

    testWidgets('several threads: tids, and what was read from the first title as the search', (tester) async {
      final edit = MusicEditForum();
      final app = await pumpMusicEdit(tester, edit, fromWall: 7);
      await tester.longPress(musicEditKey('title-2001'));
      await tester.pumpAndSettle();
      await tester.tap(musicEditKey('title-2002'));
      await tester.pumpAndSettle();
      await tester.tap(musicEditKey('batch-assign'));
      await tester.pumpAndSettle();
      // In the order of the list, whatever the order they were selected in; boards 22 and 21: no board is named.
      expect(_assigned(app).single, [
        '/bgmMusicAssign/2002',
        {'tids': '2002,2001', 'q': 'Sample Single Alice'},
      ]);
      expect(app.extras.single, 7);

      // Left without a write: the selection stays and nothing is read again.
      await app.back(tester);
      expect(find.text(musicTr.bgmMusic.edit.selected(n: 2)), findsOneWidget);
      expect(edit.ops, ['list']);

      // Closed with true: the tab is read again and the selection ends.
      await tester.tap(musicEditKey('batch-assign'));
      await tester.pumpAndSettle();
      app.router.pop(true);
      await tester.pumpAndSettle();
      expect(edit.ops, ['list', 'list']);
      expect(musicEditKey('selection-bar'), findsNothing);
    });

    testWidgets('several threads of one board name it; nothing read from the title: no search', (tester) async {
      final edit = MusicEditForum(
        answer: (op, body) => musicList([musicRow(2101), musicRow(2102, title: 'T', artist: 'A')]),
      );
      final app = await pumpMusicEdit(tester, edit);
      await tester.longPress(musicEditKey('title-2101'));
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip(musicTr.bgmMusic.edit.selectAll));
      await tester.pumpAndSettle();
      await tester.tap(musicEditKey('batch-assign'));
      await tester.pumpAndSettle();
      expect(_assigned(app).single, [
        '/bgmMusicAssign/2101',
        {'fid': '21', 'tids': '2101,2102'},
      ]);
    });

    testWidgets('one thread, closed with true: the tab is read again; closed without: not', (tester) async {
      final edit = MusicEditForum();
      final app = await pumpMusicEdit(tester, edit);
      await tester.tap(musicEditKey('assign-2002'));
      await tester.pumpAndSettle();
      await app.back(tester);
      expect(edit.ops, ['list']);

      await tester.tap(musicEditKey('assign-2002'));
      await tester.pumpAndSettle();
      app.router.pop(true);
      await tester.pumpAndSettle();
      expect(edit.ops, ['list', 'list']);
    });

    testWidgets('a write there that the app saw: read once when the page shows again, not twice', (tester) async {
      final edit = MusicEditForum();
      final app = await pumpMusicEdit(tester, edit);
      await tester.tap(musicEditKey('assign-2002'));
      await tester.pumpAndSettle();
      // The assignment page's write goes through the account's repository, which tells the app.
      unawaited(edit.current().exclude([2002]));
      await tester.pumpAndSettle();
      // Covered: nothing read yet.
      expect(edit.ops, ['list', 'exclude']);
      app.router.pop(true);
      await tester.pumpAndSettle();
      expect(edit.ops, ['list', 'exclude', 'list']);
    });

    testWidgets('a change of the index while the page is on top is read at once', (tester) async {
      final edit = MusicEditForum();
      await pumpMusicEdit(tester, edit);
      bgmMusicChanges.value++;
      await tester.pumpAndSettle();
      expect(edit.ops, ['list', 'list']);
    });

    testWidgets('the search field does not keep the focus over the page opened', (tester) async {
      final app = await pumpMusicEdit(tester, MusicEditForum());
      await tester.tap(musicEditKey('search'));
      await tester.pumpAndSettle();
      expect(tester.testTextInput.isVisible, isTrue);
      await tester.tap(musicEditKey('assign-2002'));
      await tester.pumpAndSettle();
      expect(app.opened, hasLength(1));
      await app.back(tester);
      // Back on the list: the keyboard does not come back, and the page's keys work.
      expect(_onPage(), isTrue);
      await tester.tap(musicEditKey('search'));
      await tester.pumpAndSettle();
      await tester.tap(musicEditKey('title-2001'));
      await tester.pumpAndSettle();
      expect(app.opened.last, '${ScreenPaths.threadV1}?tid=2001');
      await app.back(tester);
      expect(_onPage(), isTrue);
    });
  });
}
