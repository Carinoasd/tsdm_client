/// The editor's page of a release of the music index: what the release is (`mod.js` `S.open`, the panel's head).
///
/// - The configuration is read once, then `op=subject` of the release: the cover, the name shown (the Chinese name in
///   the member's script, the release's own name as it is), the artists, the source and date as the plugin says, how
///   many threads, and the web page's 查看 ↗ when the release has a page.
/// - A release typed in by hand is marked so and offers its form instead of a fetch.
/// - A release the index does not have, a member without the editor, and no answer: said, with a retry.
/// - Nothing overflows on a small phone with large text, nor in English; in a wide window the page keeps its width.
library;

import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:talker_flutter/talker_flutter.dart';
import 'package:tsdm_client/features/bgmmusic/repository/bgmmusic_mod_repository.dart';
import 'package:tsdm_client/i18n/strings.g.dart';
import 'package:tsdm_client/instance.dart';
import 'package:tsdm_client/utils/chinese_display/chinese_converter.dart';
import 'package:tsdm_client/utils/chinese_display/chinese_display.dart';

import 'fixtures/bgmmusic_mod_editor.dart';
import 'fixtures/bgmmusic_pages.dart';
import 'fixtures/bgmmusic_x_release_edit.dart';

List<String> _textsOf(WidgetTester tester, Finder of) => [
  for (final w in tester.widgetList(
    find.descendant(of: of, matching: find.byWidgetPredicate((w) => w is Text || w is SelectableText)),
  ))
    switch (w) {
      Text(:final data?) => data,
      SelectableText(:final data?) => data,
      _ => '',
    },
];

void main() {
  setUpAll(() async {
    talker = TalkerFlutter.init(settings: TalkerSettings(enabled: false));
    await musicLoadLocales();
  });
  setUp(BgmMusicModRepository.resetMemory);
  tearDown(() => snackbarKey.currentState?.clearSnackBars());

  testWidgets('what the release is: names, artist, source and date, threads, its page', (tester) async {
    final editor = ReleaseEditor();
    final page = ReleaseEditApp(editor);
    await page.open(tester);
    expect(find.widgetWithText(AppBar, editT.bgmMusic.releaseEdit.title), findsOneWidget);
    expect(_textsOf(tester, editKey('head')), [
      '示例单曲',
      'Sample Single',
      'Alice',
      'Bangumi · 单曲 · 2024-04-01',
      '4 帖',
    ]);
    expect(editKey('manual-mark'), findsNothing);
    // The configuration once, then the release: nothing else is asked to show it.
    expect(editor.gets, hasLength(1));
    expect(editor.ops, ['subject']);
    expect(editor.bodiesOf('subject').single, {'sid': '7001'});
    // A release fetched from a source: a fetch again, no hand-typed form.
    expect(editKey('refresh'), findsOneWidget);
    expect(editKey('manual'), findsNothing);
    expect(editKey('move'), findsOneWidget);
    expect(editKey('save'), findsOneWidget);
    // 查看 ↗: the release's page, outside the app.
    expect(find.byTooltip(editT.bgmMusic.releaseEdit.view), findsOneWidget);
    await tester.tap(editKey('view'));
    await tester.pumpAndSettle();
    expect(page.links, ['https://example.com/subject/7001']);
  });

  testWidgets('a release typed in by hand: marked, its form instead of a fetch, no page to view', (tester) async {
    final editor = ReleaseEditor();
    await ReleaseEditApp(editor).open(tester, sid: editManualSid);
    final tr = editT.bgmMusic.releaseEdit;
    expect(_textsOf(tester, editKey('head')), [
      '示例同人专辑',
      'Sample Doujin',
      'Bob',
      'manual · CD · 2009-08-16',
      '1 帖',
      tr.manualSource,
    ]);
    expect(editKey('manual-mark'), findsOneWidget);
    expect(editKey('manual'), findsOneWidget);
    expect(editKey('refresh'), findsNothing, reason: 'the plugin has nothing to fetch for it');
    expect(editKey('view'), findsNothing, reason: 'it has no page');
  });

  testWidgets('the Chinese name follows the script setting; the own name and the hints stay as stored', (tester) async {
    ChineseDisplay.instance.useConverters(
      t2s: ChineseConverter.parse(File(chineseDisplayT2sAsset).readAsStringSync()),
      s2t: ChineseConverter.parse(File(chineseDisplayS2tAsset).readAsStringSync()),
    );
    addTearDown(ChineseDisplay.instance.useConverters);
    await ReleaseEditApp(ReleaseEditor()).open(tester, chineseDisplay: ChineseDisplayMode.traditional);
    expect(_textsOf(tester, editKey('head')).first, '示例單曲');
    expect(_textsOf(tester, editKey('head'))[1], 'Sample Single');
    expect(editFieldDecoration(tester, 'name_cn').hintText, '示例单曲旧名');
    expect(editFieldText(tester, 'name_cn'), '示例单曲');
  });

  testWidgets('a long fetched text is hinted by its first 300 characters, as the web page does', (tester) async {
    final long = 'A' * 299 + 'BC';
    final editor = ReleaseEditor(
      answer: (op, _) {
        if (op != 'subject') return null;
        final json = jsonDecode(bgmMusicSample('mod_subject.json')) as Map<String, dynamic>;
        (json['auto'] as Map<String, dynamic>)['summary'] = long;
        return editJson(json);
      },
    );
    await ReleaseEditApp(editor).open(tester);
    expect(editFieldDecoration(tester, 'summary').hintText, 'A' * 299 + 'B');
  });

  group('when the release cannot be shown', () {
    testWidgets('one the index does not have: said, the retry asks again', (tester) async {
      final editor = ReleaseEditor(
        answer: (op, _) => op == 'subject' ? editJson({'error': 'no_subject'}, status: 404) : null,
      );
      await ReleaseEditApp(editor).open(tester, sid: 9999);
      expect(find.text(editT.bgmMusic.errors.noSubject), findsOneWidget);
      expect(editKey('head'), findsNothing);
      expect(editKey('save'), findsNothing);
      await tester.tap(find.text(editT.general.retry));
      await tester.pumpAndSettle();
      expect(editor.ops, ['subject', 'subject']);
    });

    testWidgets('an answer without the release is taken as no such release (mod.js)', (tester) async {
      final editor = ReleaseEditor(
        answer: (op, _) => op == 'subject' ? editJson({'item': null, 'src': '', 'threads': 0}) : null,
      );
      await ReleaseEditApp(editor).open(tester);
      expect(find.text(editT.bgmMusic.errors.noSubject), findsOneWidget);
      expect(editKey('head'), findsNothing);
    });

    testWidgets('a member without the editor: said, nothing posted', (tester) async {
      final editor = ReleaseEditor()..page = null;
      await ReleaseEditApp(editor).open(tester);
      // Told as the editor's list tells it, not as a load failure.
      expect(find.byKey(const ValueKey('bgmmusic-no-editor')), findsOneWidget);
      expect(find.text(editT.bgmMusic.edit.noEditor), findsOneWidget);
      expect(find.byKey(const ValueKey('bgmmusic-edit-back')), findsOneWidget);
      expect(editor.ops, isEmpty);
    });

    testWidgets('no answer: the retry shows the release once it comes', (tester) async {
      var first = true;
      final editor = ReleaseEditor(
        answer: (op, _) {
          if (op != 'subject' || !first) return null;
          first = false;
          return ReleaseEditor.none;
        },
      );
      await ReleaseEditApp(editor).open(tester);
      expect(editKey('head'), findsNothing);
      await tester.tap(find.text(editT.general.retry));
      await tester.pumpAndSettle();
      expect(editKey('head'), findsOneWidget);
      // The configuration was read once and kept.
      expect(editor.gets, hasLength(1));
    });
  });

  group('layout', () {
    for (final (name, locale, size, scale) in [
      ('a small phone with large text', AppLocale.zhCn, const Size(360, 760), 1.3),
      ('English on a small phone with large text', AppLocale.en, const Size(360, 800), 1.3),
    ]) {
      testWidgets('$name: nothing overflows, the hand-typed form neither', (tester) async {
        await ReleaseEditApp(ReleaseEditor()).open(tester, locale: locale, size: size, textScale: scale);
        expect(tester.takeException(), isNull);
        await tester.drag(editKey('list'), const Offset(0, -2000));
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
        await tester.pumpWidget(const SizedBox());
        await ReleaseEditApp(ReleaseEditor()).open(
          tester,
          sid: editManualSid,
          locale: locale,
          size: size,
          textScale: scale,
        );
        await editTap(tester, editKey('manual'));
        expect(find.byKey(const ValueKey('bgmmusic-manual-form')), findsOneWidget);
        await tester.drag(editKey('list'), const Offset(0, -3000));
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
      });
    }

    testWidgets('a wide window: the page keeps a readable width, in the middle', (tester) async {
      await ReleaseEditApp(ReleaseEditor()).open(tester, size: const Size(1200, 800));
      final head = tester.getRect(editKey('head'));
      expect(head.width, lessThanOrEqualTo(840));
      expect(head.center.dx, closeTo(600, 1));
      // The save under the content, not at the far side of the window.
      expect(tester.getRect(editKey('save')).right, closeTo(head.right, 1));
      expect(tester.takeException(), isNull);
    });
  });
}
