/// The same-name step of the assign page of the music index's editor (`mod.js` `D.sameStep`): after a save that
/// answers `same`, the threads not matched yet that read as the same title and artist.
///
/// - They are listed by their titles (decoded), all ticked, under a title that says how many; the save is told there.
/// - 跳过 sends nothing more. 一起套用 sends `op=assign` with the ticked threads and the `sids` of the first answer
///   (the ids of what was imported among them), never the addresses again; with none ticked it sends nothing.
/// - Each of the two writes has its own message and undo.
/// - After a hand-typed release the step uses the new release's id.
/// - The page closes after the step, even from a row of the list.
library;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:talker_flutter/talker_flutter.dart';
import 'package:tsdm_client/features/bgmmusic/repository/bgmmusic_mod_repository.dart';
import 'package:tsdm_client/features/bgmmusic/repository/bgmmusic_shared.dart';
import 'package:tsdm_client/instance.dart';

import 'fixtures/bgmmusic_mod_editor.dart';
import 'fixtures/bgmmusic_pages.dart';
import 'fixtures/bgmmusic_s_assign.dart';

void main() {
  setUpAll(() async {
    talker = TalkerFlutter.init(settings: TalkerSettings(enabled: false));
    await musicLoadLocales();
  });
  setUp(BgmMusicModRepository.resetMemory);
  tearDown(() => snackbarKey.currentState?.clearSnackBars());

  /// The first `assign` answers the sample (`same`: threads 2012 and 2005; `sids` 7001 and the imported 3000000003;
  /// partial); the next ones a plain result.
  AssignEditor sameEditor() {
    var assigns = 0;
    return AssignEditor(
      answer: (op, body) {
        if (op != 'assign') return null;
        assigns++;
        return assigns == 1
            ? (status: 200, data: bgmMusicSample('mod_assign.json'))
            : assignJson({
                'n': body['tids']!.split(',').length,
                'batch': 70 + assigns,
                'sids': [7001, 3000000003],
                'same': <Object?>[],
                'partial': false,
              });
      },
    );
  }

  Future<AssignApp> saveWithAddress(WidgetTester tester, AssignEditor editor, {List<int> next = const []}) async {
    final page = AssignApp(editor);
    await page.open(tester, next: next);
    await assignPick(tester, 's7001');
    await assignTab(tester, 'search');
    await assignSource(tester, 'mora');
    await assignPick(tester, 'uhttps://store.example.com/package/101');
    await tester.tap(assignKey('save'));
    await tester.pumpAndSettle();
    return page;
  }

  testWidgets('listed and ticked; applied to the ticked ones with the ids of the first answer', (tester) async {
    final editor = sameEditor();
    final page = await saveWithAddress(tester, editor);
    final tr = assignT.bgmMusic.assign;
    expect(editor.bodiesOf('assign').single, {
      'tids': '2002',
      'sids': '7001',
      'urls': 'https://store.example.com/package/101',
    });

    expect(assignKey('same'), findsOneWidget);
    expect(find.text('还有 2 帖解析出同样的发行'), findsOneWidget);
    // The save is told in the step (a message would be under it).
    final saved = assignT.general.withNote(text: tr.saved(n: 1), note: tr.partial);
    expect(find.descendant(of: assignKey('same'), matching: find.text(saved)), findsOneWidget);
    expect(find.text('[示例] Alice - Sample Single & B-side [MP3]'), findsOneWidget);
    expect(find.text('同名的另一帖'), findsOneWidget);
    for (final tid in [2012, 2005]) {
      expect(tester.widget<CheckboxListTile>(assignKey('same-$tid')).value, isTrue);
    }
    expect(page.results, isEmpty);

    await tester.tap(assignKey('same-2005'));
    await tester.pumpAndSettle();
    expect(tester.widget<CheckboxListTile>(assignKey('same-2005')).value, isFalse);
    await tester.tap(assignKey('same-apply'));
    await tester.pumpAndSettle();

    // The ids the plugin linked (the imported release has one now); the address is not sent again.
    expect(editor.bodiesOf('assign').last, {'tids': '2012', 'sids': '7001,3000000003', 'urls': ''});
    expect(editor.bodiesOf('assign'), hasLength(2));
    expect(page.results, [true]);

    // The first save's message with its undo, then the second one's with its own.
    expect(assignSnackText(tester), saved);
    await tester.tap(find.text(assignT.bgmMusic.actions.undo));
    await tester.pumpAndSettle();
    expect(editor.bodiesOf('undo').single, {'batch': '51'});
  });

  testWidgets("the second write's message has its own undo", (tester) async {
    final editor = sameEditor();
    await saveWithAddress(tester, editor);
    await tester.tap(assignKey('same-apply'));
    await tester.pumpAndSettle();
    expect(editor.bodiesOf('assign').last['tids'], '2012,2005');
    snackbarKey.currentState!.hideCurrentSnackBar();
    await tester.pumpAndSettle();
    expect(assignSnackText(tester), '已指定 2 帖');
    await tester.tap(find.text(assignT.bgmMusic.actions.undo));
    await tester.pumpAndSettle();
    expect(editor.bodiesOf('undo').single, {'batch': '72'});
  });

  testWidgets('skip: nothing more is sent; the page closes with true', (tester) async {
    final editor = sameEditor();
    final page = await saveWithAddress(tester, editor);
    await tester.tap(assignKey('same-skip'));
    await tester.pumpAndSettle();
    expect(editor.bodiesOf('assign'), hasLength(1));
    expect(page.results, [true]);
    expect(assignSnackText(tester), '已指定 1 帖（部分发行没能读取）');
  });

  testWidgets('apply with none ticked sends nothing', (tester) async {
    final editor = sameEditor();
    final page = await saveWithAddress(tester, editor);
    await tester.tap(assignKey('same-2005'));
    await tester.tap(assignKey('same-2012'));
    await tester.pumpAndSettle();
    await tester.tap(assignKey('same-apply'));
    await tester.pumpAndSettle();
    expect(editor.bodiesOf('assign'), hasLength(1));
    expect(page.results, [true]);
  });

  testWidgets('from a row of the list: the page closes after the step instead of going on', (tester) async {
    final editor = sameEditor();
    final page = await saveWithAddress(tester, editor, next: [2003, 2004]);
    await tester.tap(assignKey('same-apply'));
    await tester.pumpAndSettle();
    // The threads of the step may be among the rows to come: the list is read again instead.
    expect(editor.bodiesOf('thread'), hasLength(1));
    expect(page.results, [true]);
  });

  testWidgets('the second write refused: told; the page closes all the same', (tester) async {
    var assigns = 0;
    final editor = AssignEditor(
      answer: (op, _) => op != 'assign'
          ? null
          : (status: 200, data: bgmMusicSample(++assigns == 1 ? 'mod_assign.json' : 'mod_err_busy.json')),
    );
    final page = await saveWithAddress(tester, editor);
    await tester.tap(assignKey('same-apply'));
    await tester.pumpAndSettle();
    expect(page.results, [true]);
    snackbarKey.currentState!.hideCurrentSnackBar();
    await tester.pumpAndSettle();
    expect(assignSnackText(tester), '其他人正在修改，请稍后再试');
  });

  testWidgets('after a hand-typed release: applied with the id of the new release', (tester) async {
    final editor = AssignEditor(
      answer: (op, _) => op == 'manual'
          ? assignJson({
              'n': 1,
              'batch': 52,
              'sid': 3000000004,
              'same': [
                {'tid': 2012, 'subject': '同名的另一帖'},
              ],
              'sids': [3000000004],
            })
          : null,
    );
    final page = AssignApp(editor);
    await page.open(tester);
    final before = bgmMusicChanges.value;
    // A pick made before does not go into the step: the thread is linked to the new release alone.
    await assignPick(tester, 's7001');
    await assignTab(tester, 'manual');
    await tester.ensureVisible(manualKey('save'));
    await tester.tap(manualKey('save'));
    // The form's button turns until the step is answered: no settling.
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    expect(editor.ops.last, 'manual');
    expect(find.text('还有 1 帖解析出同样的发行'), findsOneWidget);
    expect(find.descendant(of: assignKey('same'), matching: find.text('已录入并指定 1 帖')), findsOneWidget);

    await tester.tap(assignKey('same-apply'));
    await tester.pumpAndSettle();
    expect(editor.bodiesOf('assign').single, {'tids': '2012', 'sids': '3000000004', 'urls': ''});
    // The release is not typed in a second time.
    expect(editor.bodiesOf('manual'), hasLength(1));
    expect(page.results, [true]);
    expect(bgmMusicChanges.value, before + 2);
  });
}
