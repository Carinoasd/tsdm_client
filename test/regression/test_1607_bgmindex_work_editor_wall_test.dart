/// The editor opened from the unsorted card's work page, itself opened from the poster wall: the editor's link back to
/// the wall goes down to that wall, past the work page, rather than stacking a second wall (which would download the
/// whole wall again). Opened from a work page reached by a link (no wall below), the link still opens a wall.
library;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:talker_flutter/talker_flutter.dart';
import 'package:tsdm_client/features/bgmindex/repository/bgmindex_repository.dart';
import 'package:tsdm_client/features/bgmindex/utils/wall_choices_store.dart';
import 'package:tsdm_client/features/bgmindex/view/bgmindex_edit_page.dart';
import 'package:tsdm_client/features/bgmindex/view/bgmindex_wall_page.dart';
import 'package:tsdm_client/features/bgmindex/view/bgmindex_work_page.dart';
import 'package:tsdm_client/features/bgmindex/widgets/wall_controller.dart';
import 'package:tsdm_client/features/bgmindex/widgets/work_summary.dart';
import 'package:tsdm_client/instance.dart';
import 'package:tsdm_client/shared/models/data_saver_mode.dart';

import 'bgmindex_edit_fakes.dart';
import 'fixtures/bgmindex_pages.dart';

Finder _key(String key) => find.byKey(ValueKey(key));

void main() {
  setUpAll(() async {
    talker = TalkerFlutter.init(settings: TalkerSettings(enabled: false));
    await bgmLoadLocales();
  });

  setUp(() {
    BgmIndexRepository.resetMemory();
    BgmIndexWallMemory.reset();
    BgmIndexWallMemory.store = BgmIndexWallChoicesStore.memory();
    resetWorkSummaries();
    BgmIndexWallMemory.manage = true;
  });

  /// [home] with the real editor over the editor's fake forum. The walls are of forum 11, which the member edits, so
  /// the editor opens on it and offers its wall.
  Future<BgmTestApp> show(
    WidgetTester tester,
    BgmFakeForum forum,
    Widget Function(BgmIndexRepository Function()) home,
  ) async {
    final editor = BgmEditForum();
    final app = BgmTestApp(forum);
    await app.pump(tester, home, editor: (state) => BgmIndexEditPage.fromRoute(state, repository: editor.repository));
    return app;
  }

  Future<void> openEditor(WidgetTester tester) async {
    await tester.tap(_key('bgmindex-work-open-editor'));
    await tester.pumpAndSettle();
    expect(find.byType(BgmIndexEditPage), findsOneWidget);
  }

  testWidgets('from the wall: back to that wall, with no second download', (tester) async {
    final forum = BgmFakeForum(wall: bgmEditorWall);
    final app = await show(
      tester,
      forum,
      (repo) => BgmIndexWallPage(fid: 11, repository: repo, dataSaver: DataSaverMode.always),
    );
    await tester.tap(_key('bgmindex-poster-unsorted'));
    await tester.pumpAndSettle();
    expect(find.byType(BgmIndexWorkPage), findsOneWidget);
    await openEditor(tester);
    final walls = forum.walls;

    await tester.tap(_key('bgm-edit-wall'));
    await tester.pumpAndSettle();
    expect(app.router.state.uri.toString(), '/');
    expect(find.byType(BgmIndexWallPage), findsOneWidget);
    expect(find.byType(BgmIndexWorkPage), findsNothing);
    expect(find.byType(BgmIndexEditPage), findsNothing);
    expect(forum.walls, walls, reason: 'the wall below was not read again');
  });

  testWidgets('from a link (no wall below): a wall is opened over the editor', (tester) async {
    final forum = BgmFakeForum(wall: bgmEditorWall);
    final app = await show(
      tester,
      forum,
      (repo) => BgmIndexWorkPage(sid: 0, fid: 11, repository: repo, dataSaver: DataSaverMode.always),
    );
    await openEditor(tester);
    await tester.tap(_key('bgm-edit-wall'));
    await tester.pumpAndSettle();
    expect(app.router.state.uri.toString(), '/bgmIndexWall/11');
    expect(find.byType(BgmIndexWallPage), findsOneWidget);
  });
}
