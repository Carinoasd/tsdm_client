/// What the tests of the artist page, the work page and the page of the unsorted threads of the music index share:
/// the links handed to the browser, and a wall whose names are as long as names get.
library;

import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:talker_flutter/talker_flutter.dart';
import 'package:tsdm_client/features/bgmindex/widgets/work_sections.dart';
import 'package:tsdm_client/features/bgmmusic/repository/bgmmusic_repository.dart';
import 'package:tsdm_client/features/bgmmusic/utils/music_choices_store.dart';
import 'package:tsdm_client/features/bgmmusic/widgets/music_artist_summary.dart';
import 'package:tsdm_client/features/bgmmusic/widgets/music_tiles.dart';
import 'package:tsdm_client/instance.dart';
import 'package:tsdm_client/utils/chinese_display/chinese_converter.dart';
import 'package:tsdm_client/utils/chinese_display/chinese_display.dart';

import 'bgmmusic_pages.dart';

const _launcher = MethodChannel('plugins.flutter.io/url_launcher');

/// The links the pages hand to the browser from now to the end of the test, in order (the platform's launcher is
/// replaced by one that takes every link).
List<String> musicLaunches() {
  final launched = <String>[];
  final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
    ..setMockMethodCallHandler(_launcher, (call) async {
      if (call.method != 'launch') {
        return null;
      }
      launched.add((call.arguments as Map)['url'] as String);
      return true;
    });
  addTearDown(() => messenger.setMockMethodCallHandler(_launcher, null));
  return launched;
}

/// The editor's sample wall with names as long as names get: artist 9001, work 5001 (also its English and Taiwan
/// names), the releases 7001 and 7002, and the unsorted thread 1010.
Map<String, dynamic> musicLongWall() {
  final wall = musicEditorWall();
  const ja = 'とても長い名前のサンプルアーティスト feat. もうひとりのとても長い名前のサンプルアーティスト';
  const cn = '名字非常非常长的示例艺术家与另一位名字同样非常长的示例艺术家';
  const en = 'A Sample Work With A Remarkably Long English Title That Goes On: The Second Season, Part Two';
  ((wall['artists'] as Map)['9001'] as Map)
    ..['name'] = ja
    ..['cn'] = cn;
  ((wall['works'] as Map)['5001'] as Map)
    ..['ja'] = 'とても長い名前のサンプル作品 〜もうひとつのとても長い副題がここに続きます〜 第2期'
    ..['cn'] = '名字非常非常长的示例作品：另一个同样非常长的副标题 第二季'
    ..['tw'] = '名字非常非常長的示例作品：另一個同樣非常長的副標題 第二季'
    ..['en'] = en
    ..['d'] = '2024-01-06';
  ((wall['releases'] as Map)['7001'] as Map)
    ..['ja'] = 'とても長い名前のサンプルシングル 〜期間生産限定アニメ盤〜'
    ..['cn'] = '名字非常非常长的示例单曲（期间生产限定动画盘）';
  ((wall['releases'] as Map)['7002'] as Map)['cn'] = '名字非常非常长的示例专辑 完全生产限定盘';
  for (final t in (wall['threads'] as List).cast<Map<String, dynamic>>()) {
    if (t['id'] == 1010) {
      t['s'] = '[Alice] A thread that was not matched yet and has a very long subject line to wrap over lines [FLAC]';
      t['fm'] = ['FLAC', '24bit/96kHz', 'Hi-Res'];
      t['p'] = 12;
      t['rp'] = 20;
    }
  }
  return wall;
}

/// What every test file of these pages sets up: the languages, and before each test nothing kept from the one
/// before (the plugin's memory, the artists' summaries, the account's choices, the script dictionaries).
void musicPagesSetUp() {
  setUpAll(() async {
    talker = TalkerFlutter.init(settings: TalkerSettings(enabled: false));
    await musicLoadLocales();
  });
  setUp(() {
    BgmMusicRepository.resetMemory();
    resetBgmMusicArtistSummaries();
    BgmMusicMemory.reset();
    BgmMusicMemory.store = BgmMusicChoicesStore.memory();
  });
  tearDown(() {
    BgmMusicMemory.store = null;
    ChineseDisplay.instance.useConverters();
  });
}

/// Use the dictionaries the app ships for the member's script setting.
void musicUseConverters() => ChineseDisplay.instance.useConverters(
  t2s: ChineseConverter.parse(File(chineseDisplayT2sAsset).readAsStringSync()),
  s2t: ChineseConverter.parse(File(chineseDisplayS2tAsset).readAsStringSync()),
);

/// The text of the widget with [key]: a `Text`, a `SelectableText` or a section's title.
String musicTextOf(WidgetTester tester, String key) => switch (tester.widget(find.byKey(ValueKey(key)))) {
  Text(:final data?) => data,
  SelectableText(:final data?) => data,
  WorkSectionTitle(:final text) => text,
  final other => fail('no text: $other'),
};

/// The other names under the name of the page's head, in order.
List<String> musicHeroAlts(WidgetTester tester) => [
  for (var i = 0; find.byKey(ValueKey('bgmmusic-hero-alt-$i')).evaluate().isNotEmpty; i++)
    musicTextOf(tester, 'bgmmusic-hero-alt-$i'),
];

/// The tiles of the strip with [key], in the order shown: the release's id, its name, its second line and the
/// number on its cover.
List<({int id, String title, String subtitle, int? badge})> musicStripOf(WidgetTester tester, String key) => [
  for (final tile in tester.widgetList<BgmMusicStripTile>(
    find.descendant(of: find.byKey(ValueKey(key)), matching: find.byType(BgmMusicStripTile)),
  ))
    (
      id: int.parse((tile.key! as ValueKey<String>).value.split('-').last),
      title: tile.title,
      subtitle: tile.subtitle,
      badge: tile.badge,
    ),
];

/// The threads listed, in the order shown.
List<int> musicThreadsShown(WidgetTester tester) => [
  for (final row in tester.widgetList<BgmMusicThreadRow>(find.byType(BgmMusicThreadRow))) row.thread.tid,
];

/// The threads listed that have an edit button.
List<int> musicThreadsEditable(WidgetTester tester) => [
  for (final row in tester.widgetList<BgmMusicThreadRow>(find.byType(BgmMusicThreadRow)))
    if (row.onEdit != null) row.thread.tid,
];

/// Pull to refresh the list under [within] (its `RefreshIndicator`, as a finger pulling it down would) and wait for
/// the read.
Future<void> musicPull(WidgetTester tester, Finder within) async {
  // Around a list, or inside a page's state without content.
  final around = find.ancestor(of: within, matching: find.byType(RefreshIndicator));
  final indicator = around.evaluate().isNotEmpty
      ? around.first
      : find.descendant(of: within, matching: find.byType(RefreshIndicator));
  // Not awaited: its future ends with the read, which only the pumps below let run.
  unawaited(tester.state<RefreshIndicatorState>(indicator).show());
  await tester.pumpAndSettle();
}
