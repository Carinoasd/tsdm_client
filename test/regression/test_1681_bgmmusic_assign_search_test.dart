/// The search of the assign page of the music index's editor (`mod.js` `D.tools`, `D.search`, `D.hintDraw`):
///
/// - The sources are the plugin's (`conf.sources`), listed under their groups; the hint of the source chosen shows
///   under the row. The limits are 10, 25 (chosen) and 50.
/// - A search goes out as `op=search` with `src`, `kw` and `limit`; changing the source or the limit searches again;
///   an empty keyword sends nothing and asks for one.
/// - Results of each kind of source: Bangumi's and the index's own have an id (the index's hand-typed one no page to
///   open), a store's only an address, a pasted address gives the one release of that page.
/// - An answer that comes after the source or the tab changed is dropped.
/// - `too_fast` shows in the result area, any other failure as a failed search, both with a retry; `limited` is a
///   note above the results.
/// - On a phone, sending a search lets the on-screen keyboard go; with a real keyboard the box keeps the focus.
library;

import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:talker_flutter/talker_flutter.dart';
import 'package:tsdm_client/features/bgmmusic/repository/bgmmusic_mod_repository.dart';
import 'package:tsdm_client/instance.dart';

import 'fixtures/bgmmusic_mod_editor.dart';
import 'fixtures/bgmmusic_pages.dart';
import 'fixtures/bgmmusic_s_assign.dart';

void main() {
  setUpAll(() async {
    talker = TalkerFlutter.init(settings: TalkerSettings(enabled: false));
    await musicLoadLocales();
  });
  setUp(BgmMusicModRepository.resetMemory);
  tearDown(() => snackbarKey.currentState?.clearSnackBars());

  Finder inTile(String key, String text) => find.descendant(of: assignKey('item-$key'), matching: find.text(text));

  testWidgets('the sources under their groups, the hint of the one chosen, the limits', (tester) async {
    final editor = AssignEditor();
    await AssignApp(editor).open(tester);
    final tr = assignT.bgmMusic.assign;
    await assignTab(tester, 'search');
    // The tab searches what the plugin read from the title, in Bangumi, 25 results.
    expect(editor.bodiesOf('search').single, {'src': 'bgm', 'kw': 'Sample Single Alice', 'limit': '25'});
    expect(tester.widget<TextField>(assignKey('query')).decoration!.hintText, '歌名、艺术家，或发行页链接');
    expect(tester.widget<DropdownButton<String>>(assignKey('source')).value, 'bgm');
    expect(tester.widget<DropdownButton<int>>(assignKey('limit')).value, 25);
    // Bangumi has no hint.
    expect(assignKey('hint'), findsNothing);

    await tester.tap(assignKey('source'));
    await tester.pumpAndSettle();
    // Every source of the configuration, in its order, each group under its heading, which cannot be chosen.
    final order = [
      'source-group-Bangumi',
      'source-bgm',
      'source-group-资料库',
      'source-local',
      'source-mb',
      'source-discogs',
      'source-group-商店',
      'source-apple',
      'source-mora',
      'source-ototoy',
      'source-bandcamp',
      'source-sonyselect',
      'source-steam',
    ];
    final tops = [for (final key in order) tester.getTopLeft(assignKey(key).last).dy];
    expect(tops, orderedEquals([...tops]..sort()));
    expect(tops.toSet(), hasLength(order.length));
    expect(tester.widget<DropdownMenuItem<String>>(assignKey('source-group-商店').last).enabled, isFalse);
    expect(find.text('本站已收录'), findsWidgets);
    expect(find.text('索尼精选'), findsWidgets);
    await tester.tap(assignKey('source-group-商店').last, warnIfMissed: false);
    await tester.pumpAndSettle();
    expect(editor.bodiesOf('search'), hasLength(1));

    await tester.tap(assignKey('source-mora').last);
    await tester.pumpAndSettle();
    // Changing the source searches again, and its hint shows.
    expect(editor.bodiesOf('search').last, {'src': 'mora', 'kw': 'Sample Single Alice', 'limit': '25'});
    expect(tester.widget<Text>(assignKey('hint')).data, '搜不到时只输入标题或艺术家试试');

    await tester.tap(assignKey('limit'));
    await tester.pumpAndSettle();
    for (final n in [10, 25, 50]) {
      expect(find.text(tr.limitValue(n: n)), findsWidgets);
    }
    expect(find.text(tr.limitValue(n: 100)), findsNothing);
    await tester.tap(assignKey('limit-50').last);
    await tester.pumpAndSettle();
    expect(editor.bodiesOf('search').last, {'src': 'mora', 'kw': 'Sample Single Alice', 'limit': '50'});

    // The hint goes with the tab.
    await assignTab(tester, 'candidates');
    expect(assignKey('hint'), findsNothing);
    expect(assignKey('source'), findsNothing);
  });

  testWidgets('results of Bangumi, of the index, of a store and of a pasted address', (tester) async {
    final editor = AssignEditor();
    final page = AssignApp(editor);
    await page.open(tester);
    await assignTab(tester, 'search');

    // Bangumi: ids, the Chinese name first, the original under it.
    expect(inTile('s7002', '示例专辑'), findsOneWidget);
    expect(inTile('s7002', 'Sample Album'), findsOneWidget);
    expect(inTile('s7002', 'Alice、Bob'), findsOneWidget);
    expect(inTile('s7002', 'Bangumi · 专辑 · 2023-11-20'), findsOneWidget);
    // No Chinese name: the name once.
    expect(inTile('s7003', 'Sample Live'), findsOneWidget);
    expect(assignKey('related-s7002'), findsOneWidget);
    await tester.tap(assignKey('open-s7002'));
    expect(page.links, ['https://example.com/subject/7002']);

    // The index itself: a hand-typed release has no page to open.
    await assignSource(tester, 'local');
    expect(inTile('s3000000002', '示例同人专辑'), findsOneWidget);
    expect(inTile('s3000000002', 'manual · CD · 2009-08-16'), findsOneWidget);
    expect(assignKey('open-s3000000002'), findsNothing);
    expect(assignKey('related-s3000000002'), findsOneWidget);
    expect(assignKey('open-s3000000001'), findsOneWidget);

    // A store: known only by an address, which is what opens; nothing to ask the same work of.
    await assignSource(tester, 'mora');
    const first = 'uhttps://store.example.com/package/101';
    expect(inTile(first, 'Sample Single'), findsOneWidget);
    expect(inTile(first, 'mora · Hi-Res 24bit/96kHz · 2 首 · 2024-04-01'), findsOneWidget);
    expect(assignKey('related-$first'), findsNothing);
    await tester.tap(assignKey('open-$first'));
    expect(page.links.last, 'https://store.example.com/package/101');
    expect(assignKey('item-uhttps://store.example.com/package/102?a=1,2'), findsOneWidget);

    // A pasted address: sent as typed, whatever the source.
    const address = 'https://db.example.com/release/00000000-0000-4000-8000-000000000001';
    await assignSearch(tester, '  $address ');
    expect(editor.bodiesOf('search').last, {'src': 'mora', 'kw': address, 'limit': '25'});
    expect(inTile('u$address', 'Sample Import'), findsOneWidget);
    expect(inTile('u$address', 'MusicBrainz · 12 首 · 2022-08-16'), findsOneWidget);
  });

  testWidgets('a link that is not http(s) is not offered', (tester) async {
    final editor = AssignEditor(
      answer: (op, _) => op == 'search'
          ? assignJson({
              'items': [
                assignUrlItem('https://store.example.com/a', link: 'javascript:alert(1)'),
                assignUrlItem('https://store.example.com/b', name: 'Second'),
              ],
            })
          : null,
    );
    await AssignApp(editor).open(tester);
    await assignTab(tester, 'search');
    expect(assignKey('open-uhttps://store.example.com/a'), findsNothing);
    expect(assignKey('open-uhttps://store.example.com/b'), findsOneWidget);
  });

  testWidgets('an empty keyword sends nothing and asks for one', (tester) async {
    final editor = AssignEditor();
    await AssignApp(editor).open(tester);
    await assignTab(tester, 'search');
    await assignSearch(tester, '   ');
    expect(editor.bodiesOf('search'), hasLength(1));
    expect(find.descendant(of: assignKey('empty'), matching: find.text('输入歌名或艺术家搜索')), findsOneWidget);
    // Another source without a keyword: its hint, still nothing sent.
    await assignSource(tester, 'steam');
    expect(editor.bodiesOf('search'), hasLength(1));
    expect(tester.widget<Text>(assignKey('hint')).data, '结果里也会有游戏本体，选原声那一项');
  });

  testWidgets('no results', (tester) async {
    final editor = AssignEditor(answer: (op, _) => op == 'search' ? assignJson({'items': <Object?>[]}) : null);
    await AssignApp(editor).open(tester);
    await assignTab(tester, 'search');
    expect(find.descendant(of: assignKey('empty'), matching: find.text('没有结果')), findsOneWidget);
  });

  testWidgets('an answer that comes after the source changed is dropped', (tester) async {
    final held = <String, Completer<void>>{};
    final editor = AssignEditor(
      hold: (op, body) => op == 'search' ? (held[body['src']!] = Completer<void>()).future : null,
    );
    await AssignApp(editor).open(tester);
    await tester.tap(assignKey('tab-search'));
    await tester.pump();
    // Bangumi is asked; before it answers the member turns to the store.
    await tester.tap(assignKey('source'));
    await tester.pump(const Duration(seconds: 1));
    await tester.tap(assignKey('source-mora').last);
    await tester.pump(const Duration(seconds: 1));
    expect(editor.bodiesOf('search').map((b) => b['src']), ['bgm', 'mora']);

    held['bgm']!.complete();
    await tester.pump();
    await tester.pump();
    // Bangumi's releases are not listed as the store's.
    expect(assignKey('item-s7001'), findsNothing);
    expect(find.byType(CircularProgressIndicator), findsOneWidget);

    held['mora']!.complete();
    await tester.pumpAndSettle();
    expect(assignKey('item-uhttps://store.example.com/package/101'), findsOneWidget);
    expect(assignKey('item-s7001'), findsNothing);
  });

  testWidgets('an answer that comes after the tab changed is dropped', (tester) async {
    final held = Completer<void>();
    final editor = AssignEditor(hold: (op, _) => op == 'search' ? held.future : null);
    await AssignApp(editor).open(tester);
    await tester.tap(assignKey('tab-search'));
    await tester.pump();
    await tester.tap(assignKey('tab-candidates'));
    await tester.pump();
    held.complete();
    await tester.pumpAndSettle();
    // Still the candidates (7009 is only among them), not the search's results.
    expect(tester.widget<ChoiceChip>(assignKey('tab-candidates')).selected, isTrue);
    expect(assignKey('item-s7009'), findsOneWidget);
    expect(assignKey('item-s7002'), findsNothing);
  });

  testWidgets('too fast: told in the result area; the retry searches again', (tester) async {
    var fast = true;
    final editor = AssignEditor(
      answer: (op, _) => op == 'search' && fast ? (status: 200, data: bgmMusicSample('mod_err_too_fast.json')) : null,
    );
    await AssignApp(editor).open(tester);
    await assignTab(tester, 'search');
    expect(find.descendant(of: assignKey('too-fast'), matching: find.text('操作太频繁，请稍等几秒再试')), findsOneWidget);
    expect(assignKey('error'), findsNothing);
    // Not a message that goes away.
    expect(assignSnackText(tester), isNull);

    fast = false;
    await tester.tap(assignKey('retry'));
    await tester.pumpAndSettle();
    expect(editor.bodiesOf('search'), hasLength(2));
    expect(assignKey('too-fast'), findsNothing);
    expect(assignKey('item-s7001'), findsOneWidget);
  });

  testWidgets('a failed search: told, with a retry', (tester) async {
    var fails = true;
    final editor = AssignEditor(answer: (op, _) => op == 'search' && fails ? AssignEditor.none : null);
    await AssignApp(editor).open(tester);
    await assignTab(tester, 'search');
    expect(find.descendant(of: assignKey('error'), matching: find.text('搜索失败')), findsOneWidget);
    expect(assignKey('too-fast'), findsNothing);

    fails = false;
    await tester.tap(assignKey('retry'));
    await tester.pumpAndSettle();
    expect(editor.bodiesOf('search').last, {'src': 'bgm', 'kw': 'Sample Single Alice', 'limit': '25'});
    expect(assignKey('error'), findsNothing);
    expect(assignKey('item-s7001'), findsOneWidget);
  });

  testWidgets('a reload while the search shows searches the words in the box again', (tester) async {
    final editor = AssignEditor();
    await AssignApp(editor).open(tester);
    await assignTab(tester, 'search');
    await assignSearch(tester, 'my own words');
    await tester.tap(assignKey('menu'));
    await tester.pumpAndSettle();
    await tester.tap(assignKey('rematch'));
    await tester.pumpAndSettle();
    expect(editor.ops.sublist(editor.ops.length - 3), ['rematch', 'thread', 'search']);
    expect(editor.bodiesOf('search').last['kw'], 'my own words');
    // Not back to the candidates; the box keeps the words.
    expect(tester.widget<ChoiceChip>(assignKey('tab-search')).selected, isTrue);
    expect(tester.widget<TextField>(assignKey('query')).controller!.text, 'my own words');
  });

  testWidgets('limited: a note above the results', (tester) async {
    var answers = 0;
    final editor = AssignEditor(
      answer: (op, _) {
        if (op != 'search') return null;
        answers++;
        if (answers == 1) return (status: 200, data: bgmMusicSample('mod_search_limited.json'));
        return assignJson({...assignSample('mod_search_bgm.json'), 'limited': true});
      },
    );
    await AssignApp(editor).open(tester);
    await assignTab(tester, 'search');
    // Nothing found while limited: the note alone, as on the web page.
    expect(
      find.descendant(of: assignKey('items-limited'), matching: find.text(assignT.bgmMusic.errors.limited)),
      findsOneWidget,
    );
    expect(assignKey('empty'), findsNothing);

    await tester.tap(assignKey('search'));
    await tester.pumpAndSettle();
    expect(assignKey('items-limited'), findsOneWidget);
    expect(
      tester.getTopLeft(assignKey('items-limited')).dy,
      lessThan(tester.getTopLeft(assignKey('item-s7001')).dy),
    );
  });

  group('the on-screen keyboard', () {
    Future<void> typeAndSend(WidgetTester tester, {required bool withKey}) async {
      await tester.showKeyboard(assignKey('query'));
      await tester.enterText(assignKey('query'), 'Sample');
      expect(tester.testTextInput.isVisible, isTrue);
      if (withKey) {
        await tester.testTextInput.receiveAction(TextInputAction.search);
      } else {
        await tester.tap(assignKey('search'));
      }
      await tester.pumpAndSettle();
    }

    for (final platform in [TargetPlatform.android, TargetPlatform.iOS]) {
      for (final withKey in [true, false]) {
        testWidgets('$platform: let go when a search is sent (${withKey ? 'its key' : 'the button'})', (
          tester,
        ) async {
          debugDefaultTargetPlatformOverride = platform;
          try {
            final editor = AssignEditor();
            await AssignApp(editor).open(tester, size: const Size(400, 800));
            await assignTab(tester, 'search');
            await tester.ensureVisible(assignKey('query'));
            await typeAndSend(tester, withKey: withKey);
            expect(editor.bodiesOf('search').last['kw'], 'Sample');
            expect(tester.testTextInput.isVisible, isFalse);
            expect(
              tester
                  .widget<EditableText>(find.descendant(of: assignKey('query'), matching: find.byType(EditableText)))
                  .focusNode
                  .hasFocus,
              isFalse,
            );
          } finally {
            debugDefaultTargetPlatformOverride = null;
          }
        });
      }
    }

    testWidgets('a desktop: the box keeps the focus, the next Enter searches again', (tester) async {
      debugDefaultTargetPlatformOverride = TargetPlatform.windows;
      try {
        final editor = AssignEditor();
        await AssignApp(editor).open(tester);
        await assignTab(tester, 'search');
        await typeAndSend(tester, withKey: true);
        expect(
          tester
              .widget<EditableText>(find.descendant(of: assignKey('query'), matching: find.byType(EditableText)))
              .focusNode
              .hasFocus,
          isTrue,
        );
        final sent = editor.bodiesOf('search').length;
        await tester.testTextInput.receiveAction(TextInputAction.search);
        await tester.pumpAndSettle();
        expect(editor.bodiesOf('search'), hasLength(sent + 1));
        // Not a save.
        expect(editor.bodiesOf('assign'), isEmpty);
      } finally {
        debugDefaultTargetPlatformOverride = null;
      }
    });
  });
}
