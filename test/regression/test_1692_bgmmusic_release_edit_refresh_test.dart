/// Fetching a release's data again from its source (`mod.js` 重新获取资料; `op=refresh`):
///
/// - Told as 已重新获取, or 外部网站限速中，部分资料稍后更新 when an outside site limited the plugin; a fetch that brought
///   nothing says so. A refresh is no batch: no undo. The release is read again after it.
/// - A refusal is told in the web page's words and changes nothing; no answer: not sent again, the release is read
///   again.
/// - While a refresh is on its way nothing else is sent.
library;

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:talker_flutter/talker_flutter.dart';
import 'package:tsdm_client/features/bgmmusic/repository/bgmmusic_mod_repository.dart';
import 'package:tsdm_client/instance.dart';

import 'fixtures/bgmmusic_pages.dart';
import 'fixtures/bgmmusic_x_release_edit.dart';

void main() {
  setUpAll(() async {
    talker = TalkerFlutter.init(settings: TalkerSettings(enabled: false));
    await musicLoadLocales();
  });
  setUp(BgmMusicModRepository.resetMemory);
  tearDown(() => snackbarKey.currentState?.clearSnackBars());

  for (final (name, answer, text) in [
    ('fetched', {'ok': 1, 'limited': false}, () => editT.bgmMusic.releaseEdit.refreshed),
    ('fetched, an outside site limiting', {'ok': 1, 'limited': true}, () => editT.bgmMusic.releaseEdit.refreshLimited),
    ('nothing fetched', {'ok': 0, 'limited': false}, () => editT.bgmMusic.releaseEdit.refreshNothing),
    (
      'nothing fetched, an outside site limiting',
      {'ok': 0, 'limited': true},
      () => editT.general.withNote(
        text: editT.bgmMusic.releaseEdit.refreshNothing,
        note: editT.bgmMusic.errors.limited,
      ),
    ),
  ]) {
    testWidgets('$name: told without an undo, the release read again', (tester) async {
      final editor = ReleaseEditor(answer: (op, _) => op == 'refresh' ? editJson(answer) : null);
      final page = ReleaseEditApp(editor);
      await page.open(tester);
      await editTap(tester, editKey('refresh'));
      expect(editor.bodiesOf('refresh').single, {'sid': '7001'});
      expect(editSnackText(tester), text());
      expect(editSnackAction(tester), isNull, reason: 'a refresh is no batch');
      expect(editor.ops, ['subject', 'refresh', 'subject']);
      await page.back(tester);
      expect(page.results, [true]);
    });
  }

  testWidgets("a refusal: the web page's words, nothing read again", (tester) async {
    final editor = ReleaseEditor(
      answer: (op, _) => op == 'refresh' ? editJson({'error': 'no_permission'}, status: 403) : null,
    );
    final page = ReleaseEditApp(editor);
    await page.open(tester);
    await editTap(tester, editKey('refresh'));
    expect(editSnackText(tester), editT.bgmMusic.writes.noPermission);
    expect(editor.ops, ['subject', 'refresh']);
    await page.back(tester);
    expect(page.results, [null]);
  });

  testWidgets('no answer: not sent again, the release read again', (tester) async {
    final editor = ReleaseEditor(answer: (op, _) => op == 'refresh' ? ReleaseEditor.none : null);
    final page = ReleaseEditApp(editor);
    await page.open(tester);
    await editTap(tester, editKey('refresh'));
    expect(editSnackText(tester), editT.bgmMusic.errors.unknownOutcome);
    expect(editor.ops, ['subject', 'refresh', 'subject']);
    await page.back(tester);
    expect(page.results, [true]);
  });

  testWidgets('the release cannot be read again: said above it, with a retry that reads it', (tester) async {
    var reads = 0;
    final editor = ReleaseEditor(answer: (op, _) => op == 'subject' && reads++ == 1 ? ReleaseEditor.none : null);
    await ReleaseEditApp(editor).open(tester);
    await editTap(tester, editKey('refresh'));
    expect(find.byKey(const ValueKey('bgmmusic-assign-reload-failed')), findsOneWidget);
    expect(find.textContaining(editT.bgmMusic.releaseEdit.reloadFailed), findsOneWidget);
    expect(editKey('head'), findsOneWidget, reason: 'the release as it was stays');
    await tester.tap(find.byKey(const ValueKey('bgmmusic-assign-reload-retry')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('bgmmusic-assign-reload-failed')), findsNothing);
    expect(editor.ops, ['subject', 'refresh', 'subject', 'subject']);
  });

  testWidgets('Back while a refresh is on its way, nothing typed: the page stays until it ended', (tester) async {
    final held = Completer<void>();
    final editor = ReleaseEditor(hold: (op, _) => op == 'refresh' ? held.future : null);
    final page = ReleaseEditApp(editor);
    await page.open(tester);
    await tester.tap(editKey('refresh'));
    await tester.pump();
    await tester.binding.handlePopRoute();
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    expect(editKey('head'), findsOneWidget, reason: 'its outcome decides what the page under it shows');
    expect(page.results, isEmpty);
    held.complete();
    await tester.pumpAndSettle();
    await page.back(tester);
    expect(page.results, [true]);
  });

  testWidgets('while a refresh is on its way, a save or a move sends nothing', (tester) async {
    final held = Completer<void>();
    final editor = ReleaseEditor(hold: (op, _) => op == 'refresh' ? held.future : null);
    await ReleaseEditApp(editor).open(tester);
    await tester.enterText(editKey('field-name'), 'Another');
    await tester.tap(editKey('refresh'));
    await tester.pump();
    await tester.tap(editKey('save'));
    await tester.pump();
    await tester.tap(editKey('move'));
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    expect(editKey('move-from'), findsNothing, reason: 'no pick page');
    expect(editor.ops, ['subject', 'refresh']);
    held.complete();
    await tester.pumpAndSettle();
    expect(editor.ops, ['subject', 'refresh', 'subject']);
  });
}
