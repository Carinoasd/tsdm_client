/// The keys of the Bangumi index editor and its assignment page (the web page's `mod.js` keys) in the app's list of
/// keyboard shortcuts: j/k or the arrows, space, e, Enter, x, N and P on the editor; Enter and Escape on the
/// assignment page. The list page shows them in their own group.
library;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tsdm_client/features/keyboard/models/keyboard_shortcut_catalog.dart';
import 'package:tsdm_client/features/keyboard/view/keyboard_shortcuts_page.dart';
import 'package:tsdm_client/i18n/strings.g.dart';
import 'package:tsdm_client/widgets/app_surface.dart';

void main() {
  // Loaded outside the widget test: the locale's deferred library does not load inside its fake time.
  setUpAll(() => LocaleSettings.setLocale(AppLocale.zhTw));

  test("the catalog lists the editor's keys", () {
    final entries = {
      for (final e in keyboardShortcutCatalog.where((e) => e.group == KeyboardShortcutGroup.bgmIndexEditor))
        e.command: e.alternatives,
    };
    expect(entries, {
      KeyboardCommand.nextItem: [
        ['J'],
        ['↓'],
      ],
      KeyboardCommand.previousItem: [
        ['K'],
        ['↑'],
      ],
      KeyboardCommand.bgmIndexSelect: [
        ['Space'],
      ],
      KeyboardCommand.bgmIndexAssign: [
        ['E'],
      ],
      KeyboardCommand.bgmIndexTakeBest: [
        ['Enter'],
      ],
      KeyboardCommand.bgmIndexExclude: [
        ['X'],
      ],
      KeyboardCommand.nextPage: [
        ['N'],
      ],
      KeyboardCommand.previousPage: [
        ['P'],
      ],
      KeyboardCommand.bgmIndexSave: [
        ['Enter'],
      ],
      KeyboardCommand.back: [
        ['Esc'],
      ],
    });
  });

  testWidgets('the list page shows them in their own group', (tester) async {
    tester.view.physicalSize = const Size(900, 6000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(TranslationProvider(child: const MaterialApp(home: KeyboardShortcutsPage())));
    await tester.pumpAndSettle();
    final tr = LocaleSettings.instance.currentTranslations.keyboardShortcutsPage;
    expect(find.text(tr.groups.bgmIndexEditor), findsOneWidget);
    // Within the group: the music index editor's group lists some of the same keys and commands.
    final group = find.ancestor(of: find.text(tr.groups.bgmIndexEditor), matching: find.byType(AppTileGroup));
    for (final text in [
      tr.commands.bgmIndexSelect,
      tr.commands.bgmIndexAssign,
      tr.commands.bgmIndexTakeBest,
      tr.commands.bgmIndexExclude,
      tr.commands.bgmIndexSave,
    ]) {
      expect(find.descendant(of: group, matching: find.text(text)), findsOneWidget);
    }
    expect(find.descendant(of: group, matching: find.text('Space')), findsOneWidget);
  });
}
