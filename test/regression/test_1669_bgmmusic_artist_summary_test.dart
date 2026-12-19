/// The summary on the page of an artist of the music index (`do=artist`, music.js `artistView`):
///
/// - A text while it loads, then the summary in the member's script, cut to a few lines with more / less.
/// - Nothing when the plugin has no such artist or no summary.
/// - A failure says so with a retry, and the retry asks once.
/// - Kept for the run per account and artist: the page opened again asks nothing.
/// - Asked again when shown after the index changed through the app, what was shown staying meanwhile.
/// - An answer that came after the account changed is dropped; the other account never sees it.
library;

import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tsdm_client/features/bgmmusic/repository/bgmmusic_shared.dart';
import 'package:tsdm_client/features/bgmmusic/view/bgmmusic_artist_page.dart';
import 'package:tsdm_client/shared/models/data_saver_mode.dart';
import 'package:tsdm_client/utils/chinese_display/chinese_converter.dart';

import 'fixtures/bgmmusic_p_pages.dart';
import 'fixtures/bgmmusic_pages.dart';

/// The plugin's answer with [summary].
BgmMusicHttp _answer(String summary, {int aid = 9001}) => (
  status: 200,
  data: jsonEncode({'id': aid, 'summary': summary}),
);

const ValueKey<String> _loading = ValueKey('bgmmusic-artist-summary-loading');
const ValueKey<String> _failed = ValueKey('bgmmusic-artist-summary-failed');
const ValueKey<String> _retry = ValueKey('bgmmusic-artist-summary-retry');
const ValueKey<String> _summary = ValueKey('bgmmusic-artist-summary');
const ValueKey<String> _text = ValueKey('bgmmusic-folded-text');
const ValueKey<String> _toggle = ValueKey('bgmmusic-folded-toggle');

void main() {
  musicPagesSetUp();

  late MusicFakeForum forum;
  late MusicTestApp app;

  setUp(() => forum = MusicFakeForum(wall: musicMemberWall));

  /// The `do=artist` asked so far.
  List<String> asked() => forum.gets.where((u) => u.contains('do=artist')).toList();

  /// Show the page of artist [aid] in a new app.
  Future<void> show(
    WidgetTester tester, {
    int aid = 9001,
    bool settle = true,
    Size size = const Size(800, 2400),
    ChineseDisplayMode mode = ChineseDisplayMode.off,
  }) async {
    app = MusicTestApp(forum);
    await app.pump(
      tester,
      (repo) => BgmMusicArtistPage(
        aid: aid,
        fid: 20,
        repository: repo,
        dataSaver: DataSaverMode.always,
        currentUid: () => forum.uid,
      ),
      currentUid: () => forum.uid,
      chineseDisplay: mode,
      size: size,
      settle: settle,
    );
  }

  /// The summary shown, null for none.
  String? shown(WidgetTester tester) =>
      find.byKey(_text).evaluate().isEmpty ? null : tester.widget<SelectableText>(find.byKey(_text)).data;

  testWidgets('a text while it loads, then the summary', (tester) async {
    final held = Completer<BgmMusicHttp?>();
    forum.artist = (_) => held.future;
    await show(tester);
    expect(find.byKey(_loading), findsOneWidget);
    expect(find.text('加载中…'), findsOneWidget);
    expect(asked(), ['$bgmMusicApiUrl&do=artist&aid=9001']);
    // The rest of the page does not wait for it.
    expect(musicThreadsShown(tester), hasLength(5));
    held.complete(_answer('示例歌手，2020 年出道。'));
    await tester.pumpAndSettle();
    expect(find.byKey(_loading), findsNothing);
    expect(shown(tester), '示例歌手，2020 年出道。');
    expect(find.byKey(_toggle), findsNothing, reason: 'a short summary needs no button');
  });

  testWidgets('a long summary is folded, with more and less', (tester) async {
    forum.artist = (_) => _answer(List.filled(100, '这是一段很长的示例简介。').join('\n'));
    await show(tester, size: const Size(400, 800));
    expect(tester.widget<SelectableText>(find.byKey(_text)).maxLines, 6);
    expect(find.text('展开'), findsOneWidget);
    await tester.tap(find.byKey(_toggle));
    await tester.pumpAndSettle();
    expect(tester.widget<SelectableText>(find.byKey(_text)).maxLines, isNull);
    expect(find.text('收起'), findsOneWidget);
    // The button is now under the whole text, off the screen.
    await tester.ensureVisible(find.byKey(_toggle));
    await tester.pumpAndSettle();
    // Read to its end: the start of the text is far above the screen.
    expect(tester.getRect(find.byKey(_text)).top, lessThan(-800));
    await tester.tap(find.byKey(_toggle));
    await tester.pumpAndSettle();
    expect(tester.widget<SelectableText>(find.byKey(_text)).maxLines, 6);
    // Folded again, the page is far shorter than where it was scrolled to: the summary and its button are brought
    // back into view, not left above the screen.
    final text = tester.getRect(find.byKey(_text));
    expect(text.top, greaterThanOrEqualTo(0));
    expect(text.top, lessThan(800));
    expect(tester.getRect(find.byKey(_toggle)).bottom, lessThanOrEqualTo(800));
    expect(find.text('展开').hitTestable(), findsOneWidget);
  });

  testWidgets('a short fold where the text is in view moves nothing', (tester) async {
    forum.artist = (_) => _answer(List.filled(10, '这是一段示例简介。').join('\n'));
    await show(tester, size: const Size(400, 800));
    final list = tester.state<ScrollableState>(
      find.descendant(of: find.byKey(const ValueKey('bgmmusic-artist-list')), matching: find.byType(Scrollable)).first,
    );
    await tester.tap(find.byKey(_toggle));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(_toggle));
    await tester.pumpAndSettle();
    expect(list.position.pixels, 0);
  });

  testWidgets("the summary is shown in the member's script, without the blanks around it", (tester) async {
    musicUseConverters();
    forum.artist = (_) => _answer('\n 示例乐团的简介 \n');
    await show(tester, mode: ChineseDisplayMode.traditional);
    expect(shown(tester), '示例樂團的簡介');
  });

  testWidgets('nothing for an artist the plugin does not have, or one without a summary', (tester) async {
    forum.artist = (_) => (status: 404, data: '{"error":"not_found"}');
    await show(tester);
    for (final key in [_loading, _failed, _summary, _text]) {
      expect(find.byKey(key), findsNothing, reason: '$key');
    }
    await tester.pumpWidget(const SizedBox());
    forum.artist = (_) => _answer('  ');
    await show(tester, aid: 9002);
    for (final key in [_loading, _failed, _summary, _text]) {
      expect(find.byKey(key), findsNothing, reason: '$key');
    }
    // Both answers are kept: nothing is asked again.
    await tester.pumpWidget(const SizedBox());
    await show(tester);
    expect(asked(), hasLength(2));
  });

  testWidgets('a failure says so; the retry asks once and shows the summary', (tester) async {
    forum.artist = (_) => (status: 500, data: '{"error":"oops"}');
    await show(tester);
    expect(find.byKey(_failed), findsOneWidget);
    expect(find.text('加载失败'), findsOneWidget);
    expect(find.byKey(_loading), findsNothing);
    expect(asked(), hasLength(1));
    // Still failing: the line stays, with its button.
    await tester.tap(find.byKey(_retry));
    await tester.pumpAndSettle();
    expect(find.byKey(_failed), findsOneWidget);
    expect(asked(), hasLength(2));
    // A press while the answer is out asks nothing more.
    final held = Completer<BgmMusicHttp?>();
    forum.artist = (_) => held.future;
    await tester.tap(find.byKey(_retry));
    await tester.pump();
    await tester.tap(find.byKey(_retry));
    await tester.pump();
    expect(asked(), hasLength(3));
    expect(find.byKey(_retry), findsOneWidget, reason: 'the button stays until the answer comes');
    held.complete(_answer('回来了'));
    await tester.pumpAndSettle();
    expect(shown(tester), '回来了');
    expect(find.byKey(_failed), findsNothing);
  });

  testWidgets('a failure is asked again by its retry only, not by every rebuild of the page', (tester) async {
    forum = MusicFakeForum(wall: musicEditorWall, artist: (_) => (status: 500, data: '{"error":"oops"}'));
    await show(tester);
    expect(find.byKey(_failed), findsOneWidget);
    expect(asked(), hasLength(1));
    // The manage switch rebuilds the page: nothing is asked.
    final manage = find.byKey(const ValueKey('bgmmusic-artist-manage'));
    for (var i = 0; i < 3; i++) {
      await tester.tap(manage);
      await tester.pumpAndSettle();
    }
    expect(asked(), hasLength(1));
    expect(find.byKey(_failed), findsOneWidget);
    await tester.tap(find.byKey(_retry));
    await tester.pumpAndSettle();
    expect(asked(), hasLength(2));
  });

  testWidgets('a summary asked again after a change that fails is asked once, not on every rebuild', (tester) async {
    forum = MusicFakeForum(wall: musicEditorWall, artist: (_) => _answer('以前的简介'));
    await show(tester);
    forum.artist = (_) => (status: 500, data: '{"error":"oops"}');
    bgmMusicChanges.value++;
    await tester.pumpAndSettle();
    expect(asked(), hasLength(2));
    expect(shown(tester), '以前的简介', reason: 'what was shown stays');
    final manage = find.byKey(const ValueKey('bgmmusic-artist-manage'));
    for (var i = 0; i < 3; i++) {
      await tester.tap(manage);
      await tester.pumpAndSettle();
    }
    expect(asked(), hasLength(2));
  });

  testWidgets('a change while the summary is asked: asked again when the answer comes', (tester) async {
    final held = Completer<BgmMusicHttp?>();
    forum.artist = (_) => held.future;
    await show(tester);
    expect(asked(), hasLength(1));
    // Changed while the answer is out: the answer is of before.
    forum.artist = (_) => _answer('新的简介');
    bgmMusicChanges.value++;
    await tester.pumpAndSettle();
    expect(forum.walls, 2);
    held.complete(_answer('以前的简介'));
    await tester.pumpAndSettle();
    expect(asked(), hasLength(2));
    expect(shown(tester), '新的简介');
  });

  testWidgets('the page closed while the summary is asked: the answer is kept for the next time', (tester) async {
    final held = Completer<BgmMusicHttp?>();
    forum.artist = (_) => held.future;
    await show(tester);
    await tester.pumpWidget(const SizedBox());
    held.complete(_answer('关掉之后才到的简介'));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    forum.artist = (_) => fail('asked again');
    await show(tester);
    expect(shown(tester), '关掉之后才到的简介');
    expect(asked(), hasLength(1));
  });

  testWidgets('no answer at all is a failure too, and a failure is not kept', (tester) async {
    forum.artist = (_) => null;
    await show(tester);
    expect(find.byKey(_failed), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
    forum.artist = (_) => _answer('第二次');
    await show(tester);
    expect(shown(tester), '第二次');
    expect(asked(), hasLength(2));
  });

  testWidgets('kept for the run: the page opened again shows it at once and asks nothing', (tester) async {
    forum.artist = (aid) => _answer('简介 $aid', aid: aid);
    await show(tester);
    expect(shown(tester), '简介 9001');
    await tester.pumpWidget(const SizedBox());
    forum.artist = (_) => fail('asked again');
    // Not settled: it is there in the first frames.
    await show(tester, settle: false);
    await tester.pump();
    expect(shown(tester), '简介 9001');
    expect(asked(), hasLength(1));
    await tester.pumpAndSettle();
    // Another artist is another question.
    await tester.pumpWidget(const SizedBox());
    forum.artist = (aid) => _answer('简介 $aid', aid: aid);
    await show(tester, aid: 9002);
    expect(shown(tester), '简介 9002');
    expect(asked().last, '$bgmMusicApiUrl&do=artist&aid=9002');
  });

  testWidgets('asked again after the index changed through the app, the old one shown meanwhile', (tester) async {
    forum.artist = (_) => _answer('以前的简介');
    await show(tester);
    expect(shown(tester), '以前的简介');
    final held = Completer<BgmMusicHttp?>();
    forum.artist = (_) => held.future;
    // An edit (the artist refreshed from Bangumi): the page on top reads the index again, and the summary with it.
    bgmMusicChanges.value++;
    await tester.pumpAndSettle();
    expect(forum.walls, 2);
    expect(asked(), hasLength(2));
    expect(shown(tester), '以前的简介');
    expect(find.byKey(_loading), findsNothing);
    held.complete(_answer('新的简介'));
    await tester.pumpAndSettle();
    expect(shown(tester), '新的简介');
    // Nothing more without another change.
    await tester.pumpWidget(const SizedBox());
    await show(tester);
    expect(asked(), hasLength(2));
    expect(shown(tester), '新的简介');
  });

  testWidgets('a page opened after a change asks again, even though a summary is kept', (tester) async {
    forum.artist = (_) => _answer('以前的简介');
    await show(tester);
    await tester.pumpWidget(const SizedBox());
    bgmMusicChanges.value++;
    forum.artist = (_) => _answer('新的简介');
    await show(tester);
    expect(asked(), hasLength(2));
    expect(shown(tester), '新的简介');
  });

  testWidgets('an answer that comes after the account changed under the page is dropped', (tester) async {
    final held = Completer<BgmMusicHttp?>();
    forum.artist = (_) => held.future;
    await show(tester);
    expect(find.byKey(_loading), findsOneWidget);
    // The cookie changed under the page: nobody told it yet.
    forum.uid = 1001;
    held.complete(_answer('只给 1000 看的简介'));
    await tester.pumpAndSettle();
    expect(shown(tester), isNull);
    expect(find.byKey(_loading), findsNothing, reason: 'no loading text for good');
    expect(find.byKey(_failed), findsNothing, reason: 'a retry by this page could not help');
    // The page of the new account asks for itself.
    await tester.pumpWidget(const SizedBox());
    forum.artist = (_) => _answer('1001 的简介');
    await show(tester);
    expect(shown(tester), '1001 的简介');
    expect(asked(), hasLength(2));
  });

  testWidgets('another account logs in: the page starts over and asks for that account', (tester) async {
    forum.artist = (_) => _answer('${forum.uid} 的简介');
    await show(tester);
    expect(shown(tester), '1000 的简介');
    app.auth.switchTo(1001);
    await tester.pumpAndSettle();
    expect(shown(tester), '1001 的简介', reason: "never the other account's");
    expect(asked(), hasLength(2));
    // Each account keeps its own.
    app.auth.switchTo(1000);
    await tester.pumpAndSettle();
    expect(shown(tester), '1000 的简介');
    expect(asked(), hasLength(2));
  });
}
