/// The editor's link back to the poster wall finds the wall by its route (`BgmIndexFromWall.route`), not by a count
/// of pages: it goes down to the wall that opened the work page whatever number of work pages are between, and closes
/// nothing when a page that is no work page is between (a wall is opened over the editor then, as from a link).
library;

import 'dart:async';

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
import 'package:tsdm_client/routes/screen_paths.dart';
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

  /// The wall of forum 11 (which the member edits, so the editor opens on it and offers its wall) with the real
  /// editor, and the unsorted card's work page opened from it; the route extra the wall gave that work page.
  Future<(BgmTestApp, BgmIndexWorkData)> wallAndWork(WidgetTester tester, BgmFakeForum forum) async {
    final editor = BgmEditForum();
    final app = BgmTestApp(forum);
    await app.pump(
      tester,
      (repo) => BgmIndexWallPage(fid: 11, repository: repo, dataSaver: DataSaverMode.always),
      editor: (state) => BgmIndexEditPage.fromRoute(state, repository: editor.repository),
    );
    await tester.tap(_key('bgmindex-poster-unsorted'));
    await tester.pumpAndSettle();
    final data = tester.widget<BgmIndexWorkPage>(find.byType(BgmIndexWorkPage)).initialData;
    expect(data, isA<BgmIndexWorkData>());
    return (app, data! as BgmIndexWorkData);
  }

  /// Open the unsorted card's work page of the wall [data] came from (the route's future ends when it closes).
  Future<void> openWork(WidgetTester tester, BgmTestApp app, BgmIndexWorkData data) async {
    unawaited(
      app.router.pushNamed<Object?>(
        ScreenPaths.bgmIndexWork,
        pathParameters: {'sid': '0'},
        queryParameters: {'fid': '11'},
        extra: data,
      ),
    );
    await tester.pumpAndSettle();
  }

  Future<void> openEditorAndGoBack(WidgetTester tester) async {
    await tester.tap(_key('bgmindex-work-open-editor'));
    await tester.pumpAndSettle();
    expect(find.byType(BgmIndexEditPage), findsOneWidget);
    await tester.tap(_key('bgm-edit-wall'));
    await tester.pumpAndSettle();
  }

  testWidgets('two work pages between: down to the wall past both, with no second download', (tester) async {
    final forum = BgmFakeForum(wall: bgmEditorWall);
    final (app, data) = await wallAndWork(tester, forum);
    // Another work page of the same wall over the first (a count of two pages would stop on the first).
    await openWork(tester, app, data);
    final walls = forum.walls;

    await openEditorAndGoBack(tester);
    expect(app.router.state.uri.toString(), '/');
    expect(find.byType(BgmIndexWallPage), findsOneWidget);
    expect(find.byType(BgmIndexWorkPage), findsNothing);
    expect(find.byType(BgmIndexEditPage), findsNothing);
    expect(forum.walls, walls, reason: 'the wall below was not read again');
  });

  testWidgets('a page that is no work page between: it stays, and a wall is opened over the editor', (tester) async {
    final forum = BgmFakeForum(wall: bgmEditorWall);
    final (app, data) = await wallAndWork(tester, forum);
    await app.back(tester);
    // A page of another kind over the wall, then a work page of that wall over it.
    unawaited(app.router.pushNamed<Object?>(ScreenPaths.threadV1, queryParameters: {'tid': '1001'}));
    await tester.pumpAndSettle();
    await openWork(tester, app, data);

    await openEditorAndGoBack(tester);
    expect(app.router.state.uri.toString(), '/bgmIndexWall/11');
    expect(find.byType(BgmIndexWallPage), findsOneWidget);
    // Under the new wall: the editor, the work page and the page between, none closed.
    await app.back(tester);
    expect(find.byType(BgmIndexEditPage), findsOneWidget);
    await app.back(tester);
    expect(find.byType(BgmIndexWorkPage), findsOneWidget);
    await app.back(tester);
    expect(app.router.state.uri.toString(), '/thread/v1?tid=1001');
    expect(find.text('stand-in'), findsOneWidget);
  });
}
