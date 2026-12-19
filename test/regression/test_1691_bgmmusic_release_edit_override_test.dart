/// The names and the summary an editor sets for a release (`mod.js` `S.open`, 修改名称; `op=override`):
///
/// - Three fields (原名, 中文名, 简介), each with the fetched text as its hint and what an editor set as its value.
/// - Saving sends all three keys: a field written sets it, an emptied field drops what was set. Told as 已保存 with an
///   undo, which undoes the batch and reads the release again; the page then closes with `true`.
/// - Nothing changed sends nothing; unsaved text is asked about on the way out.
/// - A refusal is told and changes nothing; a save without an answer is not sent again, the release is read again.
/// - While a save is on its way the page stays, and a second save sends nothing.
library;

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:talker_flutter/talker_flutter.dart';
import 'package:tsdm_client/features/bgmmusic/repository/bgmmusic_mod_repository.dart';
import 'package:tsdm_client/instance.dart';

import 'fixtures/bgmmusic_pages.dart';
import 'fixtures/bgmmusic_x_release_edit.dart';

Future<void> _save(WidgetTester tester) async {
  await tester.tap(editKey('save'));
  await tester.pumpAndSettle();
}

void main() {
  setUpAll(() async {
    talker = TalkerFlutter.init(settings: TalkerSettings(enabled: false));
    await musicLoadLocales();
  });
  setUp(BgmMusicModRepository.resetMemory);
  tearDown(() => snackbarKey.currentState?.clearSnackBars());

  testWidgets('the fields: the fetched text as the hint, what an editor set as the value', (tester) async {
    await ReleaseEditApp(ReleaseEditor()).open(tester);
    final tr = editT.bgmMusic.releaseEdit;
    expect(editFieldText(tester, 'name'), isEmpty);
    expect(editFieldDecoration(tester, 'name').hintText, 'Sample Single');
    expect(editFieldDecoration(tester, 'name').labelText, tr.fields.name);
    expect(editFieldDecoration(tester, 'name').helperText, isNull);
    expect(editFieldText(tester, 'name_cn'), '示例单曲');
    expect(editFieldDecoration(tester, 'name_cn').hintText, '示例单曲旧名');
    expect(editFieldDecoration(tester, 'name_cn').helperText, tr.set);
    expect(editFieldText(tester, 'summary'), isEmpty);
    expect(editFieldDecoration(tester, 'summary').hintText, '抓取到的简介');
    // The plugin keeps 200 characters of a name, 3000 of the summary.
    expect(tester.widget<TextField>(editKey('field-name')).maxLength, 200);
    expect(tester.widget<TextField>(editKey('field-summary')).maxLength, 3000);
  });

  testWidgets('a name set, another cleared: all three keys sent, told with an undo that reads again', (tester) async {
    final editor = ReleaseEditor();
    final page = ReleaseEditApp(editor);
    await page.open(tester);
    await tester.enterText(editKey('field-name'), '  Sample Single (Remaster) ');
    await tester.tap(editKey('clear-name_cn'));
    await tester.pumpAndSettle();
    expect(editFieldText(tester, 'name_cn'), isEmpty);
    await _save(tester);
    expect(editor.bodiesOf('override').single, {
      'sid': '7001',
      'ov[name]': 'Sample Single (Remaster)',
      'ov[name_cn]': '',
      'ov[summary]': '',
    });
    expect(editSnackText(tester), editT.bgmMusic.releaseEdit.saved);
    expect(editSnackAction(tester), editT.bgmMusic.actions.undo);
    // Read again, so the page shows what the index has now.
    expect(editor.ops, ['subject', 'override', 'subject']);
    await tester.tap(find.text(editT.bgmMusic.actions.undo));
    await tester.pumpAndSettle();
    expect(editor.bodiesOf('undo').single, {'batch': '61'});
    expect(editSnackText(tester), editT.bgmMusic.writes.undone(n: 1));
    expect(editor.ops, ['subject', 'override', 'subject', 'undo', 'subject']);
    await page.back(tester);
    expect(page.results, [true]);
  });

  testWidgets('nothing changed: nothing sent, the page closes with nothing', (tester) async {
    final editor = ReleaseEditor();
    final page = ReleaseEditApp(editor);
    await page.open(tester);
    await _save(tester);
    expect(editSnackText(tester), editT.bgmMusic.releaseEdit.unchanged);
    expect(editor.ops, ['subject']);
    await page.back(tester);
    expect(page.results, [null]);
  });

  testWidgets('unsaved text is asked about: kept on cancel, dropped on discard', (tester) async {
    final editor = ReleaseEditor();
    final page = ReleaseEditApp(editor);
    await page.open(tester);
    await tester.enterText(editKey('field-summary'), 'A summary of my own');
    await page.back(tester);
    expect(editKey('discard'), findsOneWidget);
    await tester.tap(find.text(editT.general.cancel));
    await tester.pumpAndSettle();
    expect(editFieldText(tester, 'summary'), 'A summary of my own');
    expect(page.results, isEmpty);
    await page.back(tester);
    await tester.tap(editKey('discard-yes'));
    await tester.pumpAndSettle();
    expect(page.results, [null]);
    expect(editor.ops, ['subject'], reason: 'nothing was sent');
  });

  testWidgets('a refusal is told and changes nothing', (tester) async {
    final editor = ReleaseEditor(answer: (op, _) => op == 'override' ? editJson({'error': 'busy'}) : null);
    final page = ReleaseEditApp(editor);
    await page.open(tester);
    await tester.enterText(editKey('field-name'), 'Another');
    await _save(tester);
    expect(editSnackText(tester), editT.bgmMusic.errors.busy);
    expect(editor.ops, ['subject', 'override'], reason: 'nothing to read again');
    expect(editFieldText(tester, 'name'), 'Another', reason: 'what was typed stays');
  });

  testWidgets('no answer: not sent again, the release read again, the page closes with true', (tester) async {
    final editor = ReleaseEditor(answer: (op, _) => op == 'override' ? ReleaseEditor.none : null);
    final page = ReleaseEditApp(editor);
    await page.open(tester);
    await tester.enterText(editKey('field-name'), 'Another');
    await _save(tester);
    expect(editSnackText(tester), editT.bgmMusic.errors.unknownOutcome);
    expect(editor.ops, ['subject', 'override', 'subject']);
    // The field the member edited keeps its text under the read.
    expect(editFieldText(tester, 'name'), 'Another');
    await page.back(tester);
    await tester.tap(editKey('discard-yes'));
    await tester.pumpAndSettle();
    expect(page.results, [true]);
  });

  testWidgets('while the save is on its way: Back waits, a second save sends nothing', (tester) async {
    final held = Completer<void>();
    final editor = ReleaseEditor(hold: (op, _) => op == 'override' ? held.future : null);
    final page = ReleaseEditApp(editor);
    await page.open(tester);
    await tester.enterText(editKey('field-name'), 'Another');
    await tester.tap(editKey('save'));
    await tester.pump();
    await tester.tap(editKey('save'));
    await tester.pump();
    // The spinner of the save bar turns meanwhile: no settling.
    await tester.binding.handlePopRoute();
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    expect(editKey('list'), findsOneWidget, reason: 'the page stays');
    expect(editor.bodiesOf('override'), hasLength(1));
    held.complete();
    await tester.pumpAndSettle();
    expect(page.results, isEmpty);
    await page.back(tester);
    expect(page.results, [true]);
  });
}
