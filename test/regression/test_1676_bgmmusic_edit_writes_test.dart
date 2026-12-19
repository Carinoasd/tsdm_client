/// The writes of the music editor's page (`mod.js` `act`, `L.drawBulk`): each sent once, told as the web page's toast
/// 「{action}：{n} 帖」 with an undo for 9 seconds, then the tab and its counts read again.
///
/// - From a row: exclude, confirm (the doubt tab), restore a thread an editor excluded (`requeue`), match a thread the
///   plugin skipped again (`rematch`: "found" or "nothing found" by the answer's releases, with a note when an
///   outside site limited the plugin).
/// - From the selection (a long press selects): assign, the best candidate only for the rows that have one and no
///   release yet, confirm, exclude, and on the excluded tab a restore of whatever is selected. A best candidate that
///   took nothing says so, without an undo.
/// - A swipe excludes, or restores on the excluded tab; not a thread the plugin skipped.
/// - A write in flight blocks a second one. A refusal says the web page's words and changes nothing; a write without
///   an answer has an unknown outcome: not sent again, the tab read again.
library;

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tsdm_client/features/bgmindex/widgets/bgmindex_shared.dart' show bgmIndexUndoShown;

import 'fixtures/bgmmusic_e_edit.dart';
import 'fixtures/bgmmusic_mod_editor.dart';

/// A forum whose `op` [op] is answered [answer] (a sample's name, or null for no answer).
MusicEditForum _answering(String op, String? answer) => MusicEditForum(
  answer: (o, body) => o != op
      ? MusicEditForum.defaultAnswer(o, body)
      : answer == null
      ? null
      : (status: answer.contains('no_') ? 403 : 200, data: bgmMusicSample(answer)),
);

Future<void> _select(WidgetTester tester, int tid) async {
  await tester.longPress(musicEditKey('title-$tid'));
  await tester.pumpAndSettle();
}

void main() {
  musicEditSetUp();

  group('from a row', () {
    testWidgets('exclude: sent once, told with an undo, the tab read again; the undo too', (tester) async {
      final edit = MusicEditForum();
      await pumpMusicEdit(tester, edit);
      final t = musicTr.bgmMusic;
      await tester.tap(musicEditKey('exclude-2001'));
      await tester.pumpAndSettle();
      expect(edit.bodiesOf('exclude').single, {'tids': '2001'});
      expect(musicSnackText(tester), t.writes.done(action: t.actions.exclude, n: 1));
      expect(musicSnackText(tester), '排除：1 帖');
      expect(tester.widget<SnackBar>(find.byType(SnackBar)).duration, bgmIndexUndoShown);
      expect(edit.ops, ['list', 'exclude', 'list']);

      await tester.tap(find.text(t.actions.undo));
      await tester.pumpAndSettle();
      expect(edit.bodiesOf('undo').single, {'batch': '55'});
      expect(musicSnackText(tester), t.writes.undone(n: 57));
      // Read again once after the undo, and nothing sent twice.
      expect(edit.ops, ['list', 'exclude', 'list', 'undo', 'list']);
    });

    testWidgets('confirm on the doubt tab', (tester) async {
      final edit = MusicEditForum();
      await pumpMusicEdit(tester, edit, tab: 'doubt');
      final t = musicTr.bgmMusic;
      await tester.tap(musicEditKey('confirm-2003'));
      await tester.pumpAndSettle();
      expect(edit.bodiesOf('confirm').single, {'tids': '2003'});
      expect(musicSnackText(tester), t.writes.done(action: t.actions.confirm, n: 1));
      expect(edit.ops, ['list', 'confirm', 'list']);
    });

    testWidgets('the excluded tab: restore requeues a thread an editor excluded', (tester) async {
      final edit = MusicEditForum();
      await pumpMusicEdit(tester, edit, tab: 'excluded');
      final t = musicTr.bgmMusic;
      await tester.tap(musicEditKey('requeue-2008'));
      await tester.pumpAndSettle();
      expect(edit.bodiesOf('requeue').single, {'tids': '2008'});
      expect(musicSnackText(tester), t.writes.done(action: t.actions.requeue, n: 3));
      expect(edit.bodiesOf('rematch'), isEmpty);
    });

    testWidgets('the excluded tab: a skipped thread is matched again; found, with the limited note', (tester) async {
      final edit = MusicEditForum();
      await pumpMusicEdit(tester, edit, tab: 'excluded');
      final t = musicTr;
      await tester.tap(musicEditKey('rematch-2009'));
      await tester.pumpAndSettle();
      expect(edit.bodiesOf('rematch').single, {'tids': '2009'});
      expect(edit.bodiesOf('requeue'), isEmpty);
      expect(musicSnackText(tester), '重新匹配：已找到（外部网站限速中）');
      expect(
        musicSnackText(tester),
        t.general.withNote(text: t.bgmMusic.edit.rematchFound, note: t.bgmMusic.edit.rematchLimited),
      );
      expect(edit.ops, ['list', 'rematch', 'list']);
      // Its undo is the batch of the answer.
      await tester.tap(find.text(t.bgmMusic.actions.undo));
      await tester.pumpAndSettle();
      expect(edit.bodiesOf('undo').single, {'batch': '58'});
    });

    testWidgets('matched again: nothing found', (tester) async {
      final edit = _answering('rematch', 'mod_rematch_none.json');
      await pumpMusicEdit(tester, edit, tab: 'excluded');
      await tester.tap(musicEditKey('rematch-2009'));
      await tester.pumpAndSettle();
      expect(musicSnackText(tester), musicTr.bgmMusic.edit.rematchNone);
      expect(musicSnackText(tester), '重新匹配：没有找到');
      expect(edit.ops, ['list', 'rematch', 'list']);
    });

    testWidgets('a swipe excludes; on the excluded tab it restores, but not a skipped thread', (tester) async {
      final edit = MusicEditForum();
      await pumpMusicEdit(tester, edit);
      await tester.drag(musicEditKey('row-2001'), const Offset(-600, 0));
      await tester.pumpAndSettle();
      expect(edit.bodiesOf('exclude').single, {'tids': '2001'});
      // The row stays until the tab says otherwise.
      expect(musicEditKey('row-2001'), findsOneWidget);

      final excluded = MusicEditForum();
      await pumpMusicEdit(tester, excluded, tab: 'excluded');
      await tester.drag(musicEditKey('row-2008'), const Offset(600, 0));
      await tester.pumpAndSettle();
      expect(excluded.bodiesOf('requeue').single, {'tids': '2008'});
      await tester.drag(musicEditKey('row-2009'), const Offset(600, 0), warnIfMissed: false);
      await tester.pumpAndSettle();
      expect(excluded.ops, ['list', 'requeue', 'list']);
    });
  });

  group('from the selection', () {
    testWidgets('a long press selects; the bar counts, selects the page and excludes', (tester) async {
      final edit = MusicEditForum();
      await pumpMusicEdit(tester, edit);
      final t = musicTr.bgmMusic;
      final tr = t.edit;
      expect(musicEditKey('selection-bar'), findsNothing);
      expect(musicEditKey('check-2001'), findsNothing);

      await _select(tester, 2001);
      expect(find.text(tr.selected(n: 1)), findsOneWidget);
      expect(musicEditKey('check-2001'), findsOneWidget);
      // The rows' own actions step aside for the bar's.
      expect(musicEditKey('exclude-2001'), findsNothing);
      // 2001 has no best candidate.
      expect(musicEditKey('batch-best'), findsNothing);
      expect(find.descendant(of: musicEditKey('batch-assign'), matching: find.text('指定发行…')), findsOneWidget);

      await tester.tap(find.byTooltip(tr.selectAll));
      await tester.pumpAndSettle();
      expect(find.text(tr.selected(n: 2)), findsOneWidget);
      expect(musicEditKey('batch-best'), findsOneWidget);
      expect(musicEditKey('batch-confirm'), findsNothing);
      expect(musicEditKey('batch-requeue'), findsNothing);

      await tester.tap(musicEditKey('batch-exclude'));
      await tester.pumpAndSettle();
      expect(edit.bodiesOf('exclude').single, {'tids': '2002,2001'});
      expect(musicSnackText(tester), t.writes.done(action: t.actions.exclude, n: 1));
      // The tab is read again and the selection is over.
      expect(edit.ops, ['list', 'exclude', 'list']);
      expect(musicEditKey('selection-bar'), findsNothing);
      expect(musicEditKey('exclude-2001'), findsOneWidget);
    });

    testWidgets('a tap while selecting selects; the last one off ends selecting; cancel', (tester) async {
      final app = await pumpMusicEdit(tester, MusicEditForum());
      final tr = musicTr.bgmMusic.edit;
      await _select(tester, 2001);
      await tester.tap(musicEditKey('title-2002'));
      await tester.pumpAndSettle();
      expect(find.text(tr.selected(n: 2)), findsOneWidget);
      // The title selects instead of opening the thread.
      expect(app.opened, isEmpty);
      await tester.tap(musicEditKey('check-2002'));
      await tester.pumpAndSettle();
      await tester.tap(musicEditKey('title-2001'));
      await tester.pumpAndSettle();
      expect(musicEditKey('selection-bar'), findsNothing);

      await _select(tester, 2002);
      await tester.tap(musicEditKey('cancel-selection'));
      await tester.pumpAndSettle();
      expect(musicEditKey('selection-bar'), findsNothing);
      expect(musicEditKey('check-2002'), findsNothing);
    });

    testWidgets('the best candidate only for the rows that have one and no release', (tester) async {
      final edit = MusicEditForum(
        answer: (op, body) => op == 'list'
            ? musicList([
                musicRow(2101, best: musicItem(7001, score: 0.9)),
                musicRow(2102, best: musicItem(7002, score: 0.9), links: [musicItem(7003)]),
                musicRow(2103),
              ])
            : MusicEditForum.defaultAnswer(op, body),
      );
      await pumpMusicEdit(tester, edit);
      final t = musicTr.bgmMusic;
      await _select(tester, 2101);
      await tester.tap(find.byTooltip(t.edit.selectAll));
      await tester.pumpAndSettle();
      await tester.tap(musicEditKey('batch-best'));
      await tester.pumpAndSettle();
      expect(edit.bodiesOf('best').single, {'tids': '2101'});
      expect(musicSnackText(tester), t.writes.done(action: t.actions.best, n: 2));
      expect(musicSnackText(tester), '采用最佳候选：2 帖');
      expect(find.text(t.actions.undo), findsOneWidget);
    });

    testWidgets('a best candidate that took nothing says so, with nothing to undo', (tester) async {
      final edit = MusicEditForum(
        answer: (op, body) => op == 'best' ? {'n': 0, 'batch': 60} : MusicEditForum.defaultAnswer(op, body),
      );
      await pumpMusicEdit(tester, edit);
      final t = musicTr.bgmMusic;
      await _select(tester, 2002);
      await tester.tap(musicEditKey('batch-best'));
      await tester.pumpAndSettle();
      expect(edit.bodiesOf('best').single, {'tids': '2002'});
      expect(musicSnackText(tester), t.edit.bestNone);
      expect(find.text(t.actions.undo), findsNothing);
    });

    testWidgets('the queued tab offers the best candidate too', (tester) async {
      final edit = MusicEditForum(
        answer: (op, body) => op == 'list'
            ? musicList([musicRow(2101, status: 0, best: musicItem(7001, score: 0.9))])
            : MusicEditForum.defaultAnswer(op, body),
      );
      await pumpMusicEdit(tester, edit, tab: 'pending');
      await _select(tester, 2101);
      expect(musicEditKey('batch-best'), findsOneWidget);
      expect(musicEditKey('batch-exclude'), findsOneWidget);
    });

    testWidgets('the doubt tab: confirm, and exclude', (tester) async {
      final edit = MusicEditForum();
      await pumpMusicEdit(tester, edit, tab: 'doubt');
      final t = musicTr.bgmMusic;
      await _select(tester, 2003);
      expect(musicEditKey('batch-exclude'), findsOneWidget);
      expect(musicEditKey('batch-best'), findsNothing);
      await tester.tap(musicEditKey('batch-confirm'));
      await tester.pumpAndSettle();
      expect(edit.bodiesOf('confirm').single, {'tids': '2003'});
      expect(musicSnackText(tester), t.writes.done(action: t.actions.confirm, n: 1));
    });

    testWidgets('the excluded tab: the restore requeues whatever is selected, a skipped thread too', (tester) async {
      // A row with a candidate: `mod.js` offers the best candidate on the unmatched and queued tabs only.
      final edit = MusicEditForum(
        answer: (op, body) => op == 'list'
            ? musicList([
                musicRow(2109, status: 4, best: musicItem(7001, score: 0.9)),
                musicRow(2108, status: 5),
              ])
            : MusicEditForum.defaultAnswer(op, body),
      );
      await pumpMusicEdit(tester, edit, tab: 'excluded');
      final t = musicTr.bgmMusic;
      await _select(tester, 2109);
      await tester.tap(find.byTooltip(t.edit.selectAll));
      await tester.pumpAndSettle();
      expect(musicEditKey('batch-assign'), findsOneWidget);
      expect(musicEditKey('batch-best'), findsNothing);
      expect(musicEditKey('batch-exclude'), findsNothing);
      expect(find.descendant(of: musicEditKey('batch-requeue'), matching: find.text('恢复（重新排队）')), findsOneWidget);
      await tester.tap(musicEditKey('batch-requeue'));
      await tester.pumpAndSettle();
      expect(edit.bodiesOf('requeue').single, {'tids': '2109,2108'});
      expect(edit.bodiesOf('rematch'), isEmpty);
      expect(musicSnackText(tester), t.writes.done(action: t.actions.requeue, n: 3));
    });

    testWidgets('a reload that drops every selected row ends selecting', (tester) async {
      var rows = [musicRow(2101), musicRow(2102)];
      final edit = MusicEditForum(
        answer: (op, body) => op == 'list' ? musicList(rows) : MusicEditForum.defaultAnswer(op, body),
      );
      await pumpMusicEdit(tester, edit);
      await _select(tester, 2101);
      rows = [musicRow(2102)];
      await tester.tap(musicEditKey('refresh'));
      await tester.pumpAndSettle();
      expect(musicEditKey('selection-bar'), findsNothing);
      expect(musicEditKey('check-2102'), findsNothing);
    });
  });

  group('one write at a time, and what a failure says', () {
    testWidgets('a second write while one is on its way is told, not sent', (tester) async {
      final slow = Completer<void>();
      final edit = MusicEditForum()..hold = (op, body) => op == 'exclude' ? slow.future : null;
      await pumpMusicEdit(tester, edit);
      await tester.tap(musicEditKey('exclude-2001'));
      await tester.pump();
      expect(find.byType(LinearProgressIndicator), findsOneWidget);
      await tester.tap(musicEditKey('exclude-2002'));
      await tester.pump();
      expect(musicSnackText(tester), musicTr.bgmMusic.edit.busyWriting);
      expect(edit.bodiesOf('exclude'), hasLength(1));
      slow.complete();
      await tester.pumpAndSettle();
      expect(edit.bodiesOf('exclude').single, {'tids': '2001'});
      expect(edit.ops, ['list', 'exclude', 'list']);
    });

    for (final (sample, words) in [
      ('mod_err_busy.json', '其他人正在修改，请稍后再试'),
      ('mod_err_no_permission.json', '没有权限'),
      ('mod_err_no_thread.json', '帖子不在你可编辑的版块'),
      ('mod_err_not_upgraded.json', '论坛的音乐索引还没有完成升级，请联系管理员'),
      ('mod_err_bad_op.json', '操作失败'),
    ]) {
      testWidgets('refused ($sample): the words of it; nothing sent again or read again', (tester) async {
        final edit = MusicEditForum(
          answer: (op, body) => op == 'exclude'
              ? (
                  status: sample.contains('no_') ? 403 : (sample.contains('bad_op') ? 400 : 200),
                  data: bgmMusicSample(sample),
                )
              : MusicEditForum.defaultAnswer(op, body),
        );
        await pumpMusicEdit(tester, edit);
        await tester.tap(musicEditKey('exclude-2001'));
        await tester.pumpAndSettle();
        expect(musicSnackText(tester), words);
        expect(find.text(musicTr.bgmMusic.actions.undo), findsNothing);
        expect(edit.ops, ['list', 'exclude']);
        // The next write goes out: the page is not left busy.
        await tester.tap(musicEditKey('exclude-2002'));
        await tester.pumpAndSettle();
        expect(edit.bodiesOf('exclude'), hasLength(2));
      });
    }

    testWidgets('a refused selection keeps the selection', (tester) async {
      final edit = _answering('exclude', 'mod_err_busy.json');
      await pumpMusicEdit(tester, edit);
      await _select(tester, 2001);
      await tester.tap(musicEditKey('batch-exclude'));
      await tester.pumpAndSettle();
      expect(musicSnackText(tester), musicTr.bgmMusic.errors.busy);
      expect(find.text(musicTr.bgmMusic.edit.selected(n: 1)), findsOneWidget);
    });

    testWidgets('no answer: the outcome is unknown, nothing sent again, the tab read again', (tester) async {
      final edit = _answering('exclude', null);
      await pumpMusicEdit(tester, edit);
      await tester.tap(musicEditKey('exclude-2001'));
      await tester.pumpAndSettle();
      expect(musicSnackText(tester), musicTr.bgmMusic.errors.unknownOutcome);
      expect(edit.ops, ['list', 'exclude', 'list']);
    });

    testWidgets('an answer that is no JSON: unknown too', (tester) async {
      final edit = MusicEditForum(
        answer: (op, body) =>
            op == 'rematch' ? (status: 200, data: '<html>error</html>') : MusicEditForum.defaultAnswer(op, body),
      );
      await pumpMusicEdit(tester, edit, tab: 'excluded');
      await tester.tap(musicEditKey('rematch-2009'));
      await tester.pumpAndSettle();
      expect(musicSnackText(tester), musicTr.bgmMusic.errors.unknownOutcome);
      expect(edit.ops, ['list', 'rematch', 'list']);
    });

    testWidgets("a refused undo says the web page's words and reads nothing again", (tester) async {
      final edit = _answering('undo', 'mod_err_busy.json');
      await pumpMusicEdit(tester, edit);
      await tester.tap(musicEditKey('exclude-2001'));
      await tester.pumpAndSettle();
      await tester.tap(find.text(musicTr.bgmMusic.actions.undo));
      await tester.pumpAndSettle();
      expect(musicSnackText(tester), musicTr.bgmMusic.errors.busy);
      expect(edit.ops, ['list', 'exclude', 'list', 'undo']);
    });
  });

  testWidgets('a narrow phone: the selection bar fits', (tester) async {
    final edit = MusicEditForum();
    await pumpMusicEdit(tester, edit, size: const Size(320, 640));
    await _select(tester, 2002);
    expect(musicEditKey('batch-best'), findsOneWidget);
    expect(musicEditKey('batch-exclude'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
