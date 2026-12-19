/// What the tests of the music index's release page (1664 to 1667) share: the page in the test app of
/// `bgmmusic_pages.dart`, the links it hands to the system, the reading records of the account, and changes to the
/// sample wall.
library;

import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:tsdm_client/features/bgmmusic/repository/bgmmusic_repository.dart';
import 'package:tsdm_client/features/bgmmusic/repository/bgmmusic_shared.dart';
import 'package:tsdm_client/features/bgmmusic/utils/music_choices_store.dart';
import 'package:tsdm_client/features/bgmmusic/view/bgmmusic_release_page.dart';
import 'package:tsdm_client/features/bgmmusic/widgets/music_release_details.dart';
import 'package:tsdm_client/features/reading_progress/cubit/reading_progress_cubit.dart';
import 'package:tsdm_client/features/reading_progress/models/reading_progress.dart';
import 'package:tsdm_client/features/reading_progress/repository/reading_progress_store.dart';
import 'package:tsdm_client/i18n/strings.g.dart';
import 'package:tsdm_client/shared/models/data_saver_mode.dart';
import 'package:tsdm_client/utils/chinese_display/chinese_converter.dart';

import 'bgmmusic_pages.dart';

const _urlLauncher = MethodChannel('plugins.flutter.io/url_launcher');

/// Forget what a test before kept for the run (the plugin's probes, the details of releases, the account's choices):
/// call it in `setUp`, and [musicReleaseTearDown] in `tearDown`.
void musicReleaseSetUp() {
  BgmMusicRepository.resetMemory();
  resetBgmMusicReleaseDetails();
  bgmMusicChanges.value = 0;
  BgmMusicMemory.reset();
  BgmMusicMemory.store = BgmMusicChoicesStore.memory();
}

/// The end of [musicReleaseSetUp].
void musicReleaseTearDown() => BgmMusicMemory.store = null;

/// The addresses the app hands to the system's browser from now on in this test.
List<String> musicCatchLaunches() {
  final launched = <String>[];
  final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
    ..setMockMethodCallHandler(_urlLauncher, (call) async {
      launched.add((call.arguments as Map<Object?, Object?>)['url']! as String);
      return true;
    });
  addTearDown(() => messenger.setMockMethodCallHandler(_urlLauncher, null));
  return launched;
}

/// An answer of the plugin with [json].
BgmMusicHttp musicAnswer(Object? json, {int status = 200}) => (status: status, data: jsonEncode(json));

/// The plugin's "no such release".
BgmMusicHttp musicNotFound() => musicAnswer({'error': 'not_found'}, status: 404);

/// The release [sid] of [wall], to change.
Map<String, dynamic> musicReleaseIn(Map<String, dynamic> wall, int sid) =>
    (wall['releases'] as Map<String, dynamic>)['$sid'] as Map<String, dynamic>;

/// The `do=release` asked of [forum], by release id.
List<int> musicDetailsAsked(MusicFakeForum forum) => [
  for (final url in forum.gets)
    if (RegExp(r'do=release&sid=(\d+)').firstMatch(url) case final m?) int.parse(m.group(1)!),
];

/// The reading records of an account that read threads [read].
final class _Records implements ReadingProgressStore {
  _Records(this.read);

  final Set<int> read;

  @override
  Stream<Map<int, ReadingProgress>> watch(int uid) => Stream.value({
    for (final tid in read) tid: const ReadingProgress(page: 1, floor: 2),
  });

  @override
  dynamic noSuchMethod(Invocation invocation) => fail('not expected: ${invocation.memberName}');
}

/// Show the page of release [sid] opened from a link (it reads the index of board [fid] of [forum] itself), in a
/// window tall enough for the whole page unless [size] is given. The account read the threads [read] before. With
/// [route], the release is the one it holds, given anew to the same page when it changes (the router building the
/// route again with another id).
Future<MusicTestApp> musicShowRelease(
  WidgetTester tester,
  MusicFakeForum forum, {
  int sid = 7001,
  int? fid = 20,
  AppLocale locale = AppLocale.zhCn,
  ChineseDisplayMode chineseDisplay = ChineseDisplayMode.off,
  Size size = const Size(800, 5000),
  bool settle = true,
  Set<int> read = const {},
  Map<String, Widget Function(GoRouterState state)> pages = const {},
  ValueListenable<int>? route,
}) async {
  final app = MusicTestApp(forum);
  final progress = ReadingProgressCubit(store: _Records(read), uid: 1000);
  addTearDown(progress.close);
  await app.pump(
    tester,
    (repo) {
      Widget page(int sid) => BgmMusicReleasePage(
        sid: sid,
        fid: fid,
        repository: repo,
        dataSaver: DataSaverMode.always,
        currentUid: () => forum.uid,
      );
      return BlocProvider<ReadingProgressCubit>.value(
        value: progress,
        child: route == null
            ? page(sid)
            : ValueListenableBuilder<int>(valueListenable: route, builder: (_, sid, _) => page(sid)),
      );
    },
    locale: locale,
    chineseDisplay: chineseDisplay,
    currentUid: () => forum.uid,
    size: size,
    settle: settle,
    pages: pages,
  );
  return app;
}

/// The text of the widget of [key] as read (a rich text's spans together).
String musicTextOf(WidgetTester tester, String key) {
  final found = find.byKey(ValueKey(key));
  // A text that can be selected is an editable, not a rich text.
  if (tester.widget(found) case SelectableText(:final data?)) {
    return data;
  }
  final rich = find.descendant(of: found, matching: find.byType(RichText), matchRoot: true);
  return tester.widgetList<RichText>(rich).map((w) => w.text.toPlainText()).join('|');
}

/// The texts under the widget of [key], in the order they are built: plain, rich (their spans together) and
/// selectable ones. Icons are left out.
List<String> musicTextsIn(WidgetTester tester, String key) => [
  for (final w in tester.widgetList(
    find.descendant(
      of: find.byKey(ValueKey(key)),
      matching: find.byWidgetPredicate((w) => w is Text || w is SelectableText),
      matchRoot: true,
    ),
  ))
    switch (w) {
      Text(:final data?) => data,
      Text(:final textSpan?) => textSpan.toPlainText(includePlaceholders: false),
      SelectableText(:final data?) => data,
      _ => '',
    },
];
