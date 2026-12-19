/// Moving every thread of a release, another account, and the pages that open the editor's page of a release:
///
/// - 整批搬移 (`mod.js` `D.open({move})`, `op=move`): the pick page searches the index (`local`) for the release's own
///   name and cannot pick the release itself; a confirmation names both sides; the move sends the targets by id and by
///   address, is told with an undo, and the page closes with `BgmMusicMoved` of the first target known by its id.
///   Threads left in boards the member does not edit are said, and the page stays then; so it does when every target
///   is known only by its address (the plugin does not tell the id it gave it), and with unsaved text.
/// - Another account: the page starts over for it (what was typed goes, the release stays); a write cut short says
///   so.
/// - The release page that opened it shows the release the threads went to; the wall reads the index again once.
library;

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:talker_flutter/talker_flutter.dart';
import 'package:tsdm_client/features/bgmmusic/repository/bgmmusic_mod_repository.dart';
import 'package:tsdm_client/features/bgmmusic/utils/music_choices_store.dart';
import 'package:tsdm_client/features/bgmmusic/view/bgmmusic_release_edit_page.dart';
import 'package:tsdm_client/features/bgmmusic/view/bgmmusic_wall_page.dart';
import 'package:tsdm_client/features/bgmmusic/widgets/music_shared.dart';
import 'package:tsdm_client/instance.dart';
import 'package:tsdm_client/routes/screen_paths.dart';
import 'package:tsdm_client/shared/models/data_saver_mode.dart';

import 'fixtures/bgmmusic_pages.dart';
import 'fixtures/bgmmusic_r_release.dart';
import 'fixtures/bgmmusic_x_release_edit.dart';

Finder _assign(String what) => find.byKey(ValueKey('bgmmusic-assign-$what'));

Map<String, Object?> _item(int sid, String name, {String url = ''}) => {
  'sid': sid,
  'url': url,
  'link': url,
  'name': name,
  'cn': '',
  'artist': 'Carol',
  'date': '2023-05-06',
  'img': '',
  'pf': 'mora',
  'eps': 0,
};

/// The editor's wall as the plugin lists it after every thread of release 7001 went to [to]: the threads name [to]
/// instead, and 7001, left without a thread, is no longer listed (api.inc.php lists only releases with threads).
Map<String, dynamic> _movedWall(int to) {
  final wall = musicEditorWall();
  for (final t in (wall['threads'] as List).cast<Map<String, dynamic>>()) {
    final sids = (t['sids'] as List).cast<int>();
    if (sids.contains(7001)) t['sids'] = {for (final s in sids) s == 7001 ? to : s}.toList();
  }
  (wall['releases'] as Map).remove('7001');
  return wall;
}

/// Open the move, pick the release keyed [key] (`s<sid>`, `u<address>`) and go on to the confirmation.
Future<void> _pickTarget(WidgetTester tester, String key) async {
  await editTap(tester, editKey('move'));
  await editTap(tester, _assign('check-$key'));
  await tester.tap(find.byKey(const ValueKey('bgmmusic-pick-done')));
  await tester.pumpAndSettle();
}

void main() {
  setUpAll(() async {
    talker = TalkerFlutter.init(settings: TalkerSettings(enabled: false));
    await musicLoadLocales();
  });
  setUp(() {
    BgmMusicModRepository.resetMemory();
    musicReleaseSetUp();
  });
  tearDown(() {
    snackbarKey.currentState?.clearSnackBars();
    musicReleaseTearDown();
  });

  group('moving every thread', () {
    testWidgets('picked in the index, confirmed, told with an undo; the page closes with the target', (tester) async {
      final editor = ReleaseEditor();
      final page = ReleaseEditApp(editor);
      await page.open(tester);
      final tr = editT.bgmMusic.releaseEdit;
      await editTap(tester, editKey('move'));
      // The index searched for the release's own name, as the web page does; the release itself is not offered.
      expect(find.widgetWithText(AppBar, tr.moveTitle), findsOneWidget);
      expect(find.text(tr.moveFrom(n: 4, name: '示例单曲')), findsOneWidget);
      expect(editor.bodiesOf('search').single, {'src': 'local', 'kw': 'Sample Single', 'limit': '25'});
      expect(find.text(editT.bgmMusic.assign.leftOut), findsOneWidget);
      await tester.tap(_assign('check-s7001'));
      await tester.pumpAndSettle();
      expect(_assign('picked-s7001'), findsNothing);
      await editTap(tester, _assign('check-s3000000001'));
      expect(find.text(tr.moveNext(n: 1)), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('bgmmusic-pick-done')));
      await tester.pumpAndSettle();
      expect(editKey('move-confirm'), findsOneWidget);
      expect(find.text(tr.moveConfirmTitle(n: 4)), findsOneWidget);
      expect(find.text(tr.moveConfirmBody(from: '示例单曲', to: 'Sample Import')), findsOneWidget);
      expect(editor.bodiesOf('move'), isEmpty, reason: 'nothing before the confirmation');
      await tester.tap(editKey('move-yes'));
      await tester.pumpAndSettle();
      expect(editor.bodiesOf('move').single, {'sid': '7001', 'sids': '3000000001', 'urls': ''});
      expect(editSnackText(tester), tr.moved(n: 4));
      expect(editSnackAction(tester), editT.bgmMusic.actions.undo);
      expect(page.results.single, isA<BgmMusicMoved>().having((e) => e.sid, 'sid', 3000000001));
      // The undo outlives the page.
      await tester.tap(find.text(editT.bgmMusic.actions.undo));
      await tester.pumpAndSettle();
      expect(editor.bodiesOf('undo').single, {'batch': '60'});
    });

    testWidgets('left at the pick page or at the confirmation: nothing sent, the page stays', (tester) async {
      final editor = ReleaseEditor();
      final page = ReleaseEditApp(editor);
      await page.open(tester);
      await editTap(tester, editKey('move'));
      await tester.tap(find.byKey(const ValueKey('bgmmusic-pick-cancel')));
      await tester.pumpAndSettle();
      await _pickTarget(tester, 's3000000001');
      await tester.tap(find.descendant(of: editKey('move-confirm'), matching: find.text(editT.general.cancel)));
      await tester.pumpAndSettle();
      expect(editor.bodiesOf('move'), isEmpty);
      expect(editKey('head'), findsOneWidget);
      await page.back(tester);
      expect(page.results, [null]);
    });

    testWidgets('threads left in boards the member does not edit: said, the page stays', (tester) async {
      final editor = ReleaseEditor(answer: (op, _) => op == 'move' ? editJson({'n': 1, 'batch': 60}) : null);
      final page = ReleaseEditApp(editor);
      await page.open(tester);
      await _pickTarget(tester, 's3000000001');
      await tester.tap(editKey('move-yes'));
      await tester.pumpAndSettle();
      final tr = editT.bgmMusic.releaseEdit;
      expect(editSnackText(tester), editT.general.withNote(text: tr.moved(n: 1), note: tr.movedSome(n: 3)));
      expect(page.results, isEmpty);
      await page.back(tester);
      expect(page.results, [true]);
    });

    testWidgets('to a release known only by its address: sent as an address, the page stays', (tester) async {
      const url = 'https://store.example.com/album/9';
      final editor = ReleaseEditor(
        answer: (op, _) => op == 'search'
            ? editJson({
                'items': [_item(0, 'Sample Outside', url: url)],
                'limited': false,
              })
            : null,
      );
      final page = ReleaseEditApp(editor);
      await page.open(tester);
      await _pickTarget(tester, 'u$url');
      await tester.tap(editKey('move-yes'));
      await tester.pumpAndSettle();
      expect(editor.bodiesOf('move').single, {'sid': '7001', 'sids': '', 'urls': url});
      expect(page.results, isEmpty, reason: 'its new id is not told: no release to point the page under at');
      await page.back(tester);
      expect(page.results, [true]);
    });

    testWidgets('an address picked first, then a release with an id: the page names the one with the id', (
      tester,
    ) async {
      const url = 'https://store.example.com/album/9';
      final editor = ReleaseEditor(
        answer: (op, _) => op == 'search'
            ? editJson({
                'items': [_item(0, 'Sample Outside', url: url), _item(7003, 'Sample Soundtrack')],
                'limited': false,
              })
            : null,
      );
      final page = ReleaseEditApp(editor);
      await page.open(tester);
      await editTap(tester, editKey('move'));
      await editTap(tester, _assign('check-u$url'));
      await editTap(tester, _assign('check-s7003'));
      await tester.tap(find.byKey(const ValueKey('bgmmusic-pick-done')));
      await tester.pumpAndSettle();
      await tester.tap(editKey('move-yes'));
      await tester.pumpAndSettle();
      expect(editor.bodiesOf('move').single, {'sid': '7001', 'sids': '7003', 'urls': url});
      expect(page.results.single, isA<BgmMusicMoved>().having((e) => e.sid, 'sid', 7003));
    });

    testWidgets('with unsaved names: the page stays, and closes with the target once they are dropped', (tester) async {
      final editor = ReleaseEditor();
      final page = ReleaseEditApp(editor);
      await page.open(tester);
      await tester.enterText(editKey('field-summary'), 'Mine');
      await tester.pump();
      await _pickTarget(tester, 's3000000001');
      await tester.tap(editKey('move-yes'));
      await tester.pumpAndSettle();
      expect(page.results, isEmpty);
      expect(editFieldText(tester, 'summary'), 'Mine');
      await page.back(tester);
      await tester.tap(editKey('discard-yes'));
      await tester.pumpAndSettle();
      expect(page.results.single, isA<BgmMusicMoved>().having((e) => e.sid, 'sid', 3000000001));
    });

    testWidgets('moved, then undone from the message before leaving: the page closes with true, no target', (
      tester,
    ) async {
      final editor = ReleaseEditor();
      final page = ReleaseEditApp(editor);
      await page.open(tester);
      await tester.enterText(editKey('field-summary'), 'Mine');
      await tester.pump();
      await _pickTarget(tester, 's3000000001');
      await tester.tap(editKey('move-yes'));
      await tester.pumpAndSettle();
      expect(page.results, isEmpty, reason: 'the unsaved text keeps the page');
      await tester.tap(find.text(editT.bgmMusic.actions.undo));
      await tester.pumpAndSettle();
      expect(editor.bodiesOf('undo').single, {'batch': '60'});
      expect(editor.bodiesOf('subject'), hasLength(3), reason: 'read again after the move and after the undo');
      await page.back(tester);
      await tester.tap(editKey('discard-yes'));
      await tester.pumpAndSettle();
      expect(page.results, [true], reason: 'the threads are back here: the page under it must not show the target');
    });

    testWidgets('a focused field lets the focus go before the pick page, and does not take it back after', (
      tester,
    ) async {
      final page = ReleaseEditApp(ReleaseEditor());
      await page.open(tester);
      await tester.tap(editKey('field-name'));
      await tester.pump();
      bool focused() => tester
          .widget<EditableText>(
            find.descendant(
              of: editKey('field-name'),
              matching: find.byType(EditableText),
            ),
          )
          .focusNode
          .hasFocus;
      expect(focused(), isTrue);
      await editTap(tester, editKey('move'));
      expect(find.byKey(const ValueKey('bgmmusic-pick-cancel')), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('bgmmusic-pick-cancel')));
      await tester.pumpAndSettle();
      expect(editKey('head'), findsOneWidget);
      // The keyboard would come back with the focus on a phone.
      expect(focused(), isFalse);
    });

    testWidgets('refused: told, the page stays and closes with nothing', (tester) async {
      final editor = ReleaseEditor(
        answer: (op, _) => op == 'move' ? editJson({'error': 'no_permission'}, status: 403) : null,
      );
      final page = ReleaseEditApp(editor);
      await page.open(tester);
      await _pickTarget(tester, 's3000000001');
      await tester.tap(editKey('move-yes'));
      await tester.pumpAndSettle();
      expect(editSnackText(tester), editT.bgmMusic.writes.noPermission);
      await page.back(tester);
      expect(page.results, [null]);
    });

    testWidgets('a release without a thread has nothing to move', (tester) async {
      final editor = ReleaseEditor(
        answer: (op, body) => op == 'subject'
            ? editJson({
                'item': _item(7001, 'Sample Single'),
                'src': 'bgm',
                'auto': <String, Object?>{},
                'override': <String, Object?>{},
                'manual': null,
                'threads': 0,
              })
            : null,
      );
      await ReleaseEditApp(editor).open(tester);
      expect(editEnabled(tester, editKey('move')), isFalse);
      expect(find.text(editT.bgmMusic.releaseEdit.moveNone), findsOneWidget);
    });
  });

  group('another account', () {
    testWidgets('the page starts over for it: what was typed goes, the release stays', (tester) async {
      final editor = ReleaseEditor();
      final page = ReleaseEditApp(editor);
      await page.open(tester);
      await tester.enterText(editKey('field-name'), 'Typed');
      await page.switchTo(tester, 1001);
      expect(editFieldText(tester, 'name'), isEmpty);
      expect(editor.gets, hasLength(2), reason: "the new account's editor page");
      expect(editor.bodiesOf('subject'), [
        {'sid': '7001'},
        {'sid': '7001'},
      ]);
    });

    testWidgets('a save cut short by the change says its outcome is unknown', (tester) async {
      final held = Completer<void>();
      final editor = ReleaseEditor(hold: (op, _) => op == 'override' ? held.future : null);
      final page = ReleaseEditApp(editor);
      await page.open(tester);
      await tester.enterText(editKey('field-name'), 'Typed');
      await tester.pump();
      await tester.tap(editKey('save'));
      await tester.pump();
      editor.uid = 1001;
      page.app.auth.switchTo(1001);
      await tester.pump();
      held.complete();
      await tester.pumpAndSettle();
      expect(editSnackText(tester), editT.bgmMusic.errors.unknownOutcome);
      expect(editor.bodiesOf('override'), hasLength(1));
    });
  });

  group('the pages that open it', () {
    testWidgets('the release page shows the release the threads went to', (tester) async {
      BgmMusicMemory.manage = true;
      final editor = ReleaseEditor(
        answer: (op, _) => op == 'search'
            ? editJson({
                'items': [_item(7003, 'Sample Soundtrack')],
                'limited': false,
              })
            : null,
      );
      final edit = ReleaseEditApp(editor);
      // As the plugin lists it after the move: release 7001 is gone, so nothing may send the page back to it.
      final forum = MusicFakeForum(wall: () => editor.ops.contains('move') ? _movedWall(7003) : musicEditorWall());
      await musicShowRelease(tester, forum, pages: {ScreenPaths.bgmMusicReleaseEdit: edit.page});
      await editTap(tester, find.byKey(const ValueKey('bgmmusic-release-fix')));
      expect(find.byType(BgmMusicReleaseEditPage), findsOneWidget);
      await _pickTarget(tester, 's7003');
      await tester.tap(editKey('move-yes'));
      await tester.pumpAndSettle();
      expect(find.byType(BgmMusicReleaseEditPage), findsNothing);
      expect(musicTextOf(tester, 'bgmmusic-release-name'), '示例原声集');
      expect(forum.walls, 2, reason: 'the index is read again once');
    });

    testWidgets('the move undone from its message: the release page goes back to the release the threads are on', (
      tester,
    ) async {
      BgmMusicMemory.manage = true;
      var moved = false;
      final editor = ReleaseEditor(
        answer: (op, _) {
          if (op == 'move') moved = true;
          if (op == 'undo') moved = false;
          return op == 'search'
              ? editJson({
                  'items': [_item(7003, 'Sample Soundtrack')],
                  'limited': false,
                })
              : null;
        },
      );
      final edit = ReleaseEditApp(editor);
      final forum = MusicFakeForum(wall: () => moved ? _movedWall(7003) : musicEditorWall());
      await musicShowRelease(tester, forum, pages: {ScreenPaths.bgmMusicReleaseEdit: edit.page});
      final name = musicTextOf(tester, 'bgmmusic-release-name');
      await editTap(tester, find.byKey(const ValueKey('bgmmusic-release-fix')));
      await _pickTarget(tester, 's7003');
      await tester.tap(editKey('move-yes'));
      await tester.pumpAndSettle();
      expect(find.byType(BgmMusicReleaseEditPage), findsNothing);
      expect(musicTextOf(tester, 'bgmmusic-release-name'), '示例原声集', reason: 'the index read after the move');
      expect(find.byKey(const ValueKey('bgmmusic-release-missing')), findsNothing);
      await tester.tap(find.text(editT.bgmMusic.actions.undo));
      await tester.pumpAndSettle();
      expect(editor.bodiesOf('undo').single, {'batch': '60'});
      expect(forum.walls, 3);
      expect(musicTextOf(tester, 'bgmmusic-release-name'), name);
    });

    testWidgets('the wall reads the index again once after a save there', (tester) async {
      BgmMusicMemory.manage = true;
      final edit = ReleaseEditApp(ReleaseEditor());
      final forum = MusicFakeForum(wall: musicEditorWall);
      final app = MusicTestApp(forum);
      await app.pump(
        tester,
        (repo) => BgmMusicWallPage(
          fid: 20,
          repository: repo,
          dataSaver: DataSaverMode.always,
          currentUid: () => forum.uid,
        ),
        currentUid: () => forum.uid,
        pages: {ScreenPaths.bgmMusicReleaseEdit: edit.page},
      );
      final editButton = find.descendant(
        of: find.byKey(const ValueKey('bgmmusic-wall-card-r7002')),
        matching: find.byKey(const ValueKey('edit')),
      );
      await editTap(tester, editButton);
      expect(edit.editor.bodiesOf('subject').single, {'sid': '7002'});
      await tester.enterText(editKey('field-name'), 'Another');
      await tester.pump();
      await tester.tap(editKey('save'));
      await tester.pumpAndSettle();
      expect(forum.walls, 1, reason: 'not while the editor is on top');
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(find.byType(BgmMusicReleaseEditPage), findsNothing);
      expect(forum.walls, 2);
    });
  });
}
