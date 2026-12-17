/// The keys of the index editor's page with a keyboard (`mod.js` keydown): j/k or the arrows move, space selects,
/// Enter takes the best candidate of a row that has one and no subject, x excludes (restores on the excluded tab);
/// none of them while a text field has the focus, so the search box takes them as typing.
library;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:talker_flutter/talker_flutter.dart';
import 'package:tsdm_client/features/bgmindex/repository/bgmindex_repository.dart';
import 'package:tsdm_client/features/keyboard/widgets/keyboard_shortcuts_host.dart';
import 'package:tsdm_client/i18n/strings.g.dart';
import 'package:tsdm_client/instance.dart';

import 'bgmindex_edit_fakes.dart';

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

  testWidgets('move, select, take the best candidate, exclude', (tester) async {
    final forum = BgmEditForum();
    await pumpBgmEdit(tester, forum);

    await key(tester, LogicalKeyboardKey.keyJ);
    await key(tester, LogicalKeyboardKey.enter);
    expect(forum.bodiesOf('best').single['tids'], '1001');

    await key(tester, LogicalKeyboardKey.arrowDown);
    // 1002 has no best candidate: Enter does nothing.
    await key(tester, LogicalKeyboardKey.enter);
    expect(forum.bodiesOf('best'), hasLength(1));
    await key(tester, LogicalKeyboardKey.space);
    expect(find.text(bgmTr.bgmIndex.edit.selected(n: 1)), findsOneWidget);
    expect(find.byKey(const ValueKey('bgm-edit-check-1002')), findsOneWidget);

    await key(tester, LogicalKeyboardKey.keyK);
    await key(tester, LogicalKeyboardKey.keyX);
    expect(forum.bodiesOf('exclude').single['tids'], '1001');
  });

  testWidgets('x restores on the excluded tab', (tester) async {
    final forum = BgmEditForum();
    await pumpBgmEdit(tester, forum, tab: 'excluded');
    await key(tester, LogicalKeyboardKey.keyJ);
    await key(tester, LogicalKeyboardKey.keyJ);
    await key(tester, LogicalKeyboardKey.keyX);
    expect(forum.bodiesOf('requeue').single['tids'], '1002');
    expect(forum.bodiesOf('exclude'), isEmpty);
  });

  testWidgets('the search box takes the keys as typing', (tester) async {
    final forum = BgmEditForum();
    await pumpBgmEdit(tester, forum);
    await tester.tap(find.byKey(const ValueKey('bgm-edit-search')));
    await tester.pumpAndSettle();
    await key(tester, LogicalKeyboardKey.keyJ);
    await key(tester, LogicalKeyboardKey.keyX);
    expect(forum.ops, ['list']);
  });

  testWidgets('ending the selection from the bar by keyboard leaves the focus on the page', (tester) async {
    bool onPage() => FocusManager.instance.primaryFocus?.debugLabel == 'BgmIndexEditPage.keys';
    void focus(Finder button) =>
        Focus.of(tester.element(find.descendant(of: button, matching: find.byType(Icon)).first)).requestFocus();
    final forum = BgmEditForum();
    await pumpBgmEdit(tester, forum, fid: 11);
    final wall = find.byKey(const ValueKey('bgm-edit-wall'));

    // Cancel: the focus had been on the wall's button before; it must not fall back there.
    await tester.longPress(find.text('[示例字幕组] 示例作品 1001'));
    await tester.pumpAndSettle();
    focus(wall);
    await tester.pump();
    focus(find.byKey(const ValueKey('bgm-edit-cancel-selection')));
    await tester.pump();
    await key(tester, LogicalKeyboardKey.enter);
    expect(find.byKey(const ValueKey('bgm-edit-selection-bar')), findsNothing);
    expect(onPage(), isTrue, reason: '${FocusManager.instance.primaryFocus}');
    // The page's Enter: no row under the cursor, so nothing is pressed (the wall's button would push a route).
    await key(tester, LogicalKeyboardKey.enter);
    expect(tester.takeException(), isNull);
    expect(forum.ops, ['list']);

    // Select all with every row selected takes them off: the bar goes too.
    await tester.longPress(find.text('[示例字幕组] 示例作品 1001'));
    await tester.pumpAndSettle();
    final selectAll = find.byKey(const ValueKey('bgm-edit-select-all'));
    await tester.tap(selectAll);
    await tester.pumpAndSettle();
    focus(wall);
    await tester.pump();
    focus(selectAll);
    await tester.pump();
    await key(tester, LogicalKeyboardKey.enter);
    expect(find.byKey(const ValueKey('bgm-edit-selection-bar')), findsNothing);
    expect(onPage(), isTrue, reason: '${FocusManager.instance.primaryFocus}');
  });
}
