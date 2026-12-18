/// The editor's page of a work: its names and summaries (`mod.js` `S.open`, `op=subject` and `op=override`).
///
/// - Each field of the web page's form (`name_cn`, `name_tw`, `name_hk`, `name_en`, `summary_cn`, `summary_tw`,
///   `summary_en`) shows the fetched text as its hint, and what an editor set as its text.
/// - Saving sends every field as the web page does (`ov[key]`): a written one sets it, an emptied one drops what
///   was set (the plugin unsets a key sent empty), so the fetched text shows again. Told with an undo; the work is
///   read again.
/// - Saving an unchanged form sends nothing; leaving with unsaved text asks first. The form fits a narrow phone.
/// - The hints are the fetched text as stored, not in the member's 简繁 display. Back while a save is on its way
///   keeps the page until the answer; a second press of save meanwhile sends nothing.
/// - A field's clear button pressed from the keyboard leaves the focus in its field (the button goes with the text).
library;

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:talker_flutter/talker_flutter.dart';
import 'package:tsdm_client/features/bgmindex/repository/bgmindex_repository.dart';
import 'package:tsdm_client/features/bgmindex/view/bgmindex_work_edit_page.dart';
import 'package:tsdm_client/i18n/strings.g.dart';
import 'package:tsdm_client/instance.dart';
import 'package:tsdm_client/utils/chinese_display/chinese_converter.dart';
import 'package:tsdm_client/utils/chinese_display/chinese_display.dart';

import 'bgmindex_assign_fakes.dart';

void main() {
  setUpAll(() async {
    talker = TalkerFlutter.init(settings: TalkerSettings(enabled: false));
    await LocaleSettings.setLocale(AppLocale.zhCn);
  });
  setUp(BgmIndexRepository.resetMemory);
  tearDown(() => snackbarKey.currentState?.clearSnackBars());

  Finder field(String key) => find.byKey(ValueKey('bgm-work-field-$key'));
  String textOf(WidgetTester tester, String key) => tester.widget<TextField>(field(key)).controller!.text;
  String? hintOf(WidgetTester tester, String key) => tester.widget<TextField>(field(key)).decoration!.hintText;

  testWidgets('hints, a field set, clearing one, and the undo', (tester) async {
    final forum = AssignForum(
      answer: (op, body) => op == 'subject'
          ? (
              status: 200,
              data: {
                ...assignSample('mod_subject.json'),
                'override': {'name_cn': '示例作品（编辑）', 'name_hk': '示例作品（港）'},
                'threads': 3,
              },
            )
          : null,
    );
    final results = <Object?>[];
    await pumpAssignPage(tester, BgmIndexWorkEditPage(sid: 5001, repository: forum.repository), results: results);
    final t = assignTr.bgmIndex;
    final tr = t.workEdit;

    expect(forum.bodiesOf('subject').single['sid'], '5001');
    expect(find.byKey(const ValueKey('bgm-work-threads')), findsOneWidget);
    expect(find.text(tr.threads(n: 3)), findsOneWidget);
    expect(textOf(tester, 'name_cn'), '示例作品（编辑）');
    expect(textOf(tester, 'name_tw'), '');
    expect(hintOf(tester, 'name_tw'), '示例作品（台）');
    expect(hintOf(tester, 'name_en'), 'Sample Work');
    expect(hintOf(tester, 'summary_en'), 'A sample summary…');
    // Nothing fetched for Hong Kong.
    expect(hintOf(tester, 'name_hk'), tr.nothingFetched);
    expect(find.byKey(const ValueKey('bgm-work-field-summary_tw')), findsOneWidget);

    // Empty the Hong Kong name with its button, write the English one.
    await tester.tap(find.byTooltip(tr.clear(field: tr.fields.nameHk)));
    await tester.pumpAndSettle();
    expect(textOf(tester, 'name_hk'), '');
    await tester.enterText(field('name_en'), '  Sample Work (edited)  ');
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const ValueKey('bgm-work-save')));
    await tester.pumpAndSettle();
    final body = forum.bodiesOf('override').single;
    expect(body['sid'], '5001');
    expect(body['ov[name_cn]'], '示例作品（编辑）');
    expect(body['ov[name_hk]'], '');
    expect(body['ov[name_en]'], 'Sample Work (edited)');
    expect(body['ov[name_tw]'], '');
    expect(body['ov[summary_cn]'], '');
    expect(body.keys.where((k) => k.startsWith('ov[')), hasLength(7));
    expect(assignSnackText(tester), tr.saved);
    expect(forum.bodiesOf('subject'), hasLength(2));

    await tester.tap(find.text(t.actions.undo));
    await tester.pumpAndSettle();
    expect(forum.bodiesOf('undo').single['batch'], '8');
    expect(assignSnackText(tester), assignTr.bgmIndex.edit.undone(n: 1));
    expect(forum.bodiesOf('subject'), hasLength(3));

    // Saved: back closes with a result, asking nothing.
    await tester.pageBack();
    await tester.pumpAndSettle();
    expect(results, [true]);
  });

  testWidgets('nothing changed sends nothing; unsaved text is asked about', (tester) async {
    final forum = AssignForum();
    final results = <Object?>[];
    await pumpAssignPage(tester, BgmIndexWorkEditPage(sid: 5001, repository: forum.repository), results: results);
    final tr = assignTr.bgmIndex.workEdit;

    await tester.tap(find.byKey(const ValueKey('bgm-work-save')));
    await tester.pumpAndSettle();
    expect(forum.bodiesOf('override'), isEmpty);
    expect(assignSnackText(tester), tr.unchanged);

    await tester.enterText(field('summary_cn'), '新的简介');
    await tester.pumpAndSettle();
    await tester.pageBack();
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('bgm-work-discard')), findsOneWidget);
    await tester.tap(find.text(assignTr.general.cancel));
    await tester.pumpAndSettle();
    expect(results, isEmpty);
    expect(textOf(tester, 'summary_cn'), '新的简介');

    await tester.pageBack();
    await tester.pumpAndSettle();
    await tester.tap(find.text(tr.discard));
    await tester.pumpAndSettle();
    expect(results, [null]);
    expect(forum.bodiesOf('override'), isEmpty);
  });

  testWidgets('a narrow phone: the form fits', (tester) async {
    final forum = AssignForum();
    await pumpAssignPage(
      tester,
      BgmIndexWorkEditPage(sid: 5001, repository: forum.repository),
      size: const Size(320, 640),
    );
    expect(find.byKey(const ValueKey('bgm-work-save')), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('Back while the save is on its way: the page stays, then closes with true', (tester) async {
    final answer = Completer<void>();
    final forum = AssignForum(hold: (op) => op == 'override' ? answer.future : null);
    final results = <Object?>[];
    await pumpAssignPage(tester, BgmIndexWorkEditPage(sid: 5001, repository: forum.repository), results: results);

    await tester.enterText(field('name_en'), 'Edited');
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('bgm-work-save')));
    await tester.pump();
    await tester.pageBack();
    // The spinner of the write turns meanwhile: no settling.
    await tester.pump(const Duration(milliseconds: 500));
    // Neither closed nor asked to drop the text that is being saved.
    expect(results, isEmpty);
    expect(find.byKey(const ValueKey('bgm-work-discard')), findsNothing);

    answer.complete();
    await tester.pumpAndSettle();
    expect(forum.bodiesOf('override'), hasLength(1));
    expect(assignSnackText(tester), assignTr.bgmIndex.workEdit.saved);
    await tester.pageBack();
    await tester.pumpAndSettle();
    expect(results, [true]);
    expect(forum.bodiesOf('override'), hasLength(1));
  });

  testWidgets('a second save while the first is on its way sends nothing', (tester) async {
    // The save button stays on while a write is out (it keeps the keyboard's focus): the page drops the second press.
    final answer = Completer<void>();
    final forum = AssignForum(hold: (op) => op == 'override' ? answer.future : null);
    await pumpAssignPage(tester, BgmIndexWorkEditPage(sid: 5001, repository: forum.repository));
    await tester.enterText(field('name_en'), 'Edited');
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('bgm-work-save')));
    await tester.pump();
    await tester.tap(find.byKey(const ValueKey('bgm-work-save')));
    await tester.pump();
    expect(forum.bodiesOf('override'), hasLength(1));
    answer.complete();
    await tester.pumpAndSettle();
    expect(forum.bodiesOf('override'), hasLength(1));
    expect(assignSnackText(tester), assignTr.bgmIndex.workEdit.saved);
  });

  testWidgets('clearing a field from the keyboard keeps the focus in the field', (tester) async {
    // The clear button goes with the text. Without the field taking the focus first, the focus would fall back to
    // the control focused before (here the refresh button), where the next Enter fetches the work again.
    final forum = AssignForum();
    await pumpAssignPage(tester, BgmIndexWorkEditPage(sid: 5001, repository: forum.repository));
    await tester.enterText(field('name_en'), 'Edited');
    await tester.pumpAndSettle();
    void focus(String key) => Focus.of(
      tester.element(find.descendant(of: find.byKey(ValueKey(key)), matching: find.byType(Icon)).first),
    ).requestFocus();
    focus('bgm-work-refresh');
    await tester.pump();
    focus('bgm-work-clear-name_en');
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    expect(textOf(tester, 'name_en'), '');
    expect(find.byKey(const ValueKey('bgm-work-clear-name_en')), findsNothing);
    expect(FocusManager.instance.primaryFocus, tester.widget<TextField>(field('name_en')).focusNode);
    expect(forum.bodiesOf('refresh'), isEmpty);
  });

  testWidgets('the hints are the fetched text as stored, whatever the 简繁 display', (tester) async {
    // A display in Traditional that would turn 简 into 簡 (and 台 stays): the hint of a Simplified field must not.
    ChineseDisplay.instance.useConverters(
      s2t: ChineseConverter.parse('简\t簡\n'),
      t2s: ChineseConverter.parse('簡\t简\n'),
    );
    addTearDown(ChineseDisplay.instance.useConverters);
    final forum = AssignForum();
    await pumpAssignPage(
      tester,
      ChineseDisplayHost(
        mode: ChineseDisplayMode.traditional,
        child: BgmIndexWorkEditPage(sid: 5001, repository: forum.repository),
      ),
    );
    expect(hintOf(tester, 'summary_cn'), '一段示例简介…');
    expect(hintOf(tester, 'summary_tw'), '一段示例簡介…');
  });
}
