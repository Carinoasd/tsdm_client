/// The index editor's list while working through it:
///
/// - A write that empties the last page reads the last page there is instead of an empty page without a pager; an
///   empty page of several keeps its pager.
/// - Another page starts at the top of the list; F5 reads the tab again, N and P turn the page.
/// - A second write while one is on its way is told, not dropped silently; the page shows it is busy.
/// - The keyboard's keys keep working after a pressed button went with the selection bar or its row.
/// - The keyboard's cursor row has a bar on its start edge; a wide window shows the check boxes before selecting.
/// - Screen readers: the long press of a row has a hint; a title is no link while selecting.
/// - The assignment page: Enter saves when nothing else has the focus, Escape leaves.
library;

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:talker_flutter/talker_flutter.dart';
import 'package:tsdm_client/features/bgmindex/repository/bgmindex_repository.dart';
import 'package:tsdm_client/features/bgmindex/view/bgmindex_assign_page.dart';
import 'package:tsdm_client/features/keyboard/widgets/keyboard_shortcuts_host.dart';
import 'package:tsdm_client/i18n/strings.g.dart';
import 'package:tsdm_client/instance.dart';

import 'bgmindex_assign_fakes.dart';
import 'bgmindex_edit_fakes.dart';

Finder _key(String key) => find.byKey(ValueKey(key));

/// The scrollable of the list of [tab].
Finder _list(String tab) =>
    find.descendant(of: find.byKey(PageStorageKey('bgm-edit-list-$tab')), matching: find.byType(Scrollable)).first;

/// Unmatched threads [from] to [to] (inclusive).
List<Map<String, Object?>> _rows(int from, int to) => [for (var tid = from; tid <= to; tid++) bgmRow(tid)];

void main() {
  setUpAll(() async {
    talker = TalkerFlutter.init(settings: TalkerSettings(enabled: false));
    await LocaleSettings.setLocale(AppLocale.zhCn);
  });
  setUp(() {
    BgmIndexRepository.resetMemory();
    KeyboardShortcutsHost.enabledOverride = true;
  });
  tearDown(() {
    KeyboardShortcutsHost.enabledOverride = null;
    snackbarKey.currentState?.clearSnackBars();
  });

  Future<void> key(WidgetTester tester, LogicalKeyboardKey key) async {
    await tester.sendKeyEvent(key);
    await tester.pumpAndSettle();
  }

  String? focusLabel() => FocusManager.instance.primaryFocus?.debugLabel;

  group('a page past the end', () {
    testWidgets('emptied by a write: the last page there is', (tester) async {
      final excluded = <int>{};
      final forum = BgmEditForum()
        ..answer = (op, body) => switch (op) {
          'list' => (
            status: 200,
            data: switch (body['page']) {
              '2' => bgmList(
                _rows(1031, 1031).where((r) => !excluded.contains(r['tid'])).toList(),
                total: 31 - excluded.length,
              ),
              _ => bgmList(_rows(1001, 1030), total: 31 - excluded.length),
            },
          ),
          'exclude' => () {
            excluded.add(int.parse(body['tids']!));
            return (status: 200, data: {'n': 1, 'batch': 7});
          }(),
          _ => BgmEditForum.defaultAnswer(op, body),
        };
      await pumpBgmEdit(tester, forum);
      await tester.scrollUntilVisible(_key('bgm-edit-next'), 300, scrollable: _list('unmatched'));
      await tester.tap(_key('bgm-edit-next'));
      await tester.pumpAndSettle();
      expect(_key('bgm-edit-row-1031'), findsOneWidget);

      await tester.tap(_key('bgm-edit-exclude-1031'));
      await tester.pumpAndSettle();
      expect(forum.bodiesOf('list').map((e) => e['page']), ['1', '2', '2', '1']);
      expect(find.text(bgmTr.bgmIndex.edit.empty), findsNothing);
      expect(_key('bgm-edit-row-1001'), findsOneWidget);
    });

    testWidgets('an empty page of several keeps its pager', (tester) async {
      final forum = BgmEditForum()
        ..answer = (op, body) => switch (op) {
          'list' => (
            status: 200,
            data: body['page'] == '2' ? bgmList(const [], total: 61) : bgmList(_rows(1001, 1030), total: 61),
          ),
          _ => BgmEditForum.defaultAnswer(op, body),
        };
      await pumpBgmEdit(tester, forum);
      await tester.scrollUntilVisible(_key('bgm-edit-next'), 300, scrollable: _list('unmatched'));
      await tester.tap(_key('bgm-edit-next'));
      await tester.pumpAndSettle();
      expect(find.text(bgmTr.bgmIndex.edit.empty), findsOneWidget);
      expect(_key('bgm-edit-previous'), findsOneWidget);
      expect(find.text(bgmTr.bgmIndex.edit.pageOf(page: 2, pages: 3)), findsOneWidget);
    });

    testWidgets('the log emptied by an undo: its last page', (tester) async {
      var undone = false;
      Map<String, Object?> entry(int batch) => {
        'batch': batch,
        'time': '2026-12-17 20:44',
        'user': 'Alice',
        'action': 'exclude',
        'undone': 0,
        'items': [
          {'tid': 1000 + batch, 'subject': '示例帖子', 'sid': 0, 'sname': '', 'from': '未匹配', 'to': '已排除'},
        ],
      };
      final forum = BgmEditForum()
        ..answer = (op, body) => switch (op) {
          'log' => (
            status: 200,
            data: {
              'total': undone ? 30 : 31,
              'perpage': 30,
              'rows': body['page'] == '2' ? [if (!undone) entry(31)] : [for (var b = 1; b <= 30; b++) entry(b)],
            },
          ),
          'undo' => () {
            undone = true;
            return (status: 200, data: {'n': 1, 'skip': 0});
          }(),
          _ => BgmEditForum.defaultAnswer(op, body),
        };
      await pumpBgmEdit(tester, forum, tab: 'log');
      await tester.scrollUntilVisible(_key('bgm-edit-next'), 300, scrollable: _list('log'));
      await tester.tap(_key('bgm-edit-next'));
      await tester.pumpAndSettle();
      await tester.tap(_key('bgm-edit-log-undo-31'));
      await tester.pumpAndSettle();
      expect(forum.bodiesOf('log').map((e) => e['page']), ['1', '2', '2', '1']);
      expect(find.text(bgmTr.bgmIndex.edit.emptyLog), findsNothing);
    });
  });

  testWidgets('another page starts at the top; F5, N and P', (tester) async {
    final forum = BgmEditForum()
      ..answer = (op, body) => switch (op) {
        'list' => (
          status: 200,
          data: body['page'] == '2' ? bgmList(_rows(1031, 1060), total: 60) : bgmList(_rows(1001, 1030), total: 60),
        ),
        _ => BgmEditForum.defaultAnswer(op, body),
      };
    await pumpBgmEdit(tester, forum, shortcuts: true);
    await tester.scrollUntilVisible(_key('bgm-edit-next'), 300, scrollable: _list('unmatched'));
    await tester.tap(_key('bgm-edit-next'));
    await tester.pumpAndSettle();
    final list = tester.state<ScrollableState>(_list('unmatched'));
    expect(list.position.pixels, 0);
    expect(tester.getTopLeft(_key('bgm-edit-row-1031')).dy, lessThan(400));

    // The page's keys from the page itself.
    _focusPage(tester);
    await key(tester, LogicalKeyboardKey.keyP);
    expect(forum.bodiesOf('list').last['page'], '1');
    await key(tester, LogicalKeyboardKey.keyN);
    expect(forum.bodiesOf('list').last['page'], '2');
    final before = forum.bodiesOf('list').length;
    await key(tester, LogicalKeyboardKey.f5);
    expect(forum.bodiesOf('list'), hasLength(before + 1));
    expect(forum.bodiesOf('list').last['page'], '2');
  });

  testWidgets('a second write while one is on its way is told', (tester) async {
    final slow = Completer<void>();
    final forum = BgmEditForum(hold: (op) => op == 'exclude' ? slow.future : null);
    await pumpBgmEdit(tester, forum);
    await tester.tap(_key('bgm-edit-exclude-1001'));
    await tester.pump();
    expect(find.byType(LinearProgressIndicator), findsOneWidget);
    await tester.tap(_key('bgm-edit-exclude-1002'));
    await tester.pump();
    expect(bgmSnackText(tester), bgmTr.bgmIndex.edit.busyWriting);
    expect(forum.bodiesOf('exclude'), hasLength(1));
    slow.complete();
    await tester.pumpAndSettle();
    expect(forum.bodiesOf('exclude').single['tids'], '1001');
  });

  group('the keys after a pressed button went', () {
    testWidgets('a button of the selection bar', (tester) async {
      final forum = BgmEditForum();
      await pumpBgmEdit(tester, forum);
      await tester.longPress(find.text('[示例字幕组] 示例作品 1001'));
      await tester.pumpAndSettle();
      Focus.of(
        tester.element(find.descendant(of: _key('bgm-edit-batch-exclude'), matching: find.byType(Text))),
      ).requestFocus();
      await tester.pump();
      await key(tester, LogicalKeyboardKey.enter);
      expect(forum.bodiesOf('exclude').single['tids'], '1001');
      expect(_key('bgm-edit-selection-bar'), findsNothing);
      expect(focusLabel(), 'BgmIndexEditPage.keys');

      await key(tester, LogicalKeyboardKey.keyJ);
      await key(tester, LogicalKeyboardKey.keyX);
      expect(forum.bodiesOf('exclude'), hasLength(2));
    });

    testWidgets('a button of a row that left the tab', (tester) async {
      final excluded = <int>{};
      final forum = BgmEditForum()
        ..answer = (op, body) => switch (op) {
          'list' => (
            status: 200,
            data: bgmList(_rows(1001, 1003).where((r) => !excluded.contains(r['tid'])).toList()),
          ),
          'exclude' => () {
            excluded.addAll(body['tids']!.split(',').map(int.parse));
            return (status: 200, data: {'n': 1, 'batch': 7});
          }(),
          _ => BgmEditForum.defaultAnswer(op, body),
        };
      await pumpBgmEdit(tester, forum);
      Focus.of(
        tester.element(find.descendant(of: _key('bgm-edit-exclude-1001'), matching: find.byType(Text))),
      ).requestFocus();
      await tester.pump();
      await key(tester, LogicalKeyboardKey.enter);
      expect(_key('bgm-edit-row-1001'), findsNothing);
      expect(focusLabel(), 'BgmIndexEditPage.keys');
      await key(tester, LogicalKeyboardKey.keyJ);
      await key(tester, LogicalKeyboardKey.keyX);
      expect(forum.bodiesOf('exclude').map((e) => e['tids']), ['1001', '1002']);
    });

    testWidgets("a button of a row that left the tab, focused after another row's", (tester) async {
      // A focused button that goes hands the focus to the control of its scope focused before it that is still there,
      // here the next row's exclude, where the next Enter would exclude that row; the page forgets that history before
      // it reads the tab again, so the focus falls to its keys.
      final excluded = <int>{};
      final forum = BgmEditForum()
        ..answer = (op, body) => switch (op) {
          'list' => (
            status: 200,
            data: bgmList(_rows(1001, 1003).where((r) => !excluded.contains(r['tid'])).toList()),
          ),
          'exclude' => () {
            excluded.addAll(body['tids']!.split(',').map(int.parse));
            return (status: 200, data: {'n': 1, 'batch': 7});
          }(),
          _ => BgmEditForum.defaultAnswer(op, body),
        };
      await pumpBgmEdit(tester, forum);
      void focus(String button) =>
          Focus.of(tester.element(find.descendant(of: _key(button), matching: find.byType(Text)))).requestFocus();
      focus('bgm-edit-exclude-1002');
      await tester.pump();
      focus('bgm-edit-exclude-1001');
      await tester.pump();
      await key(tester, LogicalKeyboardKey.enter);
      expect(_key('bgm-edit-row-1001'), findsNothing);
      expect(focusLabel(), 'BgmIndexEditPage.keys');
      // The next Enter is the page's (no cursor row: nothing), not the other row's exclude.
      await key(tester, LogicalKeyboardKey.enter);
      expect(forum.bodiesOf('exclude').map((e) => e['tids']), ['1001']);
    });
  });

  testWidgets('the cursor row has its bar', (tester) async {
    await pumpBgmEdit(tester, BgmEditForum());
    expect(find.byKey(const ValueKey('bgm-edit-cursor-1001')), findsNothing);
    await key(tester, LogicalKeyboardKey.keyJ);
    expect(find.byKey(const ValueKey('bgm-edit-cursor-1001')), findsOneWidget);
    await key(tester, LogicalKeyboardKey.keyJ);
    expect(find.byKey(const ValueKey('bgm-edit-cursor-1001')), findsNothing);
    expect(find.byKey(const ValueKey('bgm-edit-cursor-1002')), findsOneWidget);
  });

  testWidgets('a wide window shows the check boxes before selecting', (tester) async {
    await pumpBgmEdit(tester, BgmEditForum(), size: const Size(1200, 1800));
    expect(_key('bgm-edit-check-1001'), findsOneWidget);
    expect(_key('bgm-edit-selection-bar'), findsNothing);
    await tester.tap(_key('bgm-edit-check-1002'));
    await tester.pumpAndSettle();
    expect(_key('bgm-edit-selection-bar'), findsOneWidget);
    expect(find.text(bgmTr.bgmIndex.edit.selected(n: 1)), findsOneWidget);
  });

  testWidgets('a narrow one only once selecting', (tester) async {
    await pumpBgmEdit(tester, BgmEditForum());
    expect(_key('bgm-edit-check-1001'), findsNothing);
  });

  testWidgets('screen readers: the long press hint; no link while selecting', (tester) async {
    final semantics = tester.ensureSemantics();
    await pumpBgmEdit(tester, BgmEditForum());
    final hints = find.byWidgetPredicate(
      (w) => w is Semantics && w.properties.hintOverrides?.onLongPressHint == bgmTr.bgmIndex.edit.select,
    );
    expect(hints, findsNWidgets(3));
    bool isLink(int tid) => tester.getSemantics(_key('bgm-edit-title-$tid')).flagsCollection.isLink;
    expect(isLink(1001), isTrue);
    await tester.longPress(find.text('[示例字幕组] 示例作品 1001'));
    await tester.pumpAndSettle();
    expect(isLink(1001), isFalse);
    semantics.dispose();
  });

  group('the assignment page keys', () {
    testWidgets('Enter saves while the page has the focus', (tester) async {
      final forum = AssignForum();
      await pumpAssignPage(tester, BgmIndexAssignPage(tid: 1001, repository: forum.repository));
      expect(focusLabel(), 'BgmIndexAssignPage.keys');
      await key(tester, LogicalKeyboardKey.enter);
      expect(forum.bodiesOf('assign').single['sids'], '5001');
    });

    testWidgets('Enter in the search box searches, Escape leaves', (tester) async {
      final forum = AssignForum();
      final results = <Object?>[];
      await pumpAssignPage(tester, BgmIndexAssignPage(tid: 1001, repository: forum.repository), results: results);
      await tester.tap(find.text(assignTr.bgmIndex.assign.sources.search));
      await tester.pumpAndSettle();
      await tester.tap(_key('bgm-assign-query'));
      await tester.pumpAndSettle();
      await tester.testTextInput.receiveAction(TextInputAction.search);
      await tester.pumpAndSettle();
      expect(forum.bodiesOf('assign'), isEmpty);
      await key(tester, LogicalKeyboardKey.enter);
      expect(forum.bodiesOf('assign'), isEmpty);
      // The first Escape is the search box's own (it lets the field go); the next one leaves.
      await key(tester, LogicalKeyboardKey.escape);
      await key(tester, LogicalKeyboardKey.escape);
      expect(find.byType(BgmIndexAssignPage), findsNothing);
      expect(results, [null]);
    });
  });
}

/// Give the editor's page its keys' focus again (a tap on the pager took it).
void _focusPage(WidgetTester tester) {
  FocusManager.instance.rootScope.descendants.firstWhere((n) => n.debugLabel == 'BgmIndexEditPage.keys').requestFocus();
}
