/// The log of the music editor (`mod.js` `L.drawLog`, `undo`):
///
/// - A batch shows its action by name (an action the app does not know as the plugin names it), who, when, how many
///   items, and its first 8 items, then "… N in all": a thread's title (entities decoded; `#tid` for a thread that is
///   gone) with its state before and after in the plugin's words, or the name of a release that was changed (`#sid`
///   when unknown).
/// - A batch wholly undone says so; any other has an undo button, a cleanup only for a site administrator.
/// - The undo is sent once and tells what it came to; while rows are left its message keeps an undo, which undoes
///   the same batch again. The log is read again after it.
/// - The log has pages and takes no board.
library;

import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tsdm_client/features/bgmmusic/models/bgmmusic_mod.dart';
import 'package:tsdm_client/features/bgmmusic/widgets/music_edit_log.dart';
import 'package:tsdm_client/i18n/strings.g.dart';
import 'package:tsdm_client/routes/screen_paths.dart';
import 'package:tsdm_client/utils/chinese_display/chinese_converter.dart';
import 'package:tsdm_client/utils/chinese_display/chinese_display.dart';

import 'fixtures/bgmmusic_e_edit.dart';
import 'fixtures/bgmmusic_mod_editor.dart';

Finder _in(String key, Finder what) => find.descendant(of: musicEditKey(key), matching: what);

Map<String, Object?> _batch(
  int batch,
  String action, {
  bool undone = false,
  int items = 1,
  String user = 'Alice',
}) => {
  'batch': batch,
  'time': '2026-12-18 20:02',
  'user': user,
  'action': action,
  'undone': undone ? 1 : 0,
  'items': [
    for (var i = 0; i < items; i++)
      {'tid': 2100 + i, 'subject': '[示例] 帖子 ${2100 + i}', 'sid': 0, 'sname': '', 'from': '未匹配', 'to': '已排除'},
  ],
};

Map<String, Object?> _log(List<Map<String, Object?>> rows, {int? total}) => {
  'total': total ?? rows.length,
  'perpage': 30,
  'rows': rows,
};

MusicEditForum _forum(List<Map<String, Object?>> rows, {bool admin = true, Object? Function()? undo}) => MusicEditForum(
  page: musicEditPage(admin: admin),
  answer: (op, body) => switch (op) {
    'log' => _log(rows),
    'undo' when undo != null => undo(),
    _ => MusicEditForum.defaultAnswer(op, body),
  },
);

void main() {
  musicEditSetUp();

  test('the names of the actions, and who may undo what', () {
    BgmMusicLogEntry entry(String action, {bool undone = false}) =>
        BgmMusicLogEntry.fromJson(_batch(1, action, undone: undone))!;
    expect(bgmMusicLogUndoable(entry('assign'), admin: false), isTrue);
    expect(bgmMusicLogUndoable(entry('assign', undone: true), admin: true), isFalse);
    expect(bgmMusicLogUndoable(entry('cleanup'), admin: false), isFalse);
    expect(bgmMusicLogUndoable(entry('cleanup'), admin: true), isTrue);
    expect(bgmMusicLogUndoable(entry('manual'), admin: false), isTrue);
    expect(bgmMusicLogShown, 8);
  });

  testWidgets("the plugin's sample: batches, items, who and when", (tester) async {
    final edit = MusicEditForum();
    await pumpMusicEdit(tester, edit, tab: 'log');
    final t = musicTr.bgmMusic;
    expect(edit.ops, ['log']);
    // The log takes no board and no search, only a page.
    expect(edit.bodiesOf('log').single, {'page': '1'});
    expect(musicEditKey('forum'), findsNothing);
    expect(musicEditKey('search'), findsNothing);

    // A change of a hand-typed release: the release's name, no thread, no arrow.
    expect(_in('log-44', find.text(t.actions.manual)), findsOneWidget);
    expect(_in('log-44', find.text('修改录入资料')), findsOneWidget);
    expect(_in('log-44', find.text('Alice')), findsOneWidget);
    expect(_in('log-44', find.text('2026-12-18 21:05')), findsOneWidget);
    expect(_in('log-44', find.text(t.edit.logItems(n: 1))), findsOneWidget);
    expect(_in('log-44', find.text('示例同人专辑')), findsOneWidget);
    expect(_in('log-44', find.textContaining('→')), findsNothing);
    expect(musicEditKey('log-undo-44'), findsOneWidget);

    // Undone: said so, no button.
    expect(_in('log-43', find.text(t.actions.kOverride)), findsOneWidget);
    expect(_in('log-undone-43', find.text(t.edit.logUndone)), findsOneWidget);
    expect(t.edit.logUndone, '已撤销');
    expect(musicEditKey('log-undo-43'), findsNothing);
    expect(_in('log-43', find.text('示例单曲')), findsOneWidget);

    // A move: threads with their state before and after; a thread that is gone by its id.
    expect(_in('log-42', find.text(t.actions.move)), findsOneWidget);
    expect(_in('log-42', find.text('Bob')), findsOneWidget);
    expect(_in('log-42', find.text(t.edit.logItems(n: 2))), findsOneWidget);
    expect(_in('log-42', find.text('[示例] Carol - Sample Import [FLAC]')), findsOneWidget);
    expect(_in('log-42', find.text('人工：示例专辑 → 人工：Sample Import')), findsOneWidget);
    expect(_in('log-42', find.text('#2010')), findsOneWidget);
    expect(_in('log-42', find.text('自动：示例专辑 → 人工：Sample Import')), findsOneWidget);

    // An assignment: the title decoded, the plugin's sentences as they are.
    expect(_in('log-41', find.text(t.actions.assign)), findsOneWidget);
    expect(_in('log-41', find.text('[示例] Alice - Sample Single & B-side <FLAC>')), findsOneWidget);
    expect(_in('log-41', find.text('未匹配 → 人工：示例单曲、Sample Import')), findsOneWidget);
    expect(_in('log-41', find.text('未收录 → 已排除')), findsOneWidget);
    expect(musicEditKey('log-undo-41'), findsOneWidget);

    // No selection, no pager for one page, and no keys of the lists.
    expect(musicEditKey('next'), findsNothing);
    expect(musicEditKey('total'), findsNothing);
  });

  testWidgets('a thread of the log opens the thread', (tester) async {
    final app = await pumpMusicEdit(tester, MusicEditForum(), tab: 'log');
    await tester.tap(musicEditKey('log-thread-42-2006'));
    await tester.pumpAndSettle();
    expect(app.opened, ['${ScreenPaths.threadV1}?tid=2006']);
  });

  testWidgets('every action by its name; an unknown one as the plugin names it', (tester) async {
    const actions = ['assign', 'exclude', 'requeue', 'confirm', 'rematch', 'move', 'override', 'manual', 'cleanup'];
    final edit = _forum([
      for (final (i, action) in actions.indexed) _batch(10 + i, action),
      _batch(30, 'merge'),
    ]);
    await pumpMusicEdit(tester, edit, tab: 'log');
    final names = ['指定发行', '排除', '重新排队', '确认无误', '重新匹配', '整批搬移', '修改名称', '修改录入资料', '清理错区'];
    for (final (i, name) in names.indexed) {
      expect(_in('log-${10 + i}', find.text(name)), findsOneWidget, reason: actions[i]);
    }
    expect(_in('log-30', find.text('merge')), findsOneWidget);
    expect(musicEditKey('log-undo-30'), findsOneWidget);
  });

  testWidgets('the first 8 items, then the number in all; a release without a name by its id', (tester) async {
    final edit = _forum([
      _batch(21, 'exclude', items: 9),
      _batch(22, 'exclude', items: 8),
      {
        ..._batch(23, 'override'),
        'items': [
          {'tid': 0, 'subject': '', 'sid': 3000000005, 'sname': '', 'from': '', 'to': ''},
        ],
      },
    ]);
    await pumpMusicEdit(tester, edit, tab: 'log');
    final tr = musicTr.bgmMusic.edit;
    expect(_in('log-21', find.text(tr.logItems(n: 9))), findsOneWidget);
    expect(_in('log-21', find.text('[示例] 帖子 2107')), findsOneWidget);
    expect(_in('log-21', find.text('[示例] 帖子 2108')), findsNothing);
    expect(_in('log-21', find.text(tr.logMore(n: 9))), findsOneWidget);
    expect(tr.logMore(n: 9), '… 共 9 项');
    expect(_in('log-22', find.text('[示例] 帖子 2107')), findsOneWidget);
    expect(_in('log-22', find.textContaining('…')), findsNothing);
    expect(_in('log-23', find.text('#3000000005')), findsOneWidget);
  });

  testWidgets("a release's name as it comes: the log does not say its language; a thread's title converted", (
    tester,
  ) async {
    ChineseDisplay.instance.useConverters(
      t2s: ChineseConverter.parse(File(chineseDisplayT2sAsset).readAsStringSync()),
      s2t: ChineseConverter.parse(File(chineseDisplayS2tAsset).readAsStringSync()),
    );
    addTearDown(ChineseDisplay.instance.useConverters);
    final edit = _forum([
      {
        ..._batch(24, 'override'),
        'items': [
          // An original Japanese name without kana: converting it would turn 楽 and 国 into 樂 and 國.
          {'tid': 0, 'subject': '', 'sid': 7003, 'sname': '天国楽園', 'from': '', 'to': ''},
          {'tid': 2002, 'subject': '示例单曲', 'sid': 0, 'sname': '', 'from': '', 'to': ''},
        ],
      },
    ]);
    await pumpMusicEdit(tester, edit, tab: 'log', chineseDisplay: ChineseDisplayMode.traditional);
    expect(_in('log-24', find.text('天国楽園')), findsOneWidget);
    expect(_in('log-24', find.text('天國樂園')), findsNothing);
    expect(_in('log-24', find.text('示例單曲')), findsOneWidget, reason: "the forum's text is in the member's script");
  });

  group('who gets the undo button', () {
    final rows = [_batch(31, 'cleanup', user: 'Carol'), _batch(32, 'exclude'), _batch(33, 'cleanup', undone: true)];

    testWidgets('a site administrator: everything not undone', (tester) async {
      await pumpMusicEdit(tester, _forum(rows), tab: 'log');
      expect(musicEditKey('log-undo-31'), findsOneWidget);
      expect(musicEditKey('log-undo-32'), findsOneWidget);
      expect(musicEditKey('log-undo-33'), findsNothing);
      expect(musicEditKey('log-undone-33'), findsOneWidget);
    });

    testWidgets('anyone else: not a cleanup', (tester) async {
      await pumpMusicEdit(tester, _forum(rows, admin: false), tab: 'log');
      expect(musicEditKey('log-undo-31'), findsNothing);
      expect(musicEditKey('log-undone-31'), findsNothing);
      expect(musicEditKey('log-undo-32'), findsOneWidget);
    });
  });

  group('the undo', () {
    testWidgets('sent once, told, the log read again', (tester) async {
      final edit = _forum([_batch(30, 'exclude')], undo: () => {'n': 10, 'skip': 0, 'left': 0});
      await pumpMusicEdit(tester, edit, tab: 'log');
      final t = musicTr.bgmMusic;
      await tester.tap(musicEditKey('log-undo-30'));
      await tester.pumpAndSettle();
      expect(edit.bodiesOf('undo').single, {'batch': '30'});
      expect(musicSnackText(tester), t.writes.undone(n: 10));
      // Nothing left: the message has no undo of its own.
      expect(find.descendant(of: find.byType(SnackBar), matching: find.text(t.actions.undo)), findsNothing);
      expect(edit.ops, ['log', 'undo', 'log']);
    });

    testWidgets('rows left: the message keeps an undo, which undoes the same batch again', (tester) async {
      final answers = [bgmMusicSample('mod_undo.json'), bgmMusicSample('mod_undo_done.json')];
      final edit = _forum([_batch(30, 'exclude')], undo: () => (status: 200, data: answers.removeAt(0)));
      await pumpMusicEdit(tester, edit, tab: 'log');
      final t = musicTr.bgmMusic;
      await tester.tap(musicEditKey('log-undo-30'));
      await tester.pumpAndSettle();
      expect(musicSnackText(tester), t.writes.undoneSkippedLeft(n: 200, skipped: 3, left: 57));
      expect(edit.ops, ['log', 'undo', 'log']);

      await tester.tap(find.descendant(of: find.byType(SnackBar), matching: find.text(t.actions.undo)));
      await tester.pumpAndSettle();
      expect(edit.bodiesOf('undo'), [
        {'batch': '30'},
        {'batch': '30'},
      ]);
      expect(musicSnackText(tester), t.writes.undone(n: 57));
      expect(find.descendant(of: find.byType(SnackBar), matching: find.text(t.actions.undo)), findsNothing);
      // The log is read again after each part.
      expect(edit.ops, ['log', 'undo', 'log', 'undo', 'log']);
    });

    testWidgets('pressed twice: sent once', (tester) async {
      // The button stays on while its undo is on its way (it keeps the keyboard's focus): the page drops the second
      // press itself, or the batch would be undone twice (the second one skipping every item, told as failed).
      final answer = Completer<void>();
      final edit = _forum([_batch(30, 'exclude')])..hold = (op, body) => op == 'undo' ? answer.future : null;
      await pumpMusicEdit(tester, edit, tab: 'log');
      await tester.tap(musicEditKey('log-undo-30'));
      await tester.pump();
      await tester.tap(musicEditKey('log-undo-30'));
      await tester.pump();
      expect(edit.bodiesOf('undo'), hasLength(1));
      // On its way (a large batch takes the plugin a while): the page shows it is busy and the button spins, still
      // on for the keyboard's focus.
      await tester.pump(const Duration(seconds: 2));
      expect(find.byType(LinearProgressIndicator), findsOneWidget);
      expect(musicEditKey('log-undoing-30'), findsOneWidget);
      expect(tester.widget<TextButton>(musicEditKey('log-undo-30')).onPressed, isNotNull);
      answer.complete();
      await tester.pumpAndSettle();
      expect(edit.bodiesOf('undo'), hasLength(1));
      expect(find.byType(LinearProgressIndicator), findsNothing);
      expect(musicEditKey('log-undoing-30'), findsNothing);
      expect(musicSnackText(tester), musicTr.bgmMusic.writes.undone(n: 57));
    });

    testWidgets('refused: told; nothing sent again or read again', (tester) async {
      final edit = _forum(
        [_batch(30, 'exclude')],
        undo: () => (status: 200, data: bgmMusicSample('mod_err_busy.json')),
      );
      await pumpMusicEdit(tester, edit, tab: 'log');
      await tester.tap(musicEditKey('log-undo-30'));
      await tester.pumpAndSettle();
      expect(musicSnackText(tester), musicTr.bgmMusic.errors.busy);
      expect(edit.ops, ['log', 'undo']);
    });

    testWidgets('without an answer: unknown, not sent again, the log read again', (tester) async {
      final edit = _forum([_batch(30, 'exclude')], undo: () => null);
      await pumpMusicEdit(tester, edit, tab: 'log');
      await tester.tap(musicEditKey('log-undo-30'));
      await tester.pumpAndSettle();
      expect(musicSnackText(tester), musicTr.bgmMusic.errors.unknownOutcome);
      expect(edit.ops, ['log', 'undo', 'log']);
    });
  });

  group('pages', () {
    testWidgets('by the number of batches; no total of threads', (tester) async {
      final edit = MusicEditForum(
        answer: (op, body) => _log([_batch(40 + int.parse(body['page']!), 'exclude')], total: 61),
      );
      await pumpMusicEdit(tester, edit, tab: 'log');
      final tr = musicTr.bgmMusic.edit;
      expect(find.text(tr.pageOf(page: 1, pages: 3)), findsOneWidget);
      expect(musicEditKey('total'), findsNothing);
      await tester.tap(find.byTooltip(tr.nextPage));
      await tester.pumpAndSettle();
      expect(edit.bodiesOf('log').last, {'page': '2'});
      expect(musicEditKey('log-42'), findsOneWidget);
      expect(musicEditKey('log-41'), findsNothing);
    });

    testWidgets('emptied by an undo: its last page', (tester) async {
      var total = 31;
      final edit = MusicEditForum(
        answer: (op, body) {
          if (op != 'log') return {'n': 1, 'skip': 0, 'left': 0};
          final page = int.parse(body['page']!);
          return _log([if (page <= (total + 29) ~/ 30) _batch(40 + page, 'exclude')], total: total);
        },
      );
      await pumpMusicEdit(tester, edit, tab: 'log');
      await tester.tap(musicEditKey('next'));
      await tester.pumpAndSettle();
      expect(musicEditKey('log-42'), findsOneWidget);
      // The site administrator's log lost a batch meanwhile (the plugin prunes old ones).
      total = 30;
      await tester.tap(musicEditKey('log-undo-42'));
      await tester.pumpAndSettle();
      expect(edit.bodiesOf('log').map((b) => b['page']).toList(), ['1', '2', '2', '1']);
      expect(musicEditKey('log-41'), findsOneWidget);
    });

    testWidgets('no record: said so', (tester) async {
      await pumpMusicEdit(tester, _forum([]), tab: 'log');
      expect(find.text(musicTr.bgmMusic.edit.emptyLog), findsOneWidget);
    });
  });

  testWidgets("in English: the actions and the counts translated, the plugin's sentences as they are", (tester) async {
    await pumpMusicEdit(tester, MusicEditForum(), tab: 'log', locale: AppLocale.en);
    final t = musicTr.bgmMusic;
    expect(_in('log-42', find.text('Move all threads')), findsOneWidget);
    expect(_in('log-42', find.text(t.edit.logItems(n: 2))), findsOneWidget);
    expect(_in('log-43', find.text('Undone')), findsOneWidget);
    expect(_in('log-41', find.text('未收录 → 已排除')), findsOneWidget);
  });
}
