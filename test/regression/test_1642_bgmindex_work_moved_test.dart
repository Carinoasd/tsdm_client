/// A work moved as a whole (整部搬移) on its edit page, opened from the work page:
///
/// - The edit page closes with the work the threads went to ([BgmIndexMoved]); the work page shows that work once the
///   wall read again has it, instead of going back to the wall because the work it showed is gone.
/// - A target the wall does not hold (another forum's work): back to the wall with the message of a work gone.
/// - The move undone while its target shows (a target with no threads before leaves the index): back to the work
///   moved, unless another season was picked since.
library;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:talker_flutter/talker_flutter.dart';
import 'package:tsdm_client/features/bgmindex/repository/bgmindex_repository.dart';
import 'package:tsdm_client/features/bgmindex/utils/wall_choices_store.dart';
import 'package:tsdm_client/features/bgmindex/view/bgmindex_wall_page.dart';
import 'package:tsdm_client/features/bgmindex/view/bgmindex_work_page.dart';
import 'package:tsdm_client/features/bgmindex/widgets/bgmindex_shared.dart';
import 'package:tsdm_client/features/bgmindex/widgets/wall_controller.dart';
import 'package:tsdm_client/features/bgmindex/widgets/work_summary.dart';
import 'package:tsdm_client/i18n/strings.g.dart';
import 'package:tsdm_client/instance.dart';
import 'package:tsdm_client/shared/models/data_saver_mode.dart';
import 'package:tsdm_client/widgets/failure_view.dart';

import 'fixtures/bgmindex_pages.dart';

Translations get tr => LocaleSettings.instance.currentTranslations;

/// The editor's wall with the threads of work 5001 moved to [to]; [known] whether the wall lists [to] as a work.
Map<String, dynamic> _movedWall(int to, {required bool known}) {
  final w = bgmEditorWall();
  final subjects = (w['subjects'] as Map)..remove('5001');
  if (!known) subjects.remove('$to');
  for (final t in (w['threads'] as List).cast<Map<String, dynamic>>()) {
    if ((t['sids'] as List).contains(5001)) t['sids'] = [to];
  }
  return w;
}

/// The editor's wall with the threads of work 5001 moved to 5999, a work with no threads before (not on the wall).
Map<String, dynamic> _movedToNewWork() {
  final w = bgmEditorWall();
  final subjects = w['subjects'] as Map;
  final from = subjects.remove('5001') as Map;
  subjects['5999'] = {...from, 'id': 5999, 'cn': '新作品', 'tw': '新作品', 'ja': '新作品'};
  for (final t in (w['threads'] as List).cast<Map<String, dynamic>>()) {
    if ((t['sids'] as List).contains(5001)) t['sids'] = [5999];
  }
  // In the series of 5001 in its place, beside 5002.
  for (final members in (w['series'] as Map).values.cast<List<dynamic>>()) {
    for (var i = 0; i < members.length; i++) {
      if (members[i] == 5001) members[i] = 5999;
    }
  }
  return w;
}

void main() {
  setUpAll(() async {
    talker = TalkerFlutter.init(settings: TalkerSettings(enabled: false));
    await bgmLoadLocales();
  });

  setUp(() {
    BgmIndexRepository.resetMemory();
    BgmIndexWallMemory.reset();
    // The choices are kept in memory: none of these tests reads or writes the files of a real directory.
    BgmIndexWallMemory.store = BgmIndexWallChoicesStore.memory();
    resetWorkSummaries();
  });

  tearDown(() => snackbarKey.currentState?.clearSnackBars());

  /// The wall of forum 10, work 5001 opened from it and its edit page (a stand-in) over it.
  Future<BgmTestApp> openEdit(WidgetTester tester, BgmFakeForum forum) async {
    BgmIndexWallMemory.manage = true;
    final app = BgmTestApp(forum);
    await app.pump(tester, (repo) => BgmIndexWallPage(fid: 10, repository: repo, dataSaver: DataSaverMode.always));
    await tester.tap(find.byKey(const ValueKey('bgmindex-poster-5001')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('bgmindex-work-fix-subject')));
    await tester.pumpAndSettle();
    expect(app.opened.last, '/bgmIndexWorkEdit/5001');
    return app;
  }

  testWidgets('moved to a work of the wall: that work shows', (tester) async {
    final forum = BgmFakeForum(wall: bgmEditorWall);
    final app = await openEdit(tester, forum);
    final walls = forum.walls;
    forum.wall = () => _movedWall(5002, known: true);
    // The move changed the index as the edit page closes.
    BgmIndexRepository.changes.value++;
    app.router.pop(const BgmIndexMoved(5002));
    await tester.pumpAndSettle();

    expect(find.byType(BgmIndexWorkPage), findsOneWidget);
    expect(find.text(tr.bgmIndex.work.gone), findsNothing);
    expect(find.byType(FailureView), findsNothing);
    expect(find.widgetWithText(AppBar, '另一部作品'), findsOneWidget);
    // Read once, not again when the page showed.
    expect(forum.walls, walls + 1);
  });

  testWidgets('moved to a work the wall does not hold: back to the wall', (tester) async {
    final forum = BgmFakeForum(wall: bgmEditorWall);
    final app = await openEdit(tester, forum);
    forum.wall = () => _movedWall(5999, known: false);
    BgmIndexRepository.changes.value++;
    app.router.pop(const BgmIndexMoved(5999));
    await tester.pumpAndSettle();

    expect(find.text(tr.bgmIndex.work.gone), findsOneWidget);
    expect(find.byType(BgmIndexWorkPage), findsNothing);
    expect(app.router.state.uri.toString(), '/');
  });

  testWidgets('the move undone while its target shows: back to the work moved, not to the wall', (tester) async {
    final forum = BgmFakeForum(wall: bgmEditorWall);
    final app = await openEdit(tester, forum);
    forum.wall = _movedToNewWork;
    BgmIndexRepository.changes.value++;
    app.router.pop(const BgmIndexMoved(5999));
    await tester.pumpAndSettle();
    expect(find.widgetWithText(AppBar, '新作品'), findsOneWidget);

    // The undo of the move's snack bar: 5999 had no threads of its own and leaves the index, 5001 is back.
    forum.wall = bgmEditorWall;
    BgmIndexRepository.changes.value++;
    await tester.pumpAndSettle();

    expect(find.byType(BgmIndexWorkPage), findsOneWidget);
    expect(find.text(tr.bgmIndex.work.gone), findsNothing);
    expect(find.byType(FailureView), findsNothing);
    expect(find.widgetWithText(AppBar, '示例作品'), findsOneWidget);
  });

  testWidgets('another season picked after the move: an undo then goes back to the wall', (tester) async {
    final forum = BgmFakeForum(wall: bgmEditorWall);
    final app = await openEdit(tester, forum);
    forum.wall = _movedToNewWork;
    BgmIndexRepository.changes.value++;
    app.router.pop(const BgmIndexMoved(5999));
    await tester.pumpAndSettle();
    // Away to another season and back: the page no longer shows the work the move landed on.
    await tester.tap(find.byKey(const ValueKey('bgmindex-season-5002')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('bgmindex-season-5999')));
    await tester.pumpAndSettle();
    expect(find.widgetWithText(AppBar, '新作品'), findsOneWidget);

    forum.wall = bgmEditorWall;
    BgmIndexRepository.changes.value++;
    await tester.pumpAndSettle();
    expect(find.text(tr.bgmIndex.work.gone), findsOneWidget);
    expect(find.byType(BgmIndexWorkPage), findsNothing);
  });

  testWidgets('closed without a move: the page stays on its work', (tester) async {
    final forum = BgmFakeForum(wall: bgmEditorWall);
    final app = await openEdit(tester, forum);
    app.router.pop(true);
    await tester.pumpAndSettle();
    expect(find.widgetWithText(AppBar, '示例作品'), findsOneWidget);
  });
}
