/// The hand-typed release form of the music index's editor (`mod.js` `manualForm`, `D.manualDraw`; `op=manual`):
///
/// - Its twelve fields in the web form's order, prefilled from what the plugin read from the title; the medium and
///   the kind are lists of the plugin's values.
/// - The name is required: without one nothing is sent and the field says so.
/// - An address that is not http(s) (the source, the cover) would be dropped by the plugin without a word: said under
///   the field as soon as it is typed.
/// - The button sends `op=manual` once with the threads and all twelve `m[…]` keys; told as 「已录入并指定 n 帖」 with an
///   undo. It is off while the request is out.
/// - Every send creates another release: after no answer the form is not sent again, a note says to check first, and
///   only the member's word turns the button on again. A refusal changed nothing: the button comes back.
/// - What was typed stays while another tab shows.
/// - Beside the form the page offers no save of the picks (nor does Enter save them): it would link the thread's
///   links again and drop what was typed. Skip stays.
/// - `BgmMusicManualForm` on its own: an initial form in, the form as typed out.
library;

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:talker_flutter/talker_flutter.dart';
import 'package:tsdm_client/features/bgmmusic/models/bgmmusic_mod.dart';
import 'package:tsdm_client/features/bgmmusic/repository/bgmmusic_mod_repository.dart';
import 'package:tsdm_client/features/bgmmusic/widgets/music_manual_form.dart';
import 'package:tsdm_client/i18n/strings.g.dart';
import 'package:tsdm_client/instance.dart';

import 'fixtures/bgmmusic_mod_editor.dart';
import 'fixtures/bgmmusic_pages.dart';
import 'fixtures/bgmmusic_s_assign.dart';

const _fields = [
  'name',
  'name_cn',
  'artists',
  'date',
  'media',
  'kind',
  'url',
  'image',
  'label',
  'catno',
  'tracks',
  'summary',
];

String _text(WidgetTester tester, String field) => tester.widget<TextField>(manualKey(field)).controller!.text;

InputDecoration _decoration(WidgetTester tester, String field) =>
    tester.widget<TextField>(manualKey(field)).decoration!;

Future<void> _pressSave(WidgetTester tester) async {
  await tester.ensureVisible(manualKey('save'));
  await tester.pumpAndSettle();
  await tester.tap(manualKey('save'));
  await tester.pumpAndSettle();
}

Future<void> _choose(WidgetTester tester, String field, String label) async {
  await tester.ensureVisible(manualKey(field));
  await tester.pumpAndSettle();
  await tester.tap(manualKey(field));
  await tester.pumpAndSettle();
  await tester.tap(find.text(label).last);
  await tester.pumpAndSettle();
}

void main() {
  setUpAll(() async {
    talker = TalkerFlutter.init(settings: TalkerSettings(enabled: false));
    await musicLoadLocales();
  });
  setUp(BgmMusicModRepository.resetMemory);
  tearDown(() => snackbarKey.currentState?.clearSnackBars());

  testWidgets('the twelve fields in order, prefilled, with their labels, hints and lists', (tester) async {
    final editor = AssignEditor();
    await AssignApp(editor).open(tester, size: const Size(800, 3200));
    final tr = assignT.bgmMusic.manual;
    expect(manualKey('form'), findsNothing);
    await assignTab(tester, 'manual');
    // Nothing is asked for showing the form.
    expect(editor.ops, ['thread']);
    // The page says when the form is the way; the form itself (also of the release edit page) does not.
    expect(tester.widget<Text>(manualKey('intro')).data, tr.intro);
    expect(find.descendant(of: manualKey('form'), matching: find.text(tr.intro)), findsNothing);

    for (final field in _fields) {
      expect(manualKey(field), findsOneWidget, reason: field);
    }
    // The web form's order; the medium and the kind share a row.
    double top(String field) => tester.getTopLeft(manualKey(field)).dy;
    final order = [
      for (final f in _fields)
        if (f != 'kind') top(f),
    ];
    expect(order, orderedEquals([...order]..sort()));
    expect(order.toSet(), hasLength(11));
    expect(top('kind'), top('media'));
    expect(tester.getTopLeft(manualKey('kind')).dx, greaterThan(tester.getTopLeft(manualKey('media')).dx));

    // Prefilled from the title as the plugin read it.
    expect(_text(tester, 'name'), 'Sample Single');
    expect(_text(tester, 'artists'), 'Alice');
    expect(_text(tester, 'date'), '2024-04-01');
    expect(_text(tester, 'name_cn'), isEmpty);
    expect(find.descendant(of: manualKey('media'), matching: find.text('CD')), findsOneWidget);
    expect(find.descendant(of: manualKey('kind'), matching: find.text('按曲数')), findsOneWidget);

    expect(_decoration(tester, 'name').labelText, '发行名称 *');
    expect(_decoration(tester, 'name_cn').labelText, '中文名');
    expect(_decoration(tester, 'artists').labelText, '艺术家');
    expect(_decoration(tester, 'date').labelText, '发售日期');
    expect(_decoration(tester, 'date').helperText, '2009-08-16、2009-08 或 2009');
    expect(_decoration(tester, 'url').labelText, '资料来源网址');
    expect(_decoration(tester, 'image').labelText, '封面图片网址');
    expect(_decoration(tester, 'label').labelText, '社团 / 厂牌');
    expect(_decoration(tester, 'catno').labelText, '品番');
    expect(_decoration(tester, 'tracks').labelText, '曲目');
    expect(_decoration(tester, 'tracks').helperText, '每行一首，可写“曲名 | 4:12”；第二张碟写“2-01 曲名”');
    expect(_decoration(tester, 'summary').labelText, '简介');
    expect(find.text(tr.media), findsOneWidget);
    expect(find.descendant(of: manualKey('save'), matching: find.text('保存并指定给此帖')), findsOneWidget);

    // The lists are the plugin's values.
    await tester.tap(manualKey('media'));
    await tester.pumpAndSettle();
    for (final label in ['—', 'CD', '数字发行', '黑胶', '磁带', 'DVD', 'Blu-ray']) {
      expect(find.text(label), findsWidgets, reason: label);
    }
    await tester.tap(find.text('黑胶').last);
    await tester.pumpAndSettle();
    await tester.tap(manualKey('kind'));
    await tester.pumpAndSettle();
    for (final label in ['按曲数', '单曲', '专辑']) {
      expect(find.text(label), findsWidgets, reason: label);
    }
    await tester.tap(find.text('专辑').last);
    await tester.pumpAndSettle();
    expect(find.descendant(of: manualKey('media'), matching: find.text('黑胶')), findsOneWidget);
    expect(find.descendant(of: manualKey('kind'), matching: find.text('专辑')), findsOneWidget);
  });

  testWidgets('what is sent: the thread and all twelve keys as typed; told with an undo; closes with true', (
    tester,
  ) async {
    final editor = AssignEditor();
    final page = AssignApp(editor);
    await page.open(tester, size: const Size(800, 3200));
    await assignTab(tester, 'manual');
    await tester.enterText(manualKey('name_cn'), '示例同人专辑');
    await tester.enterText(manualKey('artists'), 'Alice、Bob');
    await tester.enterText(manualKey('url'), ' https://doujin.example.com/release/1 ');
    await tester.enterText(manualKey('image'), 'https://doujin.example.com/cover/1.jpg');
    await tester.enterText(manualKey('label'), 'Example Circle');
    await tester.enterText(manualKey('catno'), 'EXC-001');
    await tester.enterText(manualKey('tracks'), 'First | 4:12\n2-01 Second');
    await tester.enterText(manualKey('summary'), '一张示例同人专辑');
    await _choose(tester, 'media', '数字发行');
    await _choose(tester, 'kind', '单曲');
    // Addresses the plugin keeps: nothing to say.
    expect(find.text(assignT.bgmMusic.manual.notHttp), findsNothing);
    await _pressSave(tester);

    expect(editor.ops, ['thread', 'manual']);
    expect(editor.bodiesOf('manual').single, {
      'tids': '2002',
      'm[name]': 'Sample Single',
      'm[name_cn]': '示例同人专辑',
      'm[artists]': 'Alice、Bob',
      'm[date]': '2024-04-01',
      'm[media]': 'Digital',
      'm[kind]': 'single',
      'm[url]': ' https://doujin.example.com/release/1 ',
      'm[image]': 'https://doujin.example.com/cover/1.jpg',
      'm[label]': 'Example Circle',
      'm[catno]': 'EXC-001',
      'm[tracks]': 'First | 4:12\n2-01 Second',
      'm[summary]': '一张示例同人专辑',
    });
    expect(assignSnackText(tester), '已录入并指定 1 帖');
    expect(page.results, [true]);
    await tester.tap(find.text(assignT.bgmMusic.actions.undo));
    await tester.pumpAndSettle();
    expect(editor.bodiesOf('undo').single, {'batch': '52'});
  });

  testWidgets('the name is required: nothing sent, said under the field, gone once typed', (tester) async {
    final editor = AssignEditor();
    await AssignApp(editor).open(tester, size: const Size(800, 3200));
    await assignTab(tester, 'manual');
    await tester.enterText(manualKey('name'), '   ');
    await _pressSave(tester);
    expect(editor.bodiesOf('manual'), isEmpty);
    expect(_decoration(tester, 'name').errorText, '请填写发行名称');
    expect(
      tester
          .widget<EditableText>(find.descendant(of: manualKey('name'), matching: find.byType(EditableText)))
          .focusNode
          .hasFocus,
      isTrue,
    );
    // The button is still there to try again.
    expect(assignEnabled(tester, manualKey('save')), isTrue);

    await tester.enterText(manualKey('name'), 'Typed');
    await tester.pump();
    expect(_decoration(tester, 'name').errorText, isNull);
    await _pressSave(tester);
    expect(editor.bodiesOf('manual').single['m[name]'], 'Typed');
  });

  testWidgets('an address that is not http(s): said under its field before sending', (tester) async {
    final editor = AssignEditor();
    await AssignApp(editor).open(tester, size: const Size(800, 3200));
    final note = assignT.bgmMusic.manual.notHttp;
    await assignTab(tester, 'manual');
    expect(_decoration(tester, 'url').errorText, isNull);
    expect(_decoration(tester, 'image').errorText, isNull);

    await tester.enterText(manualKey('url'), 'doujin.example.com/release/1');
    await tester.pump();
    expect(_decoration(tester, 'url').errorText, note);
    expect(_decoration(tester, 'image').errorText, isNull);
    await tester.enterText(manualKey('image'), 'https://doujin.example.com/a b.jpg');
    await tester.pump();
    expect(_decoration(tester, 'image').errorText, note);
    expect(editor.bodiesOf('manual'), isEmpty);

    // As the plugin reads it: trimmed, any case of the scheme.
    await tester.enterText(manualKey('url'), '  HTTPS://doujin.example.com/release/1 ');
    await tester.enterText(manualKey('image'), '');
    await tester.pump();
    expect(_decoration(tester, 'url').errorText, isNull);
    expect(_decoration(tester, 'image').errorText, isNull);

    // It is a note, not a refusal: the member may save all the same, as on the web page.
    await tester.enterText(manualKey('url'), 'ftp://doujin.example.com/1');
    await _pressSave(tester);
    expect(editor.bodiesOf('manual').single['m[url]'], 'ftp://doujin.example.com/1');
  });

  testWidgets('sent once: the button is off while the request is out', (tester) async {
    final answer = Completer<void>();
    final editor = AssignEditor(hold: (op, _) => op == 'manual' ? answer.future : null);
    final page = AssignApp(editor);
    await page.open(tester, size: const Size(800, 3200));
    await assignTab(tester, 'manual');
    await tester.tap(manualKey('save'));
    await tester.pump();
    expect(assignEnabled(tester, manualKey('save')), isFalse);
    await tester.tap(manualKey('save'), warnIfMissed: false);
    await tester.pump();
    // The page's own save shows the write on its way, off.
    expect(assignEnabled(tester, assignKey('save')), isFalse);
    expect(editor.bodiesOf('manual'), hasLength(1));

    answer.complete();
    await tester.pumpAndSettle();
    expect(editor.bodiesOf('manual'), hasLength(1));
    expect(page.results, [true]);
  });

  testWidgets('no answer: not sent again; a note says to check first; the member turns the button on again', (
    tester,
  ) async {
    var answers = false;
    final editor = AssignEditor(answer: (op, _) => op == 'manual' && !answers ? AssignEditor.none : null);
    final page = AssignApp(editor);
    await page.open(tester, size: const Size(800, 3200));
    await assignTab(tester, 'manual');
    await tester.enterText(manualKey('catno'), 'EXC-002');
    await _pressSave(tester);

    expect(assignSnackText(tester), assignT.bgmMusic.errors.unknownOutcome);
    // The thread is read again (what it is linked to now tells), and the form stays with what was typed.
    expect(editor.ops, ['thread', 'manual', 'thread']);
    expect(tester.widget<ChoiceChip>(assignKey('tab-manual')).selected, isTrue);
    expect(_text(tester, 'catno'), 'EXC-002');
    expect(find.descendant(of: manualKey('unknown'), matching: find.text(assignT.bgmMusic.manual.unknown)), findsOne);
    expect(assignEnabled(tester, manualKey('save')), isFalse);
    await tester.tap(manualKey('save'), warnIfMissed: false);
    await tester.pumpAndSettle();
    expect(editor.bodiesOf('manual'), hasLength(1));

    // The member checked: it was not created.
    answers = true;
    await tester.tap(manualKey('unlock'));
    await tester.pumpAndSettle();
    expect(manualKey('unknown'), findsNothing);
    await _pressSave(tester);
    expect(editor.bodiesOf('manual'), hasLength(2));
    expect(editor.bodiesOf('manual').last['m[catno]'], 'EXC-002');
    expect(page.results, [true]);
  });

  testWidgets('a refusal changed nothing: told, the button comes back', (tester) async {
    var refused = true;
    final editor = AssignEditor(
      answer: (op, _) => op == 'manual' && refused ? (status: 200, data: bgmMusicSample('mod_err_no_name.json')) : null,
    );
    await AssignApp(editor).open(tester, size: const Size(800, 3200));
    await assignTab(tester, 'manual');
    await _pressSave(tester);
    expect(assignSnackText(tester), '请填写发行名称');
    expect(manualKey('unknown'), findsNothing);
    expect(assignEnabled(tester, manualKey('save')), isTrue);
    expect(editor.ops, ['thread', 'manual']);
    refused = false;
    await _pressSave(tester);
    expect(editor.bodiesOf('manual'), hasLength(2));
  });

  testWidgets('what was typed stays while another tab shows', (tester) async {
    final editor = AssignEditor();
    await AssignApp(editor).open(tester, size: const Size(800, 3200));
    await assignTab(tester, 'manual');
    await tester.enterText(manualKey('label'), 'Example Circle');
    await assignTab(tester, 'candidates');
    expect(manualKey('label').hitTestable(), findsNothing);
    expect(assignKey('item-s7001'), findsOneWidget);
    await assignTab(tester, 'manual');
    expect(_text(tester, 'label'), 'Example Circle');
    // The list of the other tab is not under the form.
    expect(assignKey('item-s7001'), findsNothing);
  });

  testWidgets('beside the form the page offers no save of the picks, and Enter saves nothing', (tester) async {
    final thread = assignSample('mod_thread.json');
    thread['links'] = [(thread['cands'] as List)[0]];
    final editor = AssignEditor(answer: (op, _) => op == 'thread' ? assignJson(thread) : null);
    final page = AssignApp(editor);
    await page.open(tester, size: const Size(800, 3200));
    // The thread's link starts picked: on the other tabs the page's save is on.
    expect(assignEnabled(tester, assignKey('save')), isTrue);
    await assignTab(tester, 'manual');
    expect(assignKey('save'), findsNothing);
    expect(assignKey('save-hint'), findsNothing);
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    expect(editor.ops, ['thread']);
    expect(page.results, isEmpty);
    // What was typed is what the form's own button sends.
    await tester.enterText(manualKey('name'), 'Typed Album');
    await _pressSave(tester);
    expect(editor.ops, ['thread', 'manual']);
    expect(editor.bodiesOf('manual').single['m[name]'], 'Typed Album');
    expect(page.results, [true]);
  });

  testWidgets('beside the form, opened from a row: Skip stays, the save of the picks does not', (tester) async {
    await AssignApp(AssignEditor()).open(tester, next: [2003], size: const Size(800, 3200));
    await assignTab(tester, 'manual');
    expect(assignKey('skip'), findsOneWidget);
    expect(assignKey('save'), findsNothing);
    await assignTab(tester, 'candidates');
    expect(assignKey('save'), findsOneWidget);
  });

  group('the form on its own', () {
    Future<void> pumpForm(
      WidgetTester tester, {
      required BgmMusicManual initial,
      required Future<BgmMusicManualSent> Function(BgmMusicManual) onSave,
      bool enabled = true,
    }) async {
      LocaleSettings.setLocaleSync(AppLocale.zhCn);
      tester.view.physicalSize = const Size(600, 2000);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        TranslationProvider(
          child: MaterialApp(
            home: Scaffold(
              body: SingleChildScrollView(
                padding: const EdgeInsets.all(16),
                child: BgmMusicManualForm(initial: initial, saveLabel: '保存录入资料', enabled: enabled, onSave: onSave),
              ),
            ),
          ),
        ),
      );
    }

    const stored = BgmMusicManual(
      name: 'Sample Doujin',
      nameCn: '示例同人专辑',
      artists: 'Bob、Carol',
      date: '2009-08',
      media: 'Vinyl',
      kind: 'album',
      url: 'https://doujin.example.com/release/2',
      image: 'https://doujin.example.com/cover/2.jpg',
      label: 'Example Circle',
      catno: 'EXC-010',
      tracks: 'One\n2-01 Two | 3:45',
      summary: '简介一段',
    );

    testWidgets('an initial form in, the form as typed out', (tester) async {
      final sent = <BgmMusicManual>[];
      await pumpForm(
        tester,
        initial: stored,
        onSave: (form) async {
          sent.add(form);
          return BgmMusicManualSent.done;
        },
      );
      expect(find.text('保存录入资料'), findsOneWidget);
      expect(_text(tester, 'name'), 'Sample Doujin');
      expect(_text(tester, 'tracks'), 'One\n2-01 Two | 3:45');
      expect(find.descendant(of: manualKey('media'), matching: find.text('黑胶')), findsOneWidget);
      expect(find.descendant(of: manualKey('kind'), matching: find.text('专辑')), findsOneWidget);

      // Unchanged: every field goes out as it came (the plugin replaces the whole release with the form).
      await tester.tap(manualKey('save'));
      await tester.pumpAndSettle();
      expect(sent.single.toFields(), stored.toFields());

      await tester.enterText(manualKey('name'), 'Renamed');
      await tester.enterText(manualKey('summary'), '');
      // Carried out: the form may be sent again.
      expect(assignEnabled(tester, manualKey('save')), isTrue);
      await tester.tap(manualKey('save'));
      await tester.pumpAndSettle();
      expect(sent.last.toFields(), {...stored.toFields(), 'name': 'Renamed', 'summary': ''});
    });

    testWidgets('a value the lists do not have is taken as none; off when the page says so', (tester) async {
      final sent = <BgmMusicManual>[];
      await pumpForm(
        tester,
        initial: const BgmMusicManual(name: 'X', media: 'MiniDisc', kind: 'ep'),
        enabled: false,
        onSave: (form) async {
          sent.add(form);
          return BgmMusicManualSent.done;
        },
      );
      expect(find.descendant(of: manualKey('media'), matching: find.text('—')), findsOneWidget);
      expect(find.descendant(of: manualKey('kind'), matching: find.text('按曲数')), findsOneWidget);
      expect(assignEnabled(tester, manualKey('save')), isFalse);
      await tester.tap(manualKey('save'), warnIfMissed: false);
      await tester.pumpAndSettle();
      expect(sent, isEmpty);
    });

    testWidgets('unknown outcome: locked until the member says they checked', (tester) async {
      var calls = 0;
      await pumpForm(
        tester,
        initial: stored,
        onSave: (_) async {
          calls++;
          return BgmMusicManualSent.unknown;
        },
      );
      await tester.tap(manualKey('save'));
      await tester.pumpAndSettle();
      expect(manualKey('unknown'), findsOneWidget);
      expect(assignEnabled(tester, manualKey('save')), isFalse);
      await tester.tap(manualKey('unlock'));
      await tester.pumpAndSettle();
      expect(assignEnabled(tester, manualKey('save')), isTrue);
      expect(calls, 1);
    });

    test('which addresses the plugin keeps', () {
      for (final kept in ['', '   ', 'http://example.com/a', ' https://example.com/a?b=1,2 ', 'HTTP://EXAMPLE.COM/']) {
        expect(BgmMusicManualForm.keepsAddress(kept), isTrue, reason: kept);
      }
      for (final dropped in [
        'example.com/a',
        'ftp://example.com/a',
        'https://example.com/a b',
        'https://',
        'see https://example.com/a',
      ]) {
        expect(BgmMusicManualForm.keepsAddress(dropped), isFalse, reason: dropped);
      }
    });
  });
}
