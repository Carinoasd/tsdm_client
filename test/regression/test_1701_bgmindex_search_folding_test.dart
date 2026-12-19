/// The search of the poster wall finds a name written in the other Chinese script:
///
/// - [foldRunsForSearch]: Traditional characters as their Simplified ones, run by run between kana (the converter
///   leaves a text holding kana alone), lower case; without the dictionary only the case.
/// - A work Bangumi names in Simplified Chinese only is found by a member who types Traditional, and one with a
///   Taiwan name by a member who types Simplified; so is a thread title, also one that holds a Japanese name.
/// - Whatever the plugin's own page finds is still found, with and without the dictionary.
/// - The dictionary arriving after the first letters were typed: what was compared without it is compared again.
/// - On the wall page: typed in the search field, the grid follows once the dictionary is read; the page asks for the
///   dictionary itself when the field takes the focus, and when it starts with a search kept from before.
library;

import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:talker_flutter/talker_flutter.dart';
import 'package:tsdm_client/features/bgmindex/models/bgmindex.dart';
import 'package:tsdm_client/features/bgmindex/repository/bgmindex_repository.dart';
import 'package:tsdm_client/features/bgmindex/utils/wall_choices_store.dart';
import 'package:tsdm_client/features/bgmindex/utils/wall_logic.dart';
import 'package:tsdm_client/features/bgmindex/view/bgmindex_wall_page.dart';
import 'package:tsdm_client/features/bgmindex/widgets/wall_controller.dart';
import 'package:tsdm_client/features/bgmindex/widgets/work_summary.dart';
import 'package:tsdm_client/instance.dart';
import 'package:tsdm_client/shared/models/data_saver_mode.dart';
import 'package:tsdm_client/utils/chinese_display/chinese_converter.dart';
import 'package:tsdm_client/utils/chinese_display/chinese_display.dart';
import 'package:tsdm_client/utils/local_filter.dart';

import 'fixtures/bgmindex_pages.dart';

/// The dictionary the app ships.
ChineseConverter _t2s() => ChineseConverter.parse(File(chineseDisplayT2sAsset).readAsStringSync());

/// A wall of five works and an unsorted thread:
///
/// - 1: Simplified name only (进击的巨人), no Taiwan name.
/// - 2: Taiwan name only (進擊的巨人 would be the same work; here 鬼滅之刃), no Simplified name.
/// - 3: a Japanese name, its thread's title holds kana and a Traditional word (無損).
/// - 4: an English name, its thread's title Simplified.
/// - 5: a Hong Kong name that holds a kana (我們の約定, as such names often do) beside a Simplified name, which is the
///   title shown: only the Hong Kong name, folded run by run, holds the words.
Map<String, dynamic> _wall() {
  Map<String, Object?> subject(
    int id, {
    String ja = '',
    String cn = '',
    String tw = '',
    String hk = '',
    String en = '',
  }) => {
    'id': id,
    'ja': ja,
    'cn': cn,
    'tw': tw,
    'hk': hk,
    'en': en,
    'ro': '',
    'pf': 'TV',
    'd': '2020-01-0$id',
    'de': '',
    'eps': 12,
    'sc': 7.0,
    'rk': id,
    'nsfw': 0,
    'img': '',
    'gn': <String>[],
    'se': id,
  };
  Map<String, Object?> thread(int tid, String subject, List<int> sids) => {
    'id': tid,
    'f': 11,
    't': 0,
    's': subject,
    'a': 'Alice',
    'd': 1700000000 + tid,
    'lp': 1700000000 + tid,
    'r': 0,
    'v': 1,
    'p': 0,
    'rp': 0,
    'dg': 0,
    'g': '',
    'sz': '',
    'sc': '',
    'res': '',
    'sids': sids,
  };
  return bgmEditorWall()
    ..['subjects'] = {
      '1': subject(1, ja: '進撃の巨人', cn: '进击的巨人'),
      '2': subject(2, ja: '鬼滅の刃', tw: '鬼滅之刃'),
      '3': subject(3, ja: 'けいおん！'),
      '4': subject(4, en: 'Sample Show'),
      '5': subject(5, cn: '另一部', hk: '我們の約定'),
    }
    ..['threads'] = [
      thread(101, 'thread one', [1]),
      thread(102, 'thread two', [2]),
      thread(103, '[字幕組] けいおん！ 無損音樂合集', [3]),
      thread(104, '[字幕组] Sample Show 简体内嵌', [4]),
      thread(105, '還沒歸類的帖子', []),
      thread(106, 'thread five', [5]),
    ]
    ..['series'] = <String, Object?>{}
    ..['music'] = null;
}

String _title(BgmIndexSubject s) => s.cn.isNotEmpty ? s.cn : (s.tw.isNotEmpty ? s.tw : (s.ja.isNotEmpty ? s.ja : s.en));

List<int> _found(BgmIndexWallIndex index, String query) => [
  for (final c in index.cards(
    BgmIndexFilter(query: query),
    BgmIndexSort.name,
    titleOf: _title,
    nameKey: _title,
  ))
    if (c.subject case final s?) s.id,
]..sort();

void main() {
  setUpAll(() async {
    talker = TalkerFlutter.init(settings: TalkerSettings(enabled: false));
    await bgmLoadLocales();
  });
  tearDown(ChineseDisplay.instance.useConverters);

  group('foldRunsForSearch', () {
    test('without the dictionary: the case alone', () {
      ChineseDisplay.instance.useConverters();
      expect(foldRunsForSearch('進擊的巨人 ABC'), '進擊的巨人 abc');
      expect(foldRunsForSearch(''), '');
    });

    test('Traditional characters as their Simplified ones, lower case', () {
      ChineseDisplay.instance.useConverters(t2s: _t2s());
      expect(foldRunsForSearch('進擊的巨人'), '进击的巨人');
      expect(foldRunsForSearch('进击的巨人'), '进击的巨人');
      expect(foldRunsForSearch('無損 FLAC'), '无损 flac');
      expect(foldRunsForSearch('Plain ASCII 123'), 'plain ascii 123');
    });

    test('run by run between kana: the kana stay, what lies between them is folded', () {
      ChineseDisplay.instance.useConverters(t2s: _t2s());
      // The converter leaves the whole text alone as soon as it holds one kana.
      expect(foldForSearch('けいおん無損音樂'), 'けいおん無損音樂');
      expect(foldRunsForSearch('けいおん無損音樂'), 'けいおん无损音乐');
      expect(foldRunsForSearch('無損けいおん音樂ABC'), '无损けいおん音乐abc');
      expect(foldRunsForSearch('進撃の巨人'), '进撃の巨人', reason: 'a Japanese name: each run by itself');
      // Half-width kana and the long-vowel mark are kana too; the middle dot is not.
      expect(foldRunsForSearch('ｹｲｵﾝ無損'), 'ｹｲｵﾝ无损');
      expect(foldRunsForSearch('ラブライブ！・無損'), 'ラブライブ！・无损');
    });

    test("a run without a Chinese character never reaches the converter (its cache is the screen texts')", () {
      final converter = _t2s();
      ChineseDisplay.instance.useConverters(t2s: converter);
      foldRunsForSearch('Sample Show 1080p');
      foldRunsForSearch('けいおん！');
      expect(converter.cachedCount, 0);
      foldRunsForSearch('無損');
      expect(converter.cachedCount, 1);
    });
  });

  group('the search of the wall', () {
    late BgmIndexWallIndex index;

    setUp(() => index = BgmIndexWallIndex(BgmIndexWall.fromJson(_wall())!));

    test('without the dictionary: as the plugin compares, nothing more and nothing less', () {
      ChineseDisplay.instance.useConverters();
      expect(_found(index, '进击'), [1]);
      expect(_found(index, '進擊'), isEmpty);
      expect(_found(index, '鬼滅'), [2]);
      expect(_found(index, 'けいおん'), [3]);
      expect(_found(index, 'sample show'), [4]);
      expect(_found(index, 'SAMPLE'), [4]);
    });

    test('a name in Simplified only is found typed Traditional; a Taiwan name typed Simplified', () {
      ChineseDisplay.instance.useConverters(t2s: _t2s());
      expect(_found(index, '進擊的巨人'), [1], reason: 'no Taiwan name: the Simplified one, folded');
      expect(_found(index, '进击的巨人'), [1]);
      expect(_found(index, '鬼灭之刃'), [2], reason: 'no Simplified name: the Taiwan one, folded');
      expect(_found(index, '鬼滅之刃'), [2]);
      // A Japanese name beside the Chinese one does not keep the Chinese one from being folded.
      expect(_found(index, '巨人'), [1]);
    });

    test('a Hong Kong name that holds a kana is folded run by run, also when it is not the title shown', () {
      ChineseDisplay.instance.useConverters(t2s: _t2s());
      // Folded as a whole, the name would be left as written (it holds a kana) and neither word found.
      expect(_found(index, '我们'), [5]);
      expect(_found(index, '约定'), [5]);
      expect(_found(index, '我們'), [5]);
      expect(_found(index, '另一部'), [5]);
    });

    test('a thread title in the other script, also one that holds a Japanese name', () {
      ChineseDisplay.instance.useConverters(t2s: _t2s());
      expect(_found(index, '无损音乐'), [3], reason: 'the title is Traditional and holds kana');
      expect(_found(index, '無損音樂'), [3]);
      expect(_found(index, '字幕組'), [3, 4], reason: 'typed Traditional: the Simplified title too');
      expect(_found(index, '字幕组'), [3, 4]);
      expect(_found(index, '簡體內嵌'), [4]);
      // A query that holds kana itself.
      expect(_found(index, 'けいおん无损'), [3]);
    });

    test('whatever the plugin finds is still found with the dictionary', () {
      ChineseDisplay.instance.useConverters(t2s: _t2s());
      expect(_found(index, '进击'), [1]);
      expect(_found(index, '鬼滅'), [2]);
      expect(_found(index, 'けいおん'), [3]);
      expect(_found(index, 'sampleshow'), [4]);
      expect(_found(index, 'nothing like it'), isEmpty);
      expect(_found(index, ''), [1, 2, 3, 4, 5]);
    });

    test('the unsorted threads follow the search in either script', () {
      ChineseDisplay.instance.useConverters(t2s: _t2s());
      expect(index.unsortedShown(const BgmIndexFilter(query: '还没归类')).map((t) => t.tid), [105]);
      expect(index.unsortedShown(const BgmIndexFilter(query: '還沒歸類')).map((t) => t.tid), [105]);
      expect(index.unsortedShown(const BgmIndexFilter(query: '别的')), isEmpty);
    });

    test('the counts of the filters follow the folded search too', () {
      ChineseDisplay.instance.useConverters(t2s: _t2s());
      final facets = index.facets(const BgmIndexFilter(query: '進擊的巨人'), titleOf: _title);
      expect(facets.kindAll, 1);
      expect(facets.years, {'2020': 1});
    });

    test('the dictionary arriving after the first search: compared again with it', () {
      ChineseDisplay.instance.useConverters();
      expect(_found(index, '進擊的巨人'), isEmpty, reason: 'compared as written');
      expect(_found(index, '无损音乐'), isEmpty);
      ChineseDisplay.instance.useConverters(t2s: _t2s());
      expect(_found(index, '進擊的巨人'), [1]);
      expect(_found(index, '无损音乐'), [3]);
      // And going away again (a test's case): as written again, not a stale folded text.
      ChineseDisplay.instance.useConverters();
      expect(_found(index, '進擊的巨人'), isEmpty);
    });

    test('the title shown in another language is searched folded too', () {
      ChineseDisplay.instance.useConverters(t2s: _t2s());
      // A title the page shows that is none of the names (a converted one).
      String shown(BgmIndexSubject s) => s.id == 4 ? '範例節目' : _title(s);
      List<int> found(String q, Object? key) => [
        for (final c in index.cards(
          BgmIndexFilter(query: q),
          BgmIndexSort.name,
          titleOf: shown,
          nameKey: shown,
          titleKey: key,
        ))
          if (c.subject case final s?) s.id,
      ];
      expect(found('范例节目', 'zh-TW'), [4]);
      expect(found('范例节目', null), [4], reason: 'without a key nothing is kept, and it is still folded');
      // Another language: the titles kept for the one before are not used.
      expect(
        [
          for (final c in index.cards(
            const BgmIndexFilter(query: '范例节目'),
            BgmIndexSort.name,
            titleOf: _title,
            nameKey: _title,
            titleKey: 'zh-CN',
          ))
            c.subject?.id,
        ],
        isEmpty,
      );
    });
  });

  group('on the wall page', () {
    setUp(() {
      BgmIndexRepository.resetMemory();
      BgmIndexWallMemory.reset();
      BgmIndexWallMemory.store = BgmIndexWallChoicesStore.memory();
      resetWorkSummaries();
      // The asset bundle keeps what it read as a future of the test that read it, whose fake clock no longer runs:
      // read afresh in each test.
      rootBundle.evict(chineseDisplayT2sAsset);
    });

    testWidgets('typed Traditional, a work named in Simplified only is found', (tester) async {
      ChineseDisplay.instance.useConverters(t2s: _t2s());
      final app = BgmTestApp(BgmFakeForum(wall: _wall));
      await app.pump(
        tester,
        (repo) => BgmIndexWallPage(
          fid: 10,
          repository: repo,
          dataSaver: DataSaverMode.always,
          now: () => DateTime.utc(2024, 7, 2),
        ),
      );
      await tester.enterText(find.byKey(const ValueKey('bgmindex-wall-search')), '進擊的巨人');
      await tester.pumpAndSettle(const Duration(milliseconds: 200));
      expect(find.byKey(const ValueKey('bgmindex-poster-1')), findsOneWidget);
      expect(find.byKey(const ValueKey('bgmindex-poster-2')), findsNothing);
      expect(find.byKey(const ValueKey('bgmindex-wall-empty')), findsNothing);
    });

    Future<BgmTestApp> openWall(WidgetTester tester) async {
      final app = BgmTestApp(BgmFakeForum(wall: _wall));
      await app.pump(
        tester,
        (repo) => BgmIndexWallPage(
          fid: 10,
          repository: repo,
          dataSaver: DataSaverMode.always,
          now: () => DateTime.utc(2024, 7, 2),
        ),
      );
      return app;
    }

    /// Lets the page's own read of the dictionary asset finish, then the page follow.
    ///
    /// The read is real I/O, and what follows it (the dictionary parsed and kept) runs on the fake clock's
    /// microtasks, so the two are given turns in a row until the dictionary is there, however long a slow machine
    /// takes. [ensureSearchFolding] is not called to wait: it would read the dictionary itself where the page did
    /// not, and hide a page that never asks for it. The bound only ends a test whose page never read it.
    Future<void> letDictionaryLoad(WidgetTester tester) async {
      bool loaded() => ChineseDisplay.instance.isReady(ChineseDisplayMode.simplified);
      for (var turn = 0; turn < 300 && !loaded(); turn++) {
        await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
        await tester.pump();
      }
      expect(loaded(), isTrue, reason: 'the page reads the dictionary');
      await tester.pumpAndSettle(const Duration(milliseconds: 200));
    }

    testWidgets('the page reads the dictionary itself once the search field takes the focus', (tester) async {
      ChineseDisplay.instance.useConverters();
      await openWall(tester);
      final field = find.byKey(const ValueKey('bgmindex-wall-search'));
      await tester.tap(field);
      await tester.pump();
      await letDictionaryLoad(tester);
      await tester.enterText(field, '進擊的巨人');
      await tester.pumpAndSettle(const Duration(milliseconds: 200));
      expect(find.byKey(const ValueKey('bgmindex-poster-1')), findsOneWidget, reason: 'named in Simplified only');
      expect(find.byKey(const ValueKey('bgmindex-poster-2')), findsNothing);
    });

    testWidgets('a search kept from before the wall was built: the dictionary is read without the field', (
      tester,
    ) async {
      ChineseDisplay.instance.useConverters();
      final app = await openWall(tester);
      final field = find.byKey(const ValueKey('bgmindex-wall-search'));
      await tester.enterText(field, '進擊的巨人');
      await tester.pumpAndSettle(const Duration(milliseconds: 200));
      await letDictionaryLoad(tester);
      expect(find.byKey(const ValueKey('bgmindex-poster-1')), findsOneWidget);
      // The dictionary gone again, and the field let go: the wall that starts over for another account keeps the
      // search, and only its start can ask for the dictionary (its field never takes the focus here).
      ChineseDisplay.instance.useConverters();
      FocusManager.instance.primaryFocus?.unfocus();
      await tester.pumpAndSettle();
      app.auth.switchTo(1001);
      await tester.pumpAndSettle();
      expect(FocusManager.instance.primaryFocus?.context?.widget, isNot(isA<EditableText>()));
      await letDictionaryLoad(tester);
      expect(find.byKey(const ValueKey('bgmindex-poster-1')), findsOneWidget, reason: 'the kept search, folded');
      expect(find.byKey(const ValueKey('bgmindex-poster-2')), findsNothing);
    });
  });
}
