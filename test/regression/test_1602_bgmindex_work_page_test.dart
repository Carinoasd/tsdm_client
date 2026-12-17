/// The work page of the Bangumi index plugin (its dialog in `static/app.js`), with a fake forum:
///
/// - The threads newest first, with a type switch when they are of several types; a tap opens the thread.
/// - The names, kind, dates, episodes, score and rank; the tags.
/// - The summary asked when shown, in the app's language, else the Chinese one with the note.
/// - The seasons of the series the wall knows, another one shown in place.
/// - The music of the music index, none without it (`musicUrl` empty).
/// - Opened from a link, the page loads the wall of its forum.
/// - The keyboard focus stays on a season tile pressed and on the cover whose load button was pressed; the load
///   button of a blurred cover is not blurred.
/// - The fallback note only while the summary is in the other script; none at all when the account changed.
/// - Forum text of a thread row (the release group) in the chosen script.
/// - The manage mode: an edit button per thread of the forums edited, opening the assignment page, then the wall
///   loads again once the index changed.
/// - With large text on a narrow phone a section's link goes under its title; a blurred season's R18 mark is in its
///   label.
library;

import 'dart:convert';

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:talker_flutter/talker_flutter.dart';
import 'package:tsdm_client/features/bgmindex/models/bgmindex.dart';
import 'package:tsdm_client/features/bgmindex/repository/bgmindex_repository.dart';
import 'package:tsdm_client/features/bgmindex/utils/wall_choices_store.dart';
import 'package:tsdm_client/features/bgmindex/utils/wall_logic.dart';
import 'package:tsdm_client/features/bgmindex/view/bgmindex_work_page.dart';
import 'package:tsdm_client/features/bgmindex/widgets/wall_controller.dart';
import 'package:tsdm_client/features/bgmindex/widgets/work_summary.dart';
import 'package:tsdm_client/i18n/strings.g.dart';
import 'package:tsdm_client/instance.dart';
import 'package:tsdm_client/shared/models/data_saver_mode.dart';
import 'package:tsdm_client/shared/providers/cookie_provider/cookie_provider.dart';
import 'package:tsdm_client/shared/providers/image_cache_provider/image_cache_provider.dart';
import 'package:tsdm_client/shared/providers/net_client_provider/net_client_provider.dart';
import 'package:tsdm_client/utils/chinese_display/chinese_converter.dart';
import 'package:tsdm_client/utils/chinese_display/chinese_display.dart';
import 'package:tsdm_client/widgets/cached_image/cached_image.dart';

import 'fixtures/bgmindex_pages.dart';

Translations get tr => LocaleSettings.instance.currentTranslations;

/// The editor's wall with two more threads of subject 5001, of types 1 and 2.
Map<String, dynamic> _wall({String? musicUrl}) {
  final wall = bgmEditorWall();
  (wall['threads'] as List).addAll([
    {
      'id': 1004,
      'f': 11,
      't': 1,
      's': '[示例字幕组] 示例作品 01-12',
      'a': 'Bob',
      'd': 1700000500,
      'lp': 1700000500,
      'sids': [5001],
    },
    {
      'id': 1005,
      'f': 13,
      't': 2,
      's': '示例作品 BDMV',
      'a': 'Carol',
      'd': 1700000050,
      'lp': 1700000050,
      'sids': [5001],
    },
  ]);
  if (musicUrl != null) wall['musicUrl'] = musicUrl;
  return wall;
}

/// No network: a picture asked fails at once.
final class _OfflineAdapter implements HttpClientAdapter {
  @override
  Future<ResponseBody> fetch(RequestOptions options, Stream<Uint8List>? requestStream, Future<void>? cancelFuture) =>
      throw DioException.connectionError(requestOptions: options, reason: 'offline');

  @override
  void close({bool force = false}) {}
}

/// A Simplified to Traditional dictionary of the characters the tests show.
ChineseConverter _s2t() => ChineseConverter.parse('组\t組\n简\t簡\n体\t體\n');

BgmIndexWorkData _data(Map<String, dynamic> wall) =>
    BgmIndexWorkData(index: BgmIndexWallIndex(decodeBgmIndexWall(jsonEncode(wall))!));

void main() {
  setUpAll(() async {
    talker = TalkerFlutter.init(settings: TalkerSettings(enabled: false));
    await bgmLoadLocales();
  });

  setUp(() {
    BgmIndexRepository.resetMemory();
    BgmIndexWallMemory.reset();
    // The choices are kept in memory: none of these tests reads or writes the files of a real directory.
    BgmIndexWallMemory.store = BgmIndexWallChoicesStore.memory();
    resetWorkSummaries();
  });

  tearDown(ChineseDisplay.instance.useConverters);

  Future<BgmTestApp> show(
    WidgetTester tester, {
    Object? initialData,
    Map<String, dynamic> Function()? wall,
    int sid = 5001,
    AppLocale locale = AppLocale.zhCn,
    ChineseDisplayMode chineseDisplay = ChineseDisplayMode.off,
    BgmFakeForum? forum,
  }) async {
    final app = BgmTestApp(forum ?? BgmFakeForum(wall: wall ?? _wall));
    await app.pump(
      tester,
      (repo) => BgmIndexWorkPage(
        sid: sid,
        fid: 10,
        initialData: initialData,
        repository: repo,
        dataSaver: DataSaverMode.always,
      ),
      locale: locale,
      chineseDisplay: chineseDisplay,
    );
    return app;
  }

  Finder thread(int tid) => find.byKey(ValueKey('bgmindex-thread-$tid'));

  List<int> order(WidgetTester tester) {
    final ids = [
      for (final tid in [1001, 1004, 1005])
        if (thread(tid).evaluate().isNotEmpty) tid,
    ]..sort((a, b) => tester.getTopLeft(thread(a)).dy.compareTo(tester.getTopLeft(thread(b)).dy));
    return ids;
  }

  testWidgets('the threads newest first, a type switch, a tap opening the thread', (tester) async {
    final app = await show(tester, initialData: _data(_wall()));
    expect(app.forum.walls, 0, reason: 'the wall given is used');
    await tester.ensureVisible(thread(1005));
    await tester.pumpAndSettle();
    expect(order(tester), [1004, 1001, 1005]);
    expect(find.text(tr.bgmIndex.work.threads(n: 3)), findsOneWidget);
    expect(find.byKey(const ValueKey('bgmindex-thread-type-all')), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('bgmindex-thread-type-2')));
    await tester.pumpAndSettle();
    expect(order(tester), [1005]);
    await tester.tap(find.byKey(const ValueKey('bgmindex-thread-type-all')));
    await tester.pumpAndSettle();
    await tester.tap(find.textContaining('示例作品 01-12', findRichText: true));
    await tester.pumpAndSettle();
    expect(app.opened.last, '/thread/v1?tid=1004');
  });

  testWidgets('a thread row: forum, group, episodes, size, author, price and read permission', (tester) async {
    await show(tester, initialData: _data(_wall()), sid: 5002);
    final row = thread(1002);
    await tester.ensureVisible(row);
    await tester.pumpAndSettle();
    for (final text in [
      '高清区',
      '示例字幕组',
      'TV 01-12 Fin',
      '1080p',
      '12.5G',
      'Bob',
      tr.bgmIndex.work.stats(replies: 5, views: 120),
      tr.bgmIndex.work.price(n: 3),
      tr.bgmIndex.work.readPerm(n: 10),
      '完结',
    ]) {
      expect(
        find.descendant(of: row, matching: find.textContaining(text, findRichText: true)),
        findsWidgets,
        reason: text,
      );
    }
    // One type only: no switch.
    expect(find.byKey(const ValueKey('bgmindex-thread-type-all')), findsNothing);
  });

  testWidgets('the head: names, kind, dates, episodes, score and rank, tags; the summary in the language', (
    tester,
  ) async {
    final app = await show(tester, initialData: _data(_wall()));
    expect(find.text('示例作品'), findsWidgets);
    expect(find.text('サンプル作品'), findsOneWidget);
    expect(find.text('Sample Work'), findsOneWidget);
    expect(find.text(tr.bgmIndex.kinds.tv), findsOneWidget);
    expect(find.text(tr.bgmIndex.work.dates(start: '2022-10-08', end: '2022-12-24')), findsOneWidget);
    expect(find.text(tr.bgmIndex.work.episodes(n: 12)), findsOneWidget);
    expect(find.text('${tr.bgmIndex.work.score(score: '8.4')} ${tr.bgmIndex.work.rank(rank: 72)}'), findsOneWidget);
    for (final tag in ['音乐', '日常', '漫画改']) {
      expect(find.byKey(ValueKey('bgmindex-work-tag-$tag')), findsOneWidget, reason: tag);
    }
    expect(find.byKey(const ValueKey('bgmindex-work-tag-TV')), findsNothing);
    expect(app.forum.gets.where((u) => u.contains('do=subject&sid=5001')), hasLength(1));
    expect(find.text('一段示例简介…'), findsOneWidget);
    expect(find.byKey(const ValueKey('bgmindex-summary-fallback')), findsNothing);
  });

  testWidgets('no summary in English: the Chinese one with the note', (tester) async {
    final forum = BgmFakeForum(
      wall: _wall,
      subject: (sid) => (
        status: 200,
        data: jsonEncode({
          'id': sid,
          'summary': {'cn': '只有中文'},
        }),
      ),
    );
    await show(tester, initialData: _data(_wall()), forum: forum, locale: AppLocale.en);
    expect(find.text('只有中文'), findsOneWidget);
    expect(find.text(tr.bgmIndex.work.summaryFallback), findsOneWidget);
  });

  testWidgets('a summary that failed: a retry', (tester) async {
    var fail = true;
    final forum = BgmFakeForum(
      wall: _wall,
      subject: (sid) => fail
          ? null
          : (
              status: 200,
              data: jsonEncode({
                'id': sid,
                'summary': {'cn': '后来的简介'},
              }),
            ),
    );
    await show(tester, initialData: _data(_wall()), forum: forum);
    expect(find.text(tr.bgmIndex.errors.failed), findsOneWidget);
    fail = false;
    await tester.tap(find.byKey(const ValueKey('bgmindex-summary-retry')));
    await tester.pumpAndSettle();
    expect(find.text('后来的简介'), findsOneWidget);
  });

  testWidgets('the seasons the wall knows; another one shown in place', (tester) async {
    final app = await show(tester, initialData: _data(_wall()));
    expect(find.text(tr.bgmIndex.work.seasons(n: 2)), findsOneWidget);
    expect(find.byKey(const ValueKey('bgmindex-season-5001')), findsOneWidget);
    expect(find.byKey(const ValueKey('bgmindex-season-5004')), findsNothing);
    await tester.tap(find.byKey(const ValueKey('bgmindex-season-5002')));
    await tester.pumpAndSettle();
    expect(find.text('另一部作品'), findsWidgets);
    expect(app.forum.gets.where((u) => u.contains('do=subject&sid=5002')), hasLength(1));
    expect(app.router.state.uri.toString(), '/', reason: 'shown in place, as the dialog does');
  });

  testWidgets('the music of the music index; none without it', (tester) async {
    await show(tester, initialData: _data(_wall()));
    expect(find.byKey(const ValueKey('bgmindex-music')), findsOneWidget);
    expect(find.byKey(const ValueKey('bgmindex-music-7001')), findsOneWidget);
    expect(find.byKey(const ValueKey('bgmindex-music-all')), findsOneWidget);
    expect(find.text(tr.bgmIndex.work.music(n: 2)), findsOneWidget);
  });

  testWidgets('no music index: no music', (tester) async {
    await show(tester, initialData: _data(_wall(musicUrl: '')));
    expect(find.byKey(const ValueKey('bgmindex-music')), findsNothing);
    expect(find.byKey(const ValueKey('bgmindex-music-all')), findsNothing);
  });

  testWidgets('opened from a link: the wall of the forum is loaded', (tester) async {
    final app = await show(tester);
    expect(app.forum.gets.first, '${BgmIndexRepository.apiUrl}&do=list&fid=10');
    expect(find.text('サンプル作品'), findsOneWidget);
  });

  testWidgets('the manage mode: an edit button per thread, the assignment page, then the wall again', (tester) async {
    BgmIndexWallMemory.manage = true;
    final app = await show(tester, initialData: _data(_wall()));
    final edit = find.byKey(const ValueKey('bgmindex-thread-edit-1001'));
    await tester.ensureVisible(edit);
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('bgmindex-thread-edit-1004')), findsOneWidget);
    await tester.tap(edit);
    await tester.pumpAndSettle();
    expect(app.opened.last, '/bgmIndexAssign/1001?fid=12');
    await app.back(tester);
    expect(app.forum.walls, 0, reason: 'nothing written: nothing read again');
    await tester.tap(edit);
    await tester.pumpAndSettle();
    // The assignment saved: the index moved.
    BgmIndexRepository.changes.value++;
    await app.back(tester);
    expect(app.forum.walls, 1);
  });

  testWidgets('a member: no manage mode, no edit button', (tester) async {
    BgmIndexWallMemory.manage = true;
    await show(tester, initialData: _data(bgmMemberWall()), sid: 5002);
    expect(find.byKey(const ValueKey('bgmindex-work-manage')), findsNothing);
    expect(find.byKey(const ValueKey('bgmindex-thread-edit-1002')), findsNothing);
    // The manage mode remembered from a wall the member edits does not reach a work the member may not edit.
    expect(find.byKey(const ValueKey('bgmindex-work-fix-subject')), findsNothing);
  });

  testWidgets('the manage mode: no edit button for a thread of a forum the editor may not edit', (tester) async {
    Map<String, dynamic> wall() {
      final w = _wall();
      // Forum 14 is on the wall (a section above several forums) but not among the forums edited (11, 12, 13): the
      // plugin would refuse a change to its thread, so no button offers one.
      (w['forums'] as Map)['14'] = '其他区';
      (w['threads'] as List).add({
        'id': 1008,
        'f': 14,
        't': 1,
        's': '示例作品 其他区的帖子',
        'a': 'Bob',
        'd': 1700000600,
        'lp': 1700000600,
        'sids': [5001],
      });
      return w;
    }

    BgmIndexWallMemory.manage = true;
    await show(tester, initialData: _data(wall()));
    expect(find.textContaining('其他区的帖子', findRichText: true), findsOneWidget);
    expect(find.byKey(const ValueKey('bgmindex-thread-edit-1001')), findsOneWidget);
    expect(find.byKey(const ValueKey('bgmindex-thread-edit-1008')), findsNothing);
  });

  testWidgets('a season tile pressed with the keyboard keeps the focus', (tester) async {
    await show(tester, initialData: _data(_wall()));
    final tile = find.descendant(
      of: find.byKey(const ValueKey('bgmindex-season-5002')),
      matching: find.byType(InkWell),
    );
    final node = Focus.of(tester.element(find.descendant(of: tile, matching: find.byType(Column)).first))
      ..requestFocus();
    await tester.pumpAndSettle();
    expect(node.hasPrimaryFocus, isTrue);
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    expect(find.text('另一部作品'), findsWidgets, reason: 'the season is shown');
    expect(FocusManager.instance.primaryFocus, same(node), reason: 'the tile, now the season shown, keeps the focus');
    final handle = tester.ensureSemantics();
    expect(
      tester.getSemantics(find.byKey(const ValueKey('bgmindex-season-5002'))),
      isSemantics(isButton: true, isSelected: true, isFocused: true),
    );
    handle.dispose();
  });

  testWidgets('the load button of a blurred cover: not blurred, and the focus stays on the cover once pressed', (
    tester,
  ) async {
    getIt.registerSingleton<ImageCacheProvider>(
      ImageCacheProvider(
        NetClientProvider.buildNoCookie(
          dio: Dio()..httpClientAdapter = _OfflineAdapter(),
          cookie: CookieProvider.buildEmpty(),
        ),
      ),
    );
    addTearDown(() => getIt.unregister<ImageCacheProvider>());
    // 5002 is for adults; the data saver holds its cover back.
    await show(tester, initialData: _data(_wall()), sid: 5002);
    final load = find.widgetWithIcon(IconButton, Icons.image_outlined);
    expect(load, findsOneWidget);
    expect(find.byTooltip(tr.imageGallery.tapToLoad), findsOneWidget);
    expect(find.ancestor(of: load, matching: find.byType(ImageFiltered)), findsNothing);
    final node = Focus.of(tester.element(find.descendant(of: load, matching: find.byType(Icon))))..requestFocus();
    await tester.pumpAndSettle();
    expect(node.hasPrimaryFocus, isTrue);
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    expect(load, findsNothing);
    expect(find.byType(CachedImage), findsOneWidget);
    final focused = FocusManager.instance.primaryFocus!;
    expect(focused, isNot(isA<FocusScopeNode>()), reason: 'not dropped to the page');
    expect(focused.debugLabel, 'bgmindex cover');
  });

  testWidgets('a summary in the other script converted: no fallback note; not converted: the note', (tester) async {
    ChineseDisplay.instance.useConverters(s2t: _s2t());
    BgmFakeForum forum() => BgmFakeForum(
      wall: _wall,
      subject: (sid) => (
        status: 200,
        data: jsonEncode({
          'id': sid,
          'summary': {'cn': '只有简体'},
        }),
      ),
    );
    await show(
      tester,
      initialData: _data(_wall()),
      forum: forum(),
      locale: AppLocale.zhTw,
      chineseDisplay: ChineseDisplayMode.traditional,
    );
    expect(find.text('只有簡體'), findsOneWidget);
    expect(find.byKey(const ValueKey('bgmindex-summary-fallback')), findsNothing);

    resetWorkSummaries();
    await show(tester, initialData: _data(_wall()), forum: forum(), locale: AppLocale.zhTw);
    expect(find.text('只有简体'), findsOneWidget);
    expect(find.byKey(const ValueKey('bgmindex-summary-fallback')), findsOneWidget);
  });

  testWidgets('a summary that came for the account before: no loading text left', (tester) async {
    late final BgmFakeForum forum;
    forum = BgmFakeForum(
      wall: _wall,
      subject: (sid) {
        forum.uid = 1001;
        return (
          status: 200,
          data: jsonEncode({
            'id': sid,
            'summary': {'cn': '旧账号的简介'},
          }),
        );
      },
    );
    await show(tester, initialData: _data(_wall()), forum: forum);
    expect(find.byKey(const ValueKey('bgmindex-summary-loading')), findsNothing);
    expect(find.text('旧账号的简介'), findsNothing);
  });

  testWidgets('the release group of a thread in the chosen script', (tester) async {
    ChineseDisplay.instance.useConverters(s2t: _s2t());
    await show(
      tester,
      initialData: _data(_wall()),
      sid: 5002,
      locale: AppLocale.zhTw,
      chineseDisplay: ChineseDisplayMode.traditional,
    );
    final row = thread(1002);
    await tester.ensureVisible(row);
    await tester.pumpAndSettle();
    expect(find.descendant(of: row, matching: find.text('示例字幕組')), findsOneWidget);
    expect(find.descendant(of: row, matching: find.text('示例字幕组')), findsNothing);
  });

  testWidgets('large text on a narrow phone: the link of the music header goes under the title', (tester) async {
    await show(tester, initialData: _data(_wall()));
    tester.view.physicalSize = const Size(320, 2400);
    tester.platformDispatcher.textScaleFactorTestValue = 2;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    await tester.pumpAndSettle();
    final all = find.byKey(const ValueKey('bgmindex-music-all'));
    await tester.ensureVisible(all);
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull, reason: 'no overflow');
    final title = find.text(tr.bgmIndex.work.music(n: 2));
    // Squeezed beside the link, the title took a glyph per line.
    expect(tester.getSize(title).height, lessThan(100));
    expect(tester.getTopLeft(all).dy, greaterThan(tester.getTopLeft(title).dy));
  });

  testWidgets("a blurred season cover's R18 mark is in the tile's label", (tester) async {
    await show(tester, initialData: _data(_wall()));
    final handle = tester.ensureSemantics();
    // 5002, the season for adults.
    expect(
      tester.getSemantics(find.byKey(const ValueKey('bgmindex-season-5002'))).label,
      contains(tr.bgmIndex.wall.r18Badge),
    );
    expect(
      tester.getSemantics(find.byKey(const ValueKey('bgmindex-season-5001'))).label,
      isNot(contains(tr.bgmIndex.wall.r18Badge)),
    );
    handle.dispose();
  });
}
