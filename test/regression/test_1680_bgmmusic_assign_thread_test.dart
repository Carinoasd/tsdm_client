/// The assign page of the music index's editor, opened for a thread (`mod.js` `D.open`, `D.head`, `D.threadDraw`):
///
/// - The thread is read once (`op=thread`, after the editor's page for the form hash and the sources): its title
///   decoded, what the plugin read from the title ("解析：title · artist"), author, date, replies and views, the start
///   of its text, and its picture behind a button while the data saver holds it back.
/// - The releases it is linked to are listed and start as the picks.
/// - With candidates the page starts on them, each with its match; without, on a search of "title artist" in
///   Bangumi, sent at once.
/// - `limited` of the thread is told above it.
/// - A thread the member may not edit, a member without an editor and a read that failed show why, with a retry.
/// - The thread opens from the bar.
library;

import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:talker_flutter/talker_flutter.dart';
import 'package:tsdm_client/features/bgmmusic/repository/bgmmusic_mod_repository.dart';
import 'package:tsdm_client/features/bgmmusic/widgets/music_assign_preview.dart';
import 'package:tsdm_client/i18n/strings.g.dart';
import 'package:tsdm_client/instance.dart';
import 'package:tsdm_client/utils/chinese_display/chinese_converter.dart';
import 'package:tsdm_client/utils/chinese_display/chinese_display.dart';
import 'package:tsdm_client/widgets/failure_view.dart';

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

  testWidgets('the first floor, the parsed line, and the candidates with their match', (tester) async {
    final editor = AssignEditor();
    final page = AssignApp(editor);
    await page.open(tester);
    final tr = assignT.bgmMusic.assign;

    // One page for the form hash and the sources, one read of the thread; nothing searched.
    expect(editor.gets, hasLength(1));
    expect(editor.ops, ['thread']);
    expect(editor.bodiesOf('thread').single, {'tids': '2002'});

    expect(find.text(tr.title), findsOneWidget);
    // The title as the forum stores it is HTML-escaped: decoded once.
    expect(find.text('[示例] Alice - Sample Single & B-side <FLAC>'), findsOneWidget);
    expect(tester.widget<Text>(assignKey('parsed')).data, '解析：Sample Single · Alice');
    expect(find.text('Alice · 2026-12-1 · 12 回复 · 345 浏览'), findsOneWidget);
    expect(find.textContaining('示例单曲 发售日 2024-04-01'), findsOneWidget);
    // The picture of the post waits for the member while the data saver is on.
    expect(assignKey('thread-image-load'), findsOneWidget);

    expect(assignKey('current-none'), findsOneWidget);
    expect(assignKey('none-picked'), findsOneWidget);
    expect(tester.widget<Text>(assignKey('none-picked')).data, tr.nonePicked);

    // The candidates, best first, each with its match.
    expect(tester.widget<ChoiceChip>(assignKey('tab-candidates')).selected, isTrue);
    expect(assignKey('query'), findsNothing);
    final tiles = [
      for (final key in ['s7001', 's7009', 's3000000001']) tester.getTopLeft(assignKey('item-$key')).dy,
    ];
    expect(tiles, orderedEquals([...tiles]..sort()));
    Finder inTile(String key, String text) => find.descendant(of: assignKey('item-$key'), matching: find.text(text));
    expect(inTile('s7001', '示例单曲'), findsOneWidget);
    expect(inTile('s7001', 'Sample Single'), findsOneWidget);
    expect(inTile('s7001', 'Alice'), findsOneWidget);
    expect(inTile('s7001', 'Bangumi · 单曲 · 2024-04-01'), findsOneWidget);
    expect(inTile('s7001', '匹配度 0.41'), findsOneWidget);
    expect(inTile('s7001', '一首示例单曲的简介'), findsOneWidget);
    // A stub the plugin could not fetch: its number and its match.
    expect(inTile('s7009', '#7009'), findsOneWidget);
    expect(inTile('s7009', '匹配度 0.33'), findsOneWidget);
    expect(inTile('s3000000001', '匹配度 0.30'), findsOneWidget);
    expect(inTile('s3000000001', 'mora · 2022-08-16'), findsOneWidget);
    expect(assignKey('limited'), findsNothing);
  });

  testWidgets('the links of the thread are listed and start as the picks', (tester) async {
    final thread = assignSample('mod_thread.json');
    thread['links'] = [(thread['cands'] as List)[0], (thread['cands'] as List)[2]];
    final editor = AssignEditor(answer: (op, _) => op == 'thread' ? assignJson(thread) : null);
    await AssignApp(editor).open(tester);

    expect(assignKey('current-none'), findsNothing);
    expect(find.descendant(of: assignKey('link-s7001'), matching: find.text('示例单曲 (2024)')), findsOneWidget);
    expect(assignKey('link-s3000000001'), findsOneWidget);
    expect(assignKey('picked-s7001'), findsOneWidget);
    expect(assignKey('picked-s3000000001'), findsOneWidget);
    expect(tester.widget<Checkbox>(assignKey('check-s7001')).value, isTrue);
    expect(tester.widget<Checkbox>(assignKey('check-s7009')).value, isFalse);
    expect(find.text(assignT.bgmMusic.assign.save(n: 2)), findsOneWidget);
  });

  testWidgets('no candidates: a search of "title artist" in Bangumi, sent at once; limited told', (tester) async {
    final thread = assignSample('mod_thread_new.json')
      ..['title'] = '新帖子'
      ..['artist'] = 'Bob';
    final editor = AssignEditor(answer: (op, _) => op == 'thread' ? assignJson(thread) : null);
    await AssignApp(editor).open(tester, tid: 2011);

    expect(editor.ops, ['thread', 'search']);
    expect(editor.bodiesOf('search').single, {'src': 'bgm', 'kw': '新帖子 Bob', 'limit': '25'});
    expect(tester.widget<ChoiceChip>(assignKey('tab-search')).selected, isTrue);
    expect(tester.widget<TextField>(assignKey('query')).controller!.text, '新帖子 Bob');
    expect(assignKey('item-s7002'), findsOneWidget);
    // The thread's own `limited`.
    expect(
      find.descendant(of: assignKey('limited'), matching: find.text(assignT.bgmMusic.errors.limited)),
      findsOneWidget,
    );
    // No picture, no text: neither a button nor an empty fold.
    expect(assignKey('thread-image-load'), findsNothing);
    expect(assignKey('thread-more'), findsNothing);
    // Nothing read from the title but the title.
    expect(tester.widget<Text>(assignKey('parsed')).data, '解析：新帖子 · Bob');
  });

  testWidgets('nothing read from the title: no parsed line, the search waits for words', (tester) async {
    final thread = assignSample('mod_thread_new.json')
      ..['title'] = ''
      ..['artist'] = '';
    final editor = AssignEditor(answer: (op, _) => op == 'thread' ? assignJson(thread) : null);
    await AssignApp(editor).open(tester, tid: 2011);
    expect(editor.ops, ['thread']);
    expect(assignKey('parsed'), findsNothing);
    expect(find.descendant(of: assignKey('empty'), matching: find.text('输入歌名或艺术家搜索')), findsOneWidget);
  });

  testWidgets('a long text folds and opens', (tester) async {
    final thread = assignSample('mod_thread.json');
    (thread['preview'] as Map)['text'] = '长文' * 150;
    final editor = AssignEditor(answer: (op, _) => op == 'thread' ? assignJson(thread) : null);
    await AssignApp(editor).open(tester);
    final tr = assignT.bgmMusic.assign;
    final card = find.byType(MusicAssignThreadCard);
    final folded = tester.getSize(card).height;
    await tester.tap(find.descendant(of: assignKey('thread-more'), matching: find.text(tr.showMore)));
    await tester.pumpAndSettle();
    expect(tester.getSize(card).height, greaterThan(folded));
    expect(find.text(tr.showLess), findsOneWidget);
  });

  testWidgets('a thread the member may not edit: told, with a retry', (tester) async {
    var allowed = false;
    final editor = AssignEditor(
      answer: (op, _) =>
          op == 'thread' && !allowed ? (status: 403, data: bgmMusicSample('mod_err_no_thread.json')) : null,
    );
    await AssignApp(editor).open(tester);
    expect(find.byType(FailureView), findsOneWidget);
    expect(find.text('帖子不在你可编辑的版块'), findsOneWidget);
    // Nothing to save.
    expect(assignKey('save'), findsNothing);

    allowed = true;
    await tester.tap(find.text(assignT.general.retry));
    await tester.pumpAndSettle();
    expect(editor.ops, ['thread', 'thread']);
    // The form hash was good: the page is not asked again.
    expect(editor.gets, hasLength(1));
    expect(assignKey('thread'), findsOneWidget);
  });

  testWidgets('no editor for this member: told as the editor list tells it, nothing asked of the plugin', (
    tester,
  ) async {
    final editor = AssignEditor()..page = null;
    await AssignApp(editor).open(tester);
    // Not a load failure: the same view as the editor's list, with its Back.
    expect(find.byType(FailureView), findsNothing);
    expect(find.byKey(const ValueKey('bgmmusic-no-editor')), findsOneWidget);
    expect(find.text(assignT.bgmMusic.edit.noEditor), findsOneWidget);
    expect(find.text(assignT.bgmMusic.edit.noEditorDetail), findsOneWidget);
    expect(find.byKey(const ValueKey('bgmmusic-edit-back')), findsOneWidget);
    expect(editor.posts, isEmpty);
  });

  testWidgets('no answer: a failure with a retry that reads the thread', (tester) async {
    var answers = false;
    final editor = AssignEditor(answer: (op, _) => op == 'thread' && !answers ? AssignEditor.none : null);
    await AssignApp(editor).open(tester);
    expect(find.byType(FailureView), findsOneWidget);
    expect(assignKey('thread'), findsNothing);

    answers = true;
    await tester.tap(find.text(assignT.general.retry));
    await tester.pumpAndSettle();
    expect(editor.ops, ['thread', 'thread']);
    expect(assignKey('thread'), findsOneWidget);
    expect(assignKey('item-s7001'), findsOneWidget);
  });

  testWidgets('the thread opens from the bar', (tester) async {
    final page = AssignApp(AssignEditor());
    await page.open(tester);
    await tester.tap(assignKey('open-thread'));
    await tester.pumpAndSettle();
    expect(page.app.opened.single, '/thread/v1?tid=2002');
  });

  testWidgets("Traditional script: the Chinese name and the plugin's words converted, the original name kept", (
    tester,
  ) async {
    ChineseDisplay.instance.useConverters(
      t2s: ChineseConverter.parse(File(chineseDisplayT2sAsset).readAsStringSync()),
      s2t: ChineseConverter.parse(File(chineseDisplayS2tAsset).readAsStringSync()),
    );
    addTearDown(ChineseDisplay.instance.useConverters);
    final thread = assignSample('mod_thread.json');
    ((thread['cands'] as List)[0] as Map)['name'] = '単曲の例';
    // A release with only its own (Japanese) name, in characters the conversion would rewrite.
    ((thread['cands'] as List)[1] as Map)['name'] = '学園天国';
    final editor = AssignEditor(answer: (op, _) => op == 'thread' ? assignJson(thread) : null);
    await AssignApp(editor).open(tester, locale: AppLocale.zhTw, chineseDisplay: ChineseDisplayMode.traditional);
    Finder inTile(String text) => find.descendant(of: assignKey('item-s7001'), matching: find.text(text));
    expect(inTile('示例單曲'), findsOneWidget);
    // A Japanese name is not run through the conversion.
    expect(inTile('単曲の例'), findsOneWidget);
    expect(inTile('Bangumi · 單曲 · 2024-04-01'), findsOneWidget);
    expect(inTile('匹配度 0.41'), findsOneWidget);
    expect(find.descendant(of: assignKey('item-s7009'), matching: find.text('学園天国')), findsOneWidget);
  });
}
