/// The keys of the music index editor and its assignment page (their web page's `mod.js` keys, as
/// `BgmMusicEditPage` and `BgmMusicAssignPage` handle them) in the app's list of keyboard shortcuts: j/k or the
/// arrows, space, e, Enter, x, N and P on the editor; Enter and Escape on the assignment page. The page of one
/// release has no keys of its own. The list page shows them in their own group, after the Bangumi index editor's.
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

  test("the catalog lists the music editor's keys", () {
    final entries = {
      for (final e in keyboardShortcutCatalog.where((e) => e.group == KeyboardShortcutGroup.bgmMusicEditor))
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
      KeyboardCommand.bgmMusicAssign: [
        ['E'],
      ],
      KeyboardCommand.bgmMusicTakeBest: [
        ['Enter'],
      ],
      KeyboardCommand.bgmMusicExclude: [
        ['X'],
      ],
      KeyboardCommand.nextPage: [
        ['N'],
      ],
      KeyboardCommand.previousPage: [
        ['P'],
      ],
      KeyboardCommand.bgmMusicSave: [
        ['Enter'],
      ],
      KeyboardCommand.back: [
        ['Esc'],
      ],
    });
    // In the list page's order: after the Bangumi index editor's group.
    final groups = keyboardShortcutCatalog.map((e) => e.group).toList();
    expect(
      groups.indexOf(KeyboardShortcutGroup.bgmMusicEditor),
      greaterThan(groups.lastIndexOf(KeyboardShortcutGroup.bgmIndexEditor)),
    );
  });

  testWidgets('the list page shows them in their own group, in releases', (tester) async {
    tester.view.physicalSize = const Size(900, 8000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(TranslationProvider(child: const MaterialApp(home: KeyboardShortcutsPage())));
    await tester.pumpAndSettle();
    final tr = LocaleSettings.instance.currentTranslations.keyboardShortcutsPage;
    expect(find.text(tr.groups.bgmMusicEditor), findsOneWidget);
    final group = find.ancestor(of: find.text(tr.groups.bgmMusicEditor), matching: find.byType(AppTileGroup));
    for (final text in [
      tr.commands.nextItem,
      tr.commands.previousItem,
      tr.commands.bgmIndexSelect,
      tr.commands.bgmMusicAssign,
      tr.commands.bgmMusicTakeBest,
      tr.commands.bgmMusicExclude,
      tr.commands.nextPage,
      tr.commands.previousPage,
      tr.commands.bgmMusicSave,
      tr.commands.back,
    ]) {
      expect(
        find.descendant(of: group, matching: find.text(text)),
        findsOneWidget,
        reason: text,
      );
    }
    // The music editor's words: releases, not the anime index's works.
    expect(tr.commands.bgmMusicAssign, contains('發行'));
    expect(find.descendant(of: group, matching: find.text('Space')), findsOneWidget);
    expect(find.descendant(of: group, matching: find.text('↓')), findsOneWidget);
  });
}
