/// What the pages of the music index share to show names and threads:
///
/// - The names: a Chinese name is shown in the member's script, an original (Japanese) name never goes through the
///   Simplified/Traditional conversion, which would rewrite its kanji; an artist keeps their own name; the labels of
///   roles, kinds, families, media, editions.
/// - The tag of a release's card and its editions in a few words.
/// - A thread's row: what it is (a video, a concert, Hi-Res, its thread type, audio), the board when the index covers
///   several, the edition it probably is, formats, author, date, counts, price and read permission; a thread read
///   before is dimmed; the edit button only where asked.
/// - The thread list: newest first by posting date, built as it scrolls.
/// - The strip of releases and the cover's marks; a long text folded with more / less.
library;

import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:talker_flutter/talker_flutter.dart';
import 'package:tsdm_client/features/bgmmusic/models/bgmmusic.dart';
import 'package:tsdm_client/features/bgmmusic/utils/music_logic.dart';
import 'package:tsdm_client/features/bgmmusic/widgets/music_labels.dart';
import 'package:tsdm_client/features/bgmmusic/widgets/music_tiles.dart';
import 'package:tsdm_client/features/reading_progress/cubit/reading_progress_cubit.dart';
import 'package:tsdm_client/features/reading_progress/models/reading_progress.dart';
import 'package:tsdm_client/features/reading_progress/repository/reading_progress_store.dart';
import 'package:tsdm_client/i18n/strings.g.dart';
import 'package:tsdm_client/instance.dart';
import 'package:tsdm_client/shared/models/data_saver_mode.dart';
import 'package:tsdm_client/utils/chinese_display/chinese_converter.dart';
import 'package:tsdm_client/utils/chinese_display/chinese_display.dart';

import 'fixtures/bgmmusic_pages.dart';

/// The dictionaries the app ships.
ChineseConverter _t2s() => ChineseConverter.parse(File(chineseDisplayT2sAsset).readAsStringSync());
ChineseConverter _s2t() => ChineseConverter.parse(File(chineseDisplayS2tAsset).readAsStringSync());

/// The sample wall prepared.
BgmMusicIndex _index([Map<String, dynamic>? wall]) => BgmMusicIndex(BgmMusicWall.fromJson(wall ?? musicMemberWall())!);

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

void main() {
  setUpAll(() async {
    talker = TalkerFlutter.init(settings: TalkerSettings(enabled: false));
    await musicLoadLocales();
  });
  tearDown(ChineseDisplay.instance.useConverters);

  /// [build] under the app's language [locale] and script setting [mode].
  Future<void> pump(
    WidgetTester tester,
    Widget Function(BuildContext context) build, {
    AppLocale locale = AppLocale.zhCn,
    ChineseDisplayMode mode = ChineseDisplayMode.off,
    Set<int> read = const {},
    Size size = const Size(400, 800),
  }) async {
    LocaleSettings.setLocaleSync(locale);
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final progress = ReadingProgressCubit(store: _Records(read), uid: 1000);
    addTearDown(progress.close);
    await tester.pumpWidget(
      BlocProvider<ReadingProgressCubit>.value(
        value: progress,
        child: TranslationProvider(
          child: ChineseDisplayHost(
            mode: mode,
            child: MaterialApp(
              home: Scaffold(body: Builder(builder: build)),
            ),
          ),
        ),
      ),
    );
    await tester.pump();
  }

  /// What [read] gives under [locale] and [mode].
  Future<T> under<T>(
    WidgetTester tester,
    T Function(BuildContext context) read, {
    AppLocale locale = AppLocale.zhCn,
    ChineseDisplayMode mode = ChineseDisplayMode.off,
  }) async {
    late T value;
    await pump(
      tester,
      (context) {
        value = read(context);
        return const SizedBox();
      },
      locale: locale,
      mode: mode,
    );
    return value;
  }

  group('the names', () {
    const kanji = BgmMusicRelease(id: 1, ja: '紅蓮華');
    const both = BgmMusicRelease(id: 2, ja: '紅蓮華', cn: '红莲华');

    testWidgets('an original name is never run through the script conversion; a Chinese name is', (tester) async {
      ChineseDisplay.instance.useConverters(t2s: _t2s(), s2t: _s2t());
      // A Japanese title written in kanji only: the Simplified setting must leave it alone.
      expect(
        await under(tester, (c) => bgmMusicReleaseTitle(c, kanji), mode: ChineseDisplayMode.simplified),
        '紅蓮華',
      );
      // The Chinese name is shown in the member's script.
      expect(
        await under(tester, (c) => bgmMusicReleaseTitle(c, both), mode: ChineseDisplayMode.traditional),
        '紅蓮華',
        reason: 'the Simplified Chinese name, shown in Traditional',
      );
      expect(await under(tester, (c) => bgmMusicReleaseTitle(c, both)), '红莲华');
      // Under it, the original as it is, also in Simplified.
      expect(
        await under(tester, (c) => bgmMusicReleaseAltTitles(c, both), mode: ChineseDisplayMode.simplified),
        ['紅蓮華'],
      );
      // English: the original; the Chinese name beside it, in the member's script.
      expect(await under(tester, (c) => bgmMusicReleaseTitle(c, both), locale: AppLocale.en), '紅蓮華');
      expect(
        await under(
          tester,
          (c) => bgmMusicReleaseAltTitles(c, both),
          locale: AppLocale.en,
          mode: ChineseDisplayMode.traditional,
        ),
        ['紅蓮華'],
        reason: '红莲华 in Traditional',
      );
    });

    testWidgets('a work: the name of the language in the script; the original as it is', (tester) async {
      ChineseDisplay.instance.useConverters(t2s: _t2s(), s2t: _s2t());
      const work = BgmMusicWork(id: 3, ja: '進撃の巨人', cn: '进击的巨人', tw: '進擊的巨人', en: 'Attack on Titan');
      const japaneseOnly = BgmMusicWork(id: 4, ja: '東京喰種');
      expect(await under(tester, (c) => bgmMusicWorkTitle(c, work)), '进击的巨人');
      expect(await under(tester, (c) => bgmMusicWorkTitle(c, work), locale: AppLocale.zhTw), '進擊的巨人');
      expect(await under(tester, (c) => bgmMusicWorkTitle(c, work), locale: AppLocale.en), 'Attack on Titan');
      expect(
        await under(tester, (c) => bgmMusicWorkTitle(c, work), mode: ChineseDisplayMode.traditional),
        '進擊的巨人',
        reason: 'the Simplified name converted',
      );
      expect(
        await under(tester, (c) => bgmMusicWorkTitle(c, japaneseOnly), mode: ChineseDisplayMode.simplified),
        '東京喰種',
        reason: 'the original, untouched',
      );
      expect(
        await under(tester, (c) => bgmMusicWorkAltTitles(c, work), mode: ChineseDisplayMode.simplified),
        ['進撃の巨人'],
      );
    });

    testWidgets('an artist keeps their own name; the Chinese one beside it follows the script', (tester) async {
      ChineseDisplay.instance.useConverters(t2s: _t2s(), s2t: _s2t());
      const artist = BgmMusicArtist(id: 5, name: '澤野弘之', cn: '泽野弘之');
      expect(bgmMusicArtistName(artist), '澤野弘之');
      expect(await under(tester, (c) => bgmMusicArtistAltTitle(c, artist)), '泽野弘之');
      expect(
        await under(tester, (c) => bgmMusicArtistAltTitle(c, artist), mode: ChineseDisplayMode.traditional),
        '澤野弘之',
      );
      expect(await under(tester, (c) => bgmMusicArtistAltTitle(c, artist), locale: AppLocale.en), '');
    });

    testWidgets('the key of a memo follows the language and the script setting', (tester) async {
      ChineseDisplay.instance.useConverters(t2s: _t2s(), s2t: _s2t());
      final a = await under(tester, bgmMusicNamesKey);
      final b = await under(tester, bgmMusicNamesKey, mode: ChineseDisplayMode.traditional);
      final c = await under(tester, bgmMusicNamesKey, locale: AppLocale.en);
      expect({a, b, c}, hasLength(3));
      expect(await under(tester, bgmMusicNamesKey), a);
    });
  });

  group('the labels', () {
    testWidgets('every role, kind, family, media and view has a label in each language', (tester) async {
      for (final locale in AppLocale.values) {
        final labels = await under(
          tester,
          (c) => [
            for (final v in BgmMusicRole.values) bgmMusicRoleLabel(c, v),
            for (final v in BgmMusicFamily.values) bgmMusicFamilyLabel(c, v),
            for (final v in BgmMusicMedia.values) bgmMusicMediaLabel(c, v),
            for (final v in BgmMusicView.values) bgmMusicViewLabel(c, v),
            for (final v in BgmMusicKind.values)
              if (v != BgmMusicKind.none) bgmMusicKindLabel(c, v),
            bgmMusicEditionLabel(c, download: true),
            bgmMusicEditionLabel(c, download: false),
          ],
          locale: locale,
        );
        expect(labels.where((e) => e.isEmpty), isEmpty, reason: '$locale');
      }
      expect(await under(tester, (c) => bgmMusicKindLabel(c, BgmMusicKind.none)), '');
      expect(await under(tester, (c) => bgmMusicRoleLabel(c, BgmMusicRole.op)), '片头曲');
      expect(await under(tester, (c) => bgmMusicFamilyLabel(c, BgmMusicFamily.none)), '原创 / 无出处');
    });

    testWidgets("a release's tag and its editions in a few words", (tester) async {
      final index = _index();
      // 7001: an opening theme, a single; a download of 1 track and a CD of 4.
      expect(await under(tester, (c) => bgmMusicReleaseTag(c, index.entry(7001)!)), '片头曲 · 单曲');
      expect(await under(tester, (c) => bgmMusicEditionsText(c, index.entry(7001)!.release)), '配信 1曲 + CD 4曲');
      expect(
        await under(tester, (c) => bgmMusicEditionsText(c, index.entry(7001)!.release), locale: AppLocale.en),
        'Download 1 tracks + CD 4 tracks',
      );
      // 7004: a concert: the kind is not said beside the role.
      expect(await under(tester, (c) => bgmMusicReleaseTag(c, index.entry(7004)!)), '演出');
      expect(await under(tester, (c) => bgmMusicEditionsText(c, index.entry(7004)!.release)), '');
      // 7003: a soundtrack by role and by kind: said once.
      expect(await under(tester, (c) => bgmMusicReleaseTag(c, index.entry(7003)!)), '原声');
      // No role: the kind alone; neither: nothing.
      expect(await under(tester, (c) => bgmMusicReleaseTag(c, index.entry(3000000001)!)), '单曲');
    });

    testWidgets('the name of a thread type, in the script; none for a type the boards do not have', (tester) async {
      final index = _index();
      expect(await under(tester, (c) => bgmMusicTypeName(c, index, 1)), '无损');
      expect(await under(tester, (c) => bgmMusicTypeName(c, index, 2)), 'MP3 & AAC', reason: 'decoded once');
      expect(await under(tester, (c) => bgmMusicTypeName(c, index, 9)), isNull);
      expect(await under(tester, (c) => bgmMusicTypeName(c, index, 0)), isNull);
    });
  });

  group("a thread's row", () {
    BgmMusicThread thread(int tid) => _index().wall.threads.firstWhere((t) => t.tid == tid);

    testWidgets('what it is: a video, a concert, Hi-Res, its thread type, else audio', (tester) async {
      final index = _index();
      Future<String> badge(int tid) => under(tester, (c) => bgmMusicThreadBadge(c, index, thread(tid)));
      expect(await badge(1003), 'MV');
      expect(await badge(1004), 'Live');
      expect(await badge(1001), 'Hi-Res', reason: 'before its thread type');
      expect(await badge(1002), 'MP3 & AAC', reason: 'the thread type, decoded');
      // An audio thread without a thread type.
      final plain = musicMemberWall();
      ((plain['threads'] as List)[4] as Map)['t'] = 0;
      final other = _index(plain);
      expect(
        await under(tester, (c) => bgmMusicThreadBadge(c, other, other.wall.threads.firstWhere((t) => t.tid == 1005))),
        '音频',
      );
    });

    testWidgets('everything it says', (tester) async {
      final index = _index();
      final t = thread(1002);
      await pump(
        tester,
        (context) => BgmMusicThreadRow(
          thread: t,
          badge: bgmMusicThreadBadge(context, index, t),
          forum: index.wall.info.forums[t.fid] ?? '',
          edition: index.wall.releases[7001]!.editions.first,
          onTap: () {},
        ),
      );
      expect(find.textContaining("示例专辑 [MP3 320K] It's &lt;b&gt;", findRichText: true), findsOneWidget);
      for (final text in ['MP3 & AAC', '音乐分享', '配信版', 'MP3', '320K', 'AAC', 'Bob', '3 回复 · 99 查看', '售价 5']) {
        expect(find.text(text), findsOneWidget, reason: text);
      }
      expect(find.text('阅读权限 20'), findsOneWidget);
      expect(find.byType(IconButton), findsNothing, reason: 'no edit button unless asked');
    });

    testWidgets('nothing it has not: no board, no edition, no price, no author', (tester) async {
      final index = _index();
      final t = thread(1003);
      await pump(
        tester,
        (context) => BgmMusicThreadRow(thread: t, badge: bgmMusicThreadBadge(context, index, t), onTap: () {}),
      );
      expect(find.text('MV'), findsOneWidget);
      expect(find.textContaining('售价'), findsNothing);
      expect(find.textContaining('阅读权限'), findsNothing);
      expect(find.textContaining('版'), findsNothing);
      expect(find.text('0 回复 · 15 查看'), findsOneWidget);
    });

    testWidgets('a tap opens it; the edit button edits it and names the thread', (tester) async {
      final index = _index();
      final t = thread(1005);
      final log = <String>[];
      await pump(
        tester,
        (context) => BgmMusicThreadRow(
          thread: t,
          badge: bgmMusicThreadBadge(context, index, t),
          onTap: () => log.add('open'),
          onEdit: () => log.add('edit'),
        ),
      );
      await tester.tap(find.textContaining('示例原声集', findRichText: true));
      await tester.tap(find.byKey(const ValueKey('bgmmusic-thread-edit-1005')));
      expect(log, ['open', 'edit']);
      expect(find.byTooltip('修改帖子的发行：[示例游戏] 示例原声集 [FLAC]'), findsOneWidget);
    });

    testWidgets('a thread read before is dimmed; another is not', (tester) async {
      final index = _index();
      Color? colorOf(int tid) => tester
          .widget<RichText>(
            find.descendant(
              of: find.byKey(ValueKey('row-$tid')),
              matching: find.byWidgetPredicate((w) => w is RichText && w.text.toPlainText().contains('示例')),
            ),
          )
          .text
          .style
          ?.color;
      await pump(
        tester,
        (context) => Column(
          children: [
            for (final tid in [1005, 1006])
              BgmMusicThreadRow(
                key: ValueKey('row-$tid'),
                thread: thread(tid),
                badge: bgmMusicThreadBadge(context, index, thread(tid)),
                onTap: () {},
              ),
          ],
        ),
        read: {1006},
      );
      final fresh = colorOf(1005);
      final visited = colorOf(1006);
      expect(visited, isNotNull);
      expect(visited!.a, lessThan(fresh?.a ?? 1), reason: 'the title of a thread read before is fainter');
    });
  });

  group('the thread list', () {
    testWidgets('newest first by posting date; the edition only under a release with two', (tester) async {
      final index = _index();
      final opened = <int>[];
      final e = index.entry(7001)!;
      await pump(
        tester,
        (context) => CustomScrollView(
          slivers: [
            BgmMusicThreadsSliver(
              index: index,
              // Handed in another order.
              threads: e.threads.reversed,
              release: e,
              onOpen: (t) => opened.add(t.tid),
              onEdit: (t) => t.fid == 21 ? () {} : null,
            ),
          ],
        ),
        size: const Size(500, 1600),
      );
      final rows = tester.widgetList<BgmMusicThreadRow>(find.byType(BgmMusicThreadRow)).toList();
      final dates = [for (final r in rows) r.thread.dateline];
      expect(dates, [...dates]..sort((a, b) => b.compareTo(a)));
      expect(rows.map((r) => r.thread.tid).toSet(), e.threads.map((t) => t.tid).toSet());
      // 1001 is the Hi-Res download dated 2023-12-20: the download edition; the video is told no edition.
      BgmMusicThreadRow row(int tid) => rows.firstWhere((r) => r.thread.tid == tid);
      expect(row(1001).edition?.download, isTrue);
      expect(row(1003).edition, isNull);
      // Boards 21 and 22: named on each row; the edit button only where the action is given.
      expect(row(1001).forum, '音乐分享');
      expect(row(1003).forum, 'MV & Live');
      expect(row(1001).onEdit, isNotNull);
      expect(row(1003).onEdit, isNull);
      await tester.tap(find.byKey(const ValueKey('bgmmusic-thread-1003')));
      expect(opened, [1003]);
    });

    testWidgets('built as it scrolls: a long list does not build every row', (tester) async {
      final wall = musicMemberWall();
      final threads = wall['threads'] as List;
      final first = Map<String, dynamic>.from(threads.first as Map);
      for (var i = 0; i < 300; i++) {
        threads.add({...first, 'id': 30000 + i, 'd': 1600000000 + i});
      }
      final index = _index(wall);
      await pump(
        tester,
        (context) => CustomScrollView(
          slivers: [BgmMusicThreadsSliver(index: index, threads: index.entry(7001)!.threads, onOpen: (_) {})],
        ),
      );
      expect(tester.widgetList(find.byType(BgmMusicThreadRow)).length, lessThan(40));
    });
  });

  group('covers', () {
    testWidgets('the strip of releases: name, the line under it, the threads; a tap opens', (tester) async {
      final index = _index();
      final opened = <int>[];
      await pump(
        tester,
        (context) => BgmMusicReleaseStrip(
          releases: [index.entry(7001)!, index.entry(7002)!],
          subtitleOf: (e) => bgmMusicYear(e.release.date),
          dataSaver: DataSaverMode.always,
          onOpen: (e) => opened.add(e.id),
        ),
      );
      final tile = find.byKey(const ValueKey('bgmmusic-strip-7001'));
      expect(find.descendant(of: tile, matching: find.text('示例单曲')), findsWidgets);
      expect(find.descendant(of: tile, matching: find.text('2024')), findsOneWidget);
      // The number of its threads, the versions of the same name counted in.
      expect(
        find.descendant(of: tile, matching: find.text('${index.entry(7001)!.threads.length}')),
        findsOneWidget,
      );
      expect(
        tester.getSemantics(tile).label,
        '示例单曲，2024，${index.entry(7001)!.threads.length} 个帖子',
      );
      await tester.tap(find.byKey(const ValueKey('bgmmusic-strip-7002')));
      expect(opened, [7002]);
      // One line of covers whatever the names: the two covers are as tall and start at the same height.
      final covers = tester.widgetList<BgmMusicCover>(find.byType(BgmMusicCover)).toList();
      expect(covers, hasLength(2));
      final rects = [for (final c in find.byType(BgmMusicCover).evaluate()) tester.getRect(find.byWidget(c.widget))];
      expect(rects[0].top, rects[1].top);
      expect(rects[0].size, rects[1].size);
      expect(rects[0].width, rects[0].height, reason: 'a record sleeve is square');
    });

    testWidgets('the shapes: a square sleeve, a round picture, a portrait poster; the number above, the tag below', (
      tester,
    ) async {
      await pump(
        tester,
        (context) => Row(
          children: [
            for (final shape in BgmMusicCoverShape.values)
              SizedBox(
                width: 100,
                child: BgmMusicCover(
                  key: ValueKey(shape),
                  url: '',
                  placeholder: 'name',
                  dataSaver: DataSaverMode.always,
                  shape: shape,
                  badge: 128,
                  tag: 'a rather long tag of a release',
                ),
              ),
          ],
        ),
      );
      Size sizeOf(BgmMusicCoverShape shape) => tester.getSize(find.byKey(ValueKey(shape)));
      expect(sizeOf(BgmMusicCoverShape.square), const Size(100, 100));
      expect(sizeOf(BgmMusicCoverShape.round), const Size(100, 100));
      expect(sizeOf(BgmMusicCoverShape.portrait), const Size(100, 140));
      expect(find.byType(ClipOval), findsOneWidget);
      final square = find.byKey(const ValueKey(BgmMusicCoverShape.square));
      final cover = tester.getRect(square);
      final tag = tester.getRect(find.descendant(of: square, matching: find.text('a rather long tag of a release')));
      final badge = tester.getRect(find.descendant(of: square, matching: find.text('128')));
      // The number in the top corner, the tag along the foot: neither takes room from the other, and a tag too
      // long for the cover is cut inside it.
      expect(badge.bottom, lessThan(tag.top));
      expect(badge.center.dy, lessThan(cover.center.dy));
      expect(badge.right, lessThanOrEqualTo(cover.right));
      expect(tag.center.dy, greaterThan(cover.center.dy));
      expect(tag.left, greaterThanOrEqualTo(cover.left));
      expect(tag.right, lessThanOrEqualTo(cover.right));
      expect(tester.takeException(), isNull);
    });
  });

  group('a long text', () {
    final long = List.filled(40, '示例歌手的第一张专辑，收录了示例单曲。').join();

    testWidgets('folded with a button that shows all of it, and folds it again', (tester) async {
      await pump(tester, (context) => SingleChildScrollView(child: BgmMusicFoldedText(long, maxLines: 3)));
      const text = ValueKey('bgmmusic-folded-text');
      const toggle = ValueKey('bgmmusic-folded-toggle');
      expect(tester.widget<SelectableText>(find.byKey(text)).maxLines, 3);
      final folded = tester.getSize(find.byKey(text)).height;
      expect(find.widgetWithText(TextButton, '展开'), findsOneWidget);
      await tester.tap(find.byKey(toggle));
      await tester.pump();
      expect(tester.widget<SelectableText>(find.byKey(text)).maxLines, isNull);
      expect(tester.getSize(find.byKey(text)).height, greaterThan(folded));
      expect(find.widgetWithText(TextButton, '收起'), findsOneWidget);
      await tester.tap(find.byKey(toggle));
      await tester.pump();
      expect(tester.getSize(find.byKey(text)).height, folded);
    });

    testWidgets('a text that fits has no button', (tester) async {
      await pump(tester, (context) => const BgmMusicFoldedText('short'));
      expect(find.byKey(const ValueKey('bgmmusic-folded-toggle')), findsNothing);
      expect(find.text('short'), findsOneWidget);
    });
  });
}
