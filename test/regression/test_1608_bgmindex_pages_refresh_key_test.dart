/// The app's refresh keys (F5, Ctrl+R) on the poster wall and on a work page: each reads the wall again, as their
/// refresh button and pull to refresh do. A work page opened without its forum has nothing to read.
library;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:talker_flutter/talker_flutter.dart';
import 'package:tsdm_client/features/bgmindex/repository/bgmindex_repository.dart';
import 'package:tsdm_client/features/bgmindex/utils/wall_choices_store.dart';
import 'package:tsdm_client/features/bgmindex/view/bgmindex_wall_page.dart';
import 'package:tsdm_client/features/bgmindex/view/bgmindex_work_page.dart';
import 'package:tsdm_client/features/bgmindex/widgets/wall_controller.dart';
import 'package:tsdm_client/features/bgmindex/widgets/work_summary.dart';
import 'package:tsdm_client/features/keyboard/widgets/keyboard_shortcuts_host.dart';
import 'package:tsdm_client/instance.dart';
import 'package:tsdm_client/shared/models/data_saver_mode.dart';

import 'fixtures/bgmindex_pages.dart';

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
    KeyboardShortcutsHost.enabledOverride = true;
  });
  tearDown(() => KeyboardShortcutsHost.enabledOverride = null);

  Future<void> press(WidgetTester tester, LogicalKeyboardKey key, {bool control = false}) async {
    if (control) await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    await tester.sendKeyEvent(key);
    if (control) await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    await tester.pumpAndSettle();
  }

  testWidgets('the wall', (tester) async {
    final forum = BgmFakeForum(wall: bgmEditorWall);
    await BgmTestApp(forum).pump(
      tester,
      (repo) => BgmIndexWallPage(fid: 10, repository: repo, dataSaver: DataSaverMode.always),
      shortcuts: true,
    );
    expect(forum.walls, 1);
    await press(tester, LogicalKeyboardKey.f5);
    expect(forum.walls, 2);
    await press(tester, LogicalKeyboardKey.keyR, control: true);
    expect(forum.walls, 3);
  });

  testWidgets('a work page opened from the wall', (tester) async {
    final forum = BgmFakeForum(wall: bgmEditorWall);
    await BgmTestApp(forum).pump(
      tester,
      (repo) => BgmIndexWallPage(fid: 10, repository: repo, dataSaver: DataSaverMode.always),
      shortcuts: true,
    );
    await tester.tap(find.byKey(const ValueKey('bgmindex-poster-5001')));
    await tester.pumpAndSettle();
    expect(find.byType(BgmIndexWorkPage), findsOneWidget);
    final walls = forum.walls;
    await press(tester, LogicalKeyboardKey.f5);
    expect(forum.walls, walls + 1, reason: 'the work page read the wall, not the wall under it');
  });

  testWidgets('a work page without its forum reads nothing', (tester) async {
    final forum = BgmFakeForum(wall: bgmEditorWall);
    await BgmTestApp(forum).pump(
      tester,
      (repo) => BgmIndexWorkPage(sid: 5001, repository: repo, dataSaver: DataSaverMode.always),
      shortcuts: true,
    );
    // A click into the page gives it the focus, as a desktop user's would: F5 must still find no refresh there.
    await tester.tap(find.byType(BgmIndexWorkPage), warnIfMissed: false);
    await tester.pump();
    await press(tester, LogicalKeyboardKey.f5);
    expect(forum.walls, 0);
    expect(tester.takeException(), isNull);
  });
}
