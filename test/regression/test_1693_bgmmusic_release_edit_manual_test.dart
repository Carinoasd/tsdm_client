/// A release typed in by hand, edited with its form (`mod.js` 修改录入资料…; `op=manual` with `sid`):
///
/// - The button shows the hand-typed form with the release's values in place of the names (the web page replaces the
///   panel's form the same way); the names' save bar goes, the form has its own button.
/// - Saving sends the release and all twelve `m[…]` keys, no threads; told as 已保存 with an undo; the form gives way
///   to the release read again.
/// - Leaving the form, or the page, with what was typed unsaved asks first.
/// - No answer: the form stays usable (an edit sent again replaces the same release; only a new release is created
///   anew by every send), the release is read again. A refusal is told in the web page's words.
library;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:talker_flutter/talker_flutter.dart';
import 'package:tsdm_client/features/bgmmusic/repository/bgmmusic_mod_repository.dart';
import 'package:tsdm_client/instance.dart';

import 'fixtures/bgmmusic_pages.dart';
import 'fixtures/bgmmusic_x_release_edit.dart';

Finder _manual(String what) => find.byKey(ValueKey('bgmmusic-manual-$what'));

String _text(WidgetTester tester, String field) => tester.widget<TextField>(_manual(field)).controller!.text;

Future<ReleaseEditApp> _openForm(WidgetTester tester, ReleaseEditor editor) async {
  final page = ReleaseEditApp(editor);
  await page.open(tester, sid: editManualSid, size: const Size(800, 3200));
  await editTap(tester, editKey('manual'));
  return page;
}

void main() {
  setUpAll(() async {
    talker = TalkerFlutter.init(settings: TalkerSettings(enabled: false));
    await musicLoadLocales();
  });
  setUp(BgmMusicModRepository.resetMemory);
  tearDown(() => snackbarKey.currentState?.clearSnackBars());

  testWidgets('the form with the release values in place of the names; nothing asked to show it', (tester) async {
    final editor = ReleaseEditor();
    await _openForm(tester, editor);
    expect(_manual('form'), findsOneWidget);
    expect(editKey('manual-intro'), findsOneWidget);
    expect(editKey('field-name'), findsNothing);
    expect(editKey('save'), findsNothing, reason: "the form's own button saves it");
    expect(editKey('move'), findsNothing);
    expect(_text(tester, 'name'), 'Sample Doujin');
    expect(_text(tester, 'name_cn'), '示例同人专辑');
    expect(_text(tester, 'artists'), 'Bob、Carol');
    expect(_text(tester, 'date'), '2009-08');
    expect(_text(tester, 'url'), 'https://db.example.com/cd/1668');
    expect(_text(tester, 'catno'), 'SMPL-001');
    expect(_text(tester, 'tracks'), 'ON/OFF | 4:12\n2-01 第二张碟的第一首');
    expect(find.text(editT.bgmMusic.releaseEdit.manualSave), findsOneWidget);
    expect(editor.ops, ['subject']);
  });

  testWidgets('saved: the release and all twelve keys, told with an undo, the form gives way', (tester) async {
    final editor = ReleaseEditor();
    final page = await _openForm(tester, editor);
    await tester.enterText(_manual('label'), 'Another Circle');
    await editTap(tester, _manual('save'));
    expect(editor.bodiesOf('manual').single, {
      'sid': '$editManualSid',
      'm[name]': 'Sample Doujin',
      'm[name_cn]': '示例同人专辑',
      'm[artists]': 'Bob、Carol',
      'm[date]': '2009-08',
      'm[media]': 'CD',
      'm[kind]': 'album',
      'm[url]': 'https://db.example.com/cd/1668',
      'm[image]': '',
      'm[label]': 'Another Circle',
      'm[catno]': 'SMPL-001',
      'm[tracks]': 'ON/OFF | 4:12\n2-01 第二张碟的第一首',
      'm[summary]': '手动录入的简介',
    });
    expect(editSnackText(tester), editT.bgmMusic.releaseEdit.saved);
    expect(editSnackAction(tester), editT.bgmMusic.actions.undo);
    expect(_manual('form'), findsNothing);
    expect(editKey('field-name'), findsOneWidget);
    expect(editor.ops, ['subject', 'manual', 'subject']);
    await tester.tap(find.text(editT.bgmMusic.actions.undo));
    await tester.pumpAndSettle();
    expect(editor.bodiesOf('undo').single, {'batch': '53'});
    await page.back(tester);
    expect(page.results, [true]);
  });

  testWidgets('leaving the form with what was typed asks; untouched it simply goes', (tester) async {
    final editor = ReleaseEditor();
    final page = await _openForm(tester, editor);
    await editTap(tester, editKey('manual-cancel'));
    expect(_manual('form'), findsNothing, reason: 'nothing typed: no question');
    await editTap(tester, editKey('manual'));
    await tester.enterText(_manual('catno'), 'SMPL-002');
    await tester.pump();
    await editTap(tester, editKey('manual-cancel'));
    expect(editKey('discard'), findsOneWidget);
    await tester.tap(find.descendant(of: editKey('discard'), matching: find.text(editT.general.cancel)));
    await tester.pumpAndSettle();
    expect(_text(tester, 'catno'), 'SMPL-002');
    // Back from the page asks too.
    await page.back(tester);
    expect(editKey('discard'), findsOneWidget);
    await tester.tap(editKey('discard-yes'));
    await tester.pumpAndSettle();
    expect(page.results, [null]);
    expect(editor.ops, ['subject']);
  });

  testWidgets('opened again, the form starts from the release, not from what was typed and dropped', (tester) async {
    await _openForm(tester, ReleaseEditor());
    await tester.enterText(_manual('catno'), 'SMPL-002');
    await tester.pump();
    await editTap(tester, editKey('manual-cancel'));
    await tester.tap(editKey('discard-yes'));
    await tester.pumpAndSettle();
    await editTap(tester, editKey('manual'));
    expect(_text(tester, 'catno'), 'SMPL-001');
  });

  testWidgets('no answer: told, read again, the form stays and may be sent again', (tester) async {
    var first = true;
    final editor = ReleaseEditor(
      answer: (op, _) {
        if (op != 'manual' || !first) return null;
        first = false;
        return ReleaseEditor.none;
      },
    );
    final page = await _openForm(tester, editor);
    await tester.enterText(_manual('catno'), 'SMPL-002');
    await editTap(tester, _manual('save'));
    expect(editSnackText(tester), editT.bgmMusic.errors.unknownOutcome);
    expect(editor.ops, ['subject', 'manual', 'subject']);
    expect(_manual('form'), findsOneWidget);
    expect(_text(tester, 'catno'), 'SMPL-002', reason: 'what was typed stays under the read');
    expect(_manual('unknown'), findsNothing, reason: 'an edit is not created anew by a send');
    expect(editEnabled(tester, _manual('save')), isTrue);
    await editTap(tester, _manual('save'));
    expect(editor.bodiesOf('manual'), hasLength(2));
    expect(_manual('form'), findsNothing);
    await page.back(tester);
    expect(page.results, [true]);
  });

  testWidgets("a refusal: the web page's words, the form stays", (tester) async {
    final editor = ReleaseEditor(answer: (op, _) => op == 'manual' ? editJson({'error': 'no_name'}) : null);
    final page = await _openForm(tester, editor);
    await editTap(tester, _manual('save'));
    expect(editSnackText(tester), editT.bgmMusic.errors.noName);
    expect(_manual('form'), findsOneWidget);
    expect(editor.ops, ['subject', 'manual']);
    await page.back(tester);
    expect(page.results, [null]);
  });

  testWidgets('a form without a name is not sent', (tester) async {
    final editor = ReleaseEditor();
    await _openForm(tester, editor);
    await tester.enterText(_manual('name'), '   ');
    await editTap(tester, _manual('save'));
    expect(editor.ops, ['subject']);
    expect(find.text(editT.bgmMusic.errors.noName), findsOneWidget);
  });
}
