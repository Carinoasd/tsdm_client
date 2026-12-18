/// The log tab of the index editor's page (`mod.js` `L.drawLog`): each batch with its action, user, time, item count,
/// 「已撤销」 once undone, and an undo unless undone or a cleanup of misfiled threads for a member who is no
/// administrator (the plugin would skip all of it); its first 8 items (a thread's title with its state before and
/// after, or a subject's name), then the count of all of them. An undo sends its batch once (a second press while it
/// is on its way is ignored) and reads the log again, also when no answer came (it may have been carried out).
library;

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:talker_flutter/talker_flutter.dart';
import 'package:tsdm_client/features/bgmindex/models/bgmindex.dart';
import 'package:tsdm_client/features/bgmindex/repository/bgmindex_repository.dart';
import 'package:tsdm_client/features/bgmindex/widgets/bgmindex_shared.dart';
import 'package:tsdm_client/features/bgmindex/widgets/edit_log.dart';
import 'package:tsdm_client/i18n/strings.g.dart';
import 'package:tsdm_client/instance.dart';

import 'bgmindex_edit_fakes.dart';

Map<String, Object?> _item(int tid) => {
  'tid': tid,
  'subject': '示例帖子 $tid',
  'sid': 0,
  'sname': '',
  'from': '未匹配',
  'to': '已排除',
};

Map<String, Object?> _log() => {
  'total': 4,
  'perpage': 30,
  'rows': [
    {
      'batch': 30,
      'time': '2026-12-17 20:44',
      'user': 'Bob',
      'action': 'exclude',
      'undone': 0,
      'items': [for (var tid = 1001; tid <= 1010; tid++) _item(tid)],
    },
    {
      'batch': 29,
      'time': '2026-12-17 20:40',
      'user': 'Alice',
      'action': 'cleanup',
      'undone': 0,
      'items': [_item(1011)],
    },
    {
      'batch': 28,
      'time': '2026-12-17 20:30',
      'user': 'Bob',
      'action': 'assign',
      'undone': 1,
      'items': [_item(1012)],
    },
    {
      'batch': 27,
      'time': '2026-12-17 20:20',
      'user': 'Bob',
      'action': 'override',
      'undone': 0,
      'items': [
        {'tid': 0, 'subject': '', 'sid': 5001, 'sname': '示例作品', 'from': '', 'to': ''},
      ],
    },
  ],
};

void main() {
  setUpAll(() async {
    talker = TalkerFlutter.init(settings: TalkerSettings(enabled: false));
    await LocaleSettings.setLocale(AppLocale.zhCn);
  });
  setUp(BgmIndexRepository.resetMemory);
  tearDown(() => snackbarKey.currentState?.clearSnackBars());

  BgmEditForum forum({required bool admin}) =>
      BgmEditForum(page: bgmEditorPage(bgmConf(admin: admin)))
        ..answer = (op, body) => switch (op) {
          'log' => (status: 200, data: _log()),
          'undo' => (status: 200, data: {'n': 10, 'skip': 0}),
          _ => BgmEditForum.defaultAnswer(op, body),
        };

  test('the undo rules', () {
    const plain = BgmIndexLogEntry(batch: 1, action: 'exclude');
    const cleanup = BgmIndexLogEntry(batch: 2, action: 'cleanup');
    const undone = BgmIndexLogEntry(batch: 3, action: 'exclude', undone: true);
    expect(bgmIndexLogUndoable(plain, admin: false), isTrue);
    expect(bgmIndexLogUndoable(cleanup, admin: false), isFalse);
    expect(bgmIndexLogUndoable(cleanup, admin: true), isTrue);
    expect(bgmIndexLogUndoable(undone, admin: true), isFalse);
  });

  testWidgets('an administrator: undo everything not undone', (tester) async {
    final editor = forum(admin: true);
    await pumpBgmEdit(tester, editor, tab: 'log');
    final t = bgmTr.bgmIndex;
    expect(editor.ops, ['log']);
    expect(find.text(t.actions.exclude), findsOneWidget);
    expect(find.text(t.actions.cleanup), findsOneWidget);
    expect(find.text(t.actions.assign), findsOneWidget);
    expect(find.text(t.actions.kOverride), findsOneWidget);
    expect(find.text(t.edit.logItems(n: 10)), findsOneWidget);

    expect(find.byKey(const ValueKey('bgm-edit-log-undo-30')), findsOneWidget);
    expect(find.byKey(const ValueKey('bgm-edit-log-undo-29')), findsOneWidget);
    expect(find.byKey(const ValueKey('bgm-edit-log-undo-28')), findsNothing);
    expect(find.byKey(const ValueKey('bgm-edit-log-undone-28')), findsOneWidget);
    expect(find.text(t.edit.logUndone), findsOneWidget);

    // The first 8 items, then the count.
    expect(find.text('示例帖子 1008'), findsOneWidget);
    expect(find.text('示例帖子 1009'), findsNothing);
    expect(find.text(t.edit.logMore(n: 10)), findsOneWidget);
    expect(find.text('未匹配 → 已排除'), findsNWidgets(10));
    // A change of a subject's names: the subject.
    expect(find.text('示例作品'), findsOneWidget);
    // The log has no selection bar and no paging for a single page.
    expect(find.byTooltip(t.edit.nextPage), findsNothing);

    await tester.tap(find.byKey(const ValueKey('bgm-edit-log-undo-30')));
    await tester.pumpAndSettle();
    expect(editor.bodiesOf('undo').single['batch'], '30');
    expect(bgmSnackText(tester), t.edit.undone(n: 10));
    expect(editor.ops, ['log', 'undo', 'log']);
  });

  testWidgets('no administrator: a cleanup cannot be undone', (tester) async {
    final editor = forum(admin: false);
    await pumpBgmEdit(tester, editor, tab: 'log');
    expect(find.byKey(const ValueKey('bgm-edit-log-undo-30')), findsOneWidget);
    expect(find.byKey(const ValueKey('bgm-edit-log-undo-29')), findsNothing);
    expect(find.byKey(const ValueKey('bgm-edit-log-undo-27')), findsOneWidget);
  });

  testWidgets('a refused undo is told; nothing resent', (tester) async {
    final editor = forum(admin: false)
      ..answer = (op, body) => switch (op) {
        'log' => (status: 200, data: _log()),
        _ => (status: 403, data: {'error': 'no_permission'}),
      };
    await pumpBgmEdit(tester, editor, tab: 'log');
    await tester.tap(find.byKey(const ValueKey('bgm-edit-log-undo-30')));
    await tester.pumpAndSettle();
    expect(bgmSnackText(tester), bgmTr.bgmIndex.edit.writeNoPermission);
    expect(editor.ops, ['log', 'undo']);
  });

  testWidgets('an undo pressed twice is sent once', (tester) async {
    // The log's undo button stays on while its undo is on its way (it keeps the keyboard's focus): the page drops the
    // second press itself, or the batch would be undone twice (the second one skipping every item, told as failed).
    final answer = Completer<void>();
    final editor = forum(admin: true)..hold = (op) => op == 'undo' ? answer.future : null;
    await pumpBgmEdit(tester, editor, tab: 'log');
    await tester.tap(find.byKey(const ValueKey('bgm-edit-log-undo-30')));
    await tester.pump();
    await tester.tap(find.byKey(const ValueKey('bgm-edit-log-undo-30')));
    await tester.pump();
    expect(editor.bodiesOf('undo'), hasLength(1));
    answer.complete();
    await tester.pumpAndSettle();
    expect(editor.bodiesOf('undo').single['batch'], '30');
    expect(bgmSnackText(tester), bgmTr.bgmIndex.edit.undone(n: 10));
  });

  testWidgets('an undo without an answer reads the tab again', (tester) async {
    // No answer: the undo may have been carried out, so the log is read again to show what is there now; not resent.
    final editor = forum(admin: true)
      ..answer = (op, body) => switch (op) {
        'log' => (status: 200, data: _log()),
        _ => null,
      };
    await pumpBgmEdit(tester, editor, tab: 'log');
    await tester.tap(find.byKey(const ValueKey('bgm-edit-log-undo-30')));
    await tester.pumpAndSettle();
    expect(
      bgmSnackText(tester),
      bgmIndexFailureText(bgmTr, const BgmIndexException(BgmIndexFailure.outcomeUnknown), write: true),
    );
    expect(editor.ops, ['log', 'undo', 'log']);
  });

  testWidgets('the sample of the plugin', (tester) async {
    final editor = BgmEditForum()..answer = (op, body) => (status: 200, data: bgmSample('mod_log.json'));
    await pumpBgmEdit(tester, editor, tab: 'log');
    final tr = bgmTr.bgmIndex.edit;
    expect(find.text(tr.pageOf(page: 1, pages: 3)), findsOneWidget);
    await tester.tap(find.byTooltip(tr.nextPage));
    await tester.pumpAndSettle();
    expect(editor.bodiesOf('log').last['page'], '2');
    // The log takes no forum.
    expect(editor.bodiesOf('log').last.containsKey('fid'), isFalse);
  });
}
