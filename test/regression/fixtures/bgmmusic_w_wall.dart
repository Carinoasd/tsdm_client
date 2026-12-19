/// What the tests of the music wall page share (tests 1660, 1661, 1695, 1696): the page in the test app of
/// `bgmmusic_pages.dart`, finders by the page's keys, and made-up walls larger than the sample.
library;

import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tsdm_client/features/bgmmusic/view/bgmmusic_wall_page.dart';
import 'package:tsdm_client/features/bgmmusic/widgets/music_tiles.dart';
import 'package:tsdm_client/features/bgmmusic/widgets/music_wall_card.dart';
import 'package:tsdm_client/features/bgmmusic/widgets/music_wall_filter_sheet.dart';
import 'package:tsdm_client/features/bgmmusic/widgets/music_wall_state.dart';
import 'package:tsdm_client/i18n/strings.g.dart';
import 'package:tsdm_client/shared/models/data_saver_mode.dart';
import 'package:tsdm_client/utils/chinese_display/chinese_converter.dart';
import 'package:tsdm_client/utils/chinese_display/chinese_display.dart';

import 'bgmmusic_pages.dart';

/// The app's own dictionaries, read from the assets.
ChineseConverter wallT2s() => ChineseConverter.parse(File(chineseDisplayT2sAsset).readAsStringSync());

/// See [wallT2s].
ChineseConverter wallS2t() => ChineseConverter.parse(File(chineseDisplayS2tAsset).readAsStringSync());

/// What the wall page keys `bgmmusic-wall-[what]`.
Finder wallKey(String what) => find.byKey(ValueKey('bgmmusic-wall-$what'));

/// The card `r<id>`, `a<id>`, `w<id>` or `unsorted`.
Finder wallCard(String id) => wallKey('card-$id');

/// What the filter sheet keys `bgmmusic-filter-[what]`.
Finder filterKey(String what) => find.byKey(ValueKey('bgmmusic-filter-$what'));

/// Whether the text [text] is on the card [id].
Finder onCard(String id, String text) => find.descendant(of: wallCard(id), matching: find.text(text));

/// The cards built, in the grid's order, as `r7001`, `a9001`, `w5001`, `unsorted`.
List<String> wallCards(WidgetTester tester) => [
  for (final card in tester.widgetList<BgmMusicWallCard>(find.byType(BgmMusicWallCard)))
    (card.key! as ValueKey<String>).value.split('-').last,
];

/// The text of the chip [what] of the filter sheet, null when the sheet does not show it.
String? filterChip(WidgetTester tester, String what) {
  final chip = filterKey(what);
  if (chip.evaluate().isEmpty) {
    return null;
  }
  return tester.widget<Text>(find.descendant(of: chip, matching: find.byType(Text))).data;
}

/// Where the cover of card [id] is on the screen.
Rect wallCover(WidgetTester tester, String id) =>
    tester.getRect(find.descendant(of: wallCard(id), matching: find.byType(BgmMusicCover)));

/// The filters and the memo of the wall whose filter sheet is open.
BgmMusicWallState sheetState(WidgetTester tester) =>
    tester.widget<BgmMusicWallFilterSheet>(find.byType(BgmMusicWallFilterSheet)).state;

/// Show the wall page of [app]'s forum: board 20 unless [fid] says otherwise, at the text scale [textScale].
/// With [shortcuts] the app's keys (F5, …) are around the page. Without [settle] only the first frames are pumped:
/// a wall large enough to be decoded in another isolate arrives only while the test waits in `runAsync`.
Future<void> pumpWall(
  WidgetTester tester,
  MusicTestApp app, {
  int? fid = 20,
  int? typeId,
  AppLocale locale = AppLocale.zhCn,
  ChineseDisplayMode chineseDisplay = ChineseDisplayMode.off,
  Size size = const Size(800, 2400),
  double textScale = 1,
  bool settle = true,
  bool shortcuts = false,
}) async {
  tester.platformDispatcher.textScaleFactorTestValue = textScale;
  addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
  await app.pump(
    tester,
    (repo) => BgmMusicWallPage(
      fid: fid,
      typeId: typeId,
      repository: repo,
      dataSaver: DataSaverMode.always,
      currentUid: () => app.forum.uid,
    ),
    locale: locale,
    chineseDisplay: chineseDisplay,
    currentUid: () => app.forum.uid,
    size: size,
    settle: settle,
    shortcuts: shortcuts,
  );
}

/// Type [text] into the wall's search and wait for the grid to follow (the page waits 150 ms after the last key).
Future<void> wallSearch(WidgetTester tester, String text) async {
  await tester.enterText(wallKey('search'), text);
  await tester.pump(const Duration(milliseconds: 200));
  await tester.pumpAndSettle();
}

/// Open the filter sheet.
Future<void> openFilters(WidgetTester tester) async {
  await tester.tap(wallKey('filters'));
  await tester.pumpAndSettle();
}

/// Press the chip [what] of the open filter sheet, scrolled to first: on a phone the sheet builds only the groups
/// in view.
Future<void> tapFilter(WidgetTester tester, String what) async {
  final chip = filterKey(what);
  if (chip.evaluate().isEmpty) {
    final list = find.descendant(of: find.byType(BgmMusicWallFilterSheet), matching: find.byType(Scrollable)).first;
    tester.state<ScrollableState>(list).position.jumpTo(0);
    await tester.pump();
    await tester.scrollUntilVisible(chip, 100, scrollable: list);
  }
  await tester.ensureVisible(chip);
  await tester.pumpAndSettle();
  await tester.tap(chip);
  await tester.pumpAndSettle();
}

/// A made-up wall of [count] albums (ids from 10001, one thread each, the later the id the later its last reply)
/// by 40 artists for 25 works, released from 2000 on, one year each in turn over [years] years. Names are long
/// every third release (two lines on a card) and short otherwise.
Map<String, dynamic> wallOf(int count, {int years = 20, bool editor = false}) {
  final wall = musicMemberWall();
  if (editor) {
    wall
      ..['admin'] = 1
      ..['edit'] = {
        'url': 'plugin.php?id=bgmmusic:mod',
        'fids': [21, 22],
      };
  }
  final sample = (wall['releases'] as Map<String, dynamic>)['7002'] as Map<String, dynamic>;
  wall['artists'] = {
    for (var i = 0; i < 40; i++) '${9100 + i}': {'id': 9100 + i, 'name': 'Sample Artist $i', 'cn': '', 'img': ''},
  };
  wall['works'] = {
    for (var i = 0; i < 25; i++)
      '${5100 + i}': {
        'id': 5100 + i,
        'tp': 2,
        'ja': 'サンプル作品 $i',
        'cn': '示例作品 $i',
        'tw': '',
        'hk': '',
        'en': '',
        'ro': '',
        'pf': 'TV',
        'd': '${2000 + i % years}-04-01',
        'img': '',
      },
  };
  wall['releases'] = {
    for (var i = 1; i <= count; i++)
      '${10000 + i}': {
        ...sample,
        'id': 10000 + i,
        'ja': i % 3 == 0 ? 'サンプルアルバム 第$i集 名前がとても長いアルバムの例です' : 'サンプル $i',
        'cn': i % 3 == 0 ? '示例专辑 第$i集 名字很长很长很长很长很长的示例专辑' : '示例 $i',
        'd': '${2000 + i % years}-03-20',
        'img': '',
        'ar': [9100 + i % 40],
        'w': [
          [5100 + i % 25, '主题歌'],
        ],
        'in': <int>[],
      },
  };
  wall['threads'] = [
    for (var i = count; i >= 1; i--)
      {
        'id': 50000 + i,
        'f': 21,
        't': 1,
        's': '[Sample Artist ${i % 40}] 示例专辑 第$i集 [FLAC]',
        'a': 'Alice',
        'd': 1600000000 + i * 60,
        'lp': 1700000000 + i * 60,
        'r': 1,
        'v': 10,
        'p': 0,
        'rp': 0,
        'm': 'audio',
        'hr': 0,
        'fm': ['FLAC'],
        'sids': [10000 + i],
        'rd': '',
        'mb': 0,
      },
  ];
  return wall;
}
