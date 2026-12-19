/// The release page of the music index fits its window:
///
/// - Nothing overflows on a small phone (360 px wide) with large text (scale 1.3) in the three languages, with long
///   names everywhere, for a member and for an editor in the manage mode, in every state of the details.
/// - The cover sits beside the name where the name keeps room, above it on a small phone with large text.
/// - A wide window shows the credits and the tracks side by side.
/// - A release with nothing but a name shows without any of the optional parts.
library;

import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:talker_flutter/talker_flutter.dart';
import 'package:tsdm_client/features/bgmmusic/utils/music_choices_store.dart';
import 'package:tsdm_client/i18n/strings.g.dart';
import 'package:tsdm_client/instance.dart';

import 'fixtures/bgmmusic_pages.dart';
import 'fixtures/bgmmusic_r_release.dart';

Finder _key(String key) => find.byKey(ValueKey(key));

const _long = 'とても長い名前のサンプルシングル 〜Extraordinarily Long Subtitle of the Sample Single〜 (Complete Edition)';

/// The editor's wall with long names everywhere release 7001 shows them.
Map<String, dynamic> _longWall() {
  final wall = musicEditorWall();
  musicReleaseIn(wall, 7001)
    ..['ja'] = _long
    ..['cn'] = '名字非常非常长的示例单曲～副标题也同样非常非常长的完全版～（初回限定盘）'
    ..['tg'] = ['OP', 'ED', 'Insert', 'Character', 'Image', 'Drama', 'Album', 'Single']
    ..['ar'] = [9001, 9002, 3000000002]
    ..['w'] = [
      [5001, '片头曲'],
      [5002, '片尾曲'],
      [5003, '插入歌'],
    ];
  final artists = wall['artists'] as Map<String, dynamic>;
  (artists['9001'] as Map<String, dynamic>)['name'] = 'とても長い名前のサンプル歌手 feat. Another Extraordinarily Long Artist Name';
  final works = wall['works'] as Map<String, dynamic>;
  (works['5001'] as Map<String, dynamic>)
    ..['cn'] = '名字非常非常长的示例作品 第二季 后篇 ～完结篇～'
    ..['tw'] = '名字非常非常長的示例作品 第二季 後篇 ～完結篇～'
    ..['en'] = 'The Sample Work With an Extraordinarily Long Title: Season Two, Part Two';
  return wall;
}

/// Details with long values in every part.
Map<String, dynamic> _longDetail() {
  final detail = jsonDecode(musicSample('release.json')) as Map<String, dynamic>;
  (detail['credits'] as Map<String, dynamic>)['作曲'] = [
    for (var i = 0; i < 6; i++) {'id': i.isEven ? 9001 : 9900 + i, 'name': 'とても長い名前のサンプル作曲家 No.$i', 'cn': ''},
  ];
  (detail['info'] as Map<String, dynamic>)
    ..['厂牌'] = ['名字非常非常长的示例唱片公司', 'Extraordinarily Long Sample Records Label Name', 'ANOTHERLONGLABELWITHOUTANYBREAK']
    ..['版本特性'] = ['CD, Album, Limited Edition, Blu-ray, Photobook, Poster, Sticker, Serial Code'];
  detail['tracks'] = [
    [1, 1, 'サンプルシングル', '示例单曲', '4:05'],
    [1, 2, _long, '名字非常非常长的曲目中文名～副标题也同样非常非常长～', '12:34:56'],
    [2, 1, '', '', ''],
    for (var i = 2; i < 30; i++) [2, i, 'Track $i', '', '3:0${i % 10}'],
  ];
  detail['summary'] = [for (var i = 0; i < 12; i++) '这是一段很长的简介，用来确认文字在窄屏幕上会换行而不是溢出。'].join('\n');
  return detail;
}

void main() {
  setUpAll(() async {
    talker = TalkerFlutter.init(settings: TalkerSettings(enabled: false));
    await musicLoadLocales();
  });
  setUp(musicReleaseSetUp);
  tearDown(musicReleaseTearDown);

  /// Scroll the page to its end a screen at a time; an overflow anywhere fails.
  Future<void> scrollThrough(WidgetTester tester) async {
    final position = tester.state<ScrollableState>(find.byType(Scrollable).first).position;
    var steps = 0;
    while (true) {
      expect(tester.takeException(), isNull, reason: 'at ${position.pixels}');
      if (position.pixels >= position.maxScrollExtent) break;
      position.jumpTo((position.pixels + 400).clamp(0, position.maxScrollExtent));
      await tester.pump();
      steps++;
    }
    expect(steps, greaterThan(2), reason: 'the page is longer than the screen');
  }

  void largeText(WidgetTester tester, [double scale = 1.3]) {
    tester.platformDispatcher.textScaleFactorTestValue = scale;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
  }

  group('a small phone with large text', () {
    for (final locale in AppLocale.values) {
      testWidgets('long names everywhere, an editor in the manage mode: no overflow (${locale.name})', (
        tester,
      ) async {
        largeText(tester);
        BgmMusicMemory.manage = true;
        final forum = MusicFakeForum(wall: _longWall, release: (_) => musicAnswer(_longDetail()));
        await musicShowRelease(tester, forum, locale: locale, size: const Size(360, 800));
        expect(_key('bgmmusic-release-fix'), findsOneWidget);
        expect(_key('bgmmusic-release-artist-9001'), findsOneWidget);
        // The cover above the name, the name as wide as the page.
        expect(
          tester.getBottomLeft(_key('bgmmusic-release-cover')).dy,
          lessThanOrEqualTo(tester.getTopLeft(_key('bgmmusic-release-name')).dy),
        );
        expect(tester.getSize(_key('bgmmusic-release-name')).width, 360 - 32);
        // A chip never runs past the page.
        expect(tester.getSize(_key('bgmmusic-release-artist-9001')).width, lessThanOrEqualTo(360 - 32));
        expect(tester.getSize(_key('bgmmusic-release-work-5001')).width, lessThanOrEqualTo(360 - 32));
        await scrollThrough(tester);
      });

      testWidgets('the details failing, then missing: no overflow (${locale.name})', (tester) async {
        largeText(tester);
        final forum = MusicFakeForum(wall: _longWall, release: (_) => null);
        await musicShowRelease(tester, forum, locale: locale, size: const Size(360, 800));
        expect(_key('bgmmusic-release-retry'), findsNothing, reason: 'further down, built when scrolled to');
        await scrollThrough(tester);
        await tester.pumpWidget(const SizedBox());
        musicReleaseSetUp();
        await musicShowRelease(tester, forum, sid: 4242, locale: locale, size: const Size(360, 800));
        expect(_key('bgmmusic-release-missing'), findsOneWidget);
        expect(tester.takeException(), isNull);
      });
    }

    testWidgets('still larger text on a narrower phone', (tester) async {
      largeText(tester, 2);
      BgmMusicMemory.manage = true;
      final forum = MusicFakeForum(wall: _longWall, release: (_) => musicAnswer(_longDetail()));
      await musicShowRelease(tester, forum, locale: AppLocale.en, size: const Size(320, 800));
      await scrollThrough(tester);
    });
  });

  group('a phone with text of the usual size', () {
    testWidgets('the cover beside the name; the chips under both, as wide as the page allows', (tester) async {
      await musicShowRelease(tester, MusicFakeForum(wall: musicMemberWall), size: const Size(400, 800));
      final cover = tester.getRect(_key('bgmmusic-release-cover'));
      final name = tester.getRect(_key('bgmmusic-release-name'));
      expect(cover.width, 120);
      expect(cover.height, 120, reason: 'square');
      expect(name.left, greaterThan(cover.right));
      expect(name.top, lessThan(cover.bottom));
      final chips = tester.getRect(_key('bgmmusic-release-artists'));
      expect(chips.top, greaterThanOrEqualTo(cover.bottom));
      expect(chips.left, cover.left);
      expect(tester.takeException(), isNull);
      await scrollThrough(tester);
    });

    testWidgets('long names: no overflow', (tester) async {
      BgmMusicMemory.manage = true;
      final forum = MusicFakeForum(wall: _longWall, release: (_) => musicAnswer(_longDetail()));
      await musicShowRelease(tester, forum, locale: AppLocale.en, size: const Size(400, 800));
      await scrollThrough(tester);
    });

    testWidgets('a link is tall enough to tap: a credited artist, a track with its single, a store', (
      tester,
    ) async {
      await musicShowRelease(tester, MusicFakeForum(wall: musicMemberWall), sid: 7002, size: const Size(400, 5000));
      final credit = tester.getRect(_key('bgmmusic-release-credit-1-9002'));
      expect(credit.height, greaterThanOrEqualTo(44));
      // Its title on the line of the name.
      final title = tester.getRect(find.descendant(of: _key('bgmmusic-release-info-1'), matching: find.text('作曲')));
      final name = tester.getRect(
        find.descendant(of: _key('bgmmusic-release-credit-1-9002'), matching: find.text('Sample Composer')),
      );
      expect(title.top, name.top);
      final linked = find.descendant(of: _key('bgmmusic-release-track-0'), matching: find.byType(InkWell));
      expect(tester.getSize(linked).height, greaterThanOrEqualTo(44));
      expect(tester.getSize(linked).width, 400);
      expect(tester.getSize(_key('bgmmusic-release-store-mora')).height, greaterThanOrEqualTo(48));
      expect(tester.getSize(_key('bgmmusic-release-artist-9001')).height, greaterThanOrEqualTo(48));
    });
  });

  group('a wide window', () {
    testWidgets('a larger cover with the chips beside it; the credits and the tracks side by side', (tester) async {
      await musicShowRelease(tester, MusicFakeForum(wall: musicMemberWall), sid: 7002, size: const Size(1200, 3000));
      final cover = tester.getRect(_key('bgmmusic-release-cover'));
      expect(cover.width, 200);
      final chips = tester.getRect(_key('bgmmusic-release-artists'));
      expect(chips.left, greaterThan(cover.right));
      final credits = tester.getRect(find.text('制作人员'));
      final tracks = tester.getRect(find.text('曲目（4）'));
      expect(tracks.top, credits.top);
      expect(tracks.left, greaterThan(600));
      expect(tester.getRect(_key('bgmmusic-release-track-0')).left, 600);
      // What follows takes the whole width again, under both columns.
      final stores = tester.getRect(find.text('购买 / 资料'));
      expect(stores.left, credits.left);
      expect(stores.top, greaterThan(tester.getRect(_key('bgmmusic-release-info-10')).bottom));
      expect(tester.takeException(), isNull);
    });

    testWidgets('side by side, a box of hundreds of tracks is still built as it scrolls into view', (tester) async {
      final detail = jsonDecode(musicSample('release.json')) as Map<String, dynamic>
        ..['tracks'] = [
          for (var i = 1; i <= 600; i++) [1, i, 'Track $i', '', '3:00'],
        ];
      final forum = MusicFakeForum(wall: musicMemberWall, release: (_) => musicAnswer(detail));
      await musicShowRelease(tester, forum, sid: 7002, size: const Size(1200, 800));
      expect(find.text('曲目（600）', skipOffstage: false), findsOneWidget);
      final built = find.byWidgetPredicate(
        (w) => w.key is ValueKey<String> && (w.key! as ValueKey<String>).value.startsWith('bgmmusic-release-track-'),
        skipOffstage: false,
      );
      expect(built.evaluate().length, lessThan(100));
      await scrollThrough(tester);
      // Back up from the end to the last track: built when it comes into view.
      await tester.scrollUntilVisible(
        _key('bgmmusic-release-track-599'),
        -300,
        scrollable: find.byType(Scrollable).first,
      );
      expect(tester.getRect(_key('bgmmusic-release-track-599')).left, 600);
    });

    testWidgets('only credits, or only tracks: one column', (tester) async {
      final detail = jsonDecode(musicSample('release.json')) as Map<String, dynamic>
        ..['credits'] = <String, dynamic>{}
        ..['info'] = <String, dynamic>{}
        ..['stores'] = <String, dynamic>{};
      final forum = MusicFakeForum(wall: musicMemberWall, release: (_) => musicAnswer(detail));
      await musicShowRelease(tester, forum, sid: 7002, size: const Size(1200, 3000));
      expect(find.text('制作人员'), findsNothing);
      expect(tester.getRect(_key('bgmmusic-release-track-0')).left, 0);
      expect(tester.takeException(), isNull);
    });

    testWidgets('long names: no overflow', (tester) async {
      BgmMusicMemory.manage = true;
      final forum = MusicFakeForum(wall: _longWall, release: (_) => musicAnswer(_longDetail()));
      await musicShowRelease(tester, forum, size: const Size(1200, 800));
      await scrollThrough(tester);
    });
  });

  group('a release with nothing but a name', () {
    for (final size in [const Size(360, 800), const Size(1200, 800)]) {
      testWidgets('shows its name and its threads, none of the optional parts (${size.width.toInt()})', (
        tester,
      ) async {
        final wall = musicMemberWall();
        (wall['releases'] as Map<String, dynamic>)['7100'] = {'id': 7100, 'ja': 'Only a name'};
        ((wall['threads'] as List).first as Map<String, dynamic>)['sids'] = [7100];
        final forum = MusicFakeForum(wall: () => wall, release: (_) => musicAnswer({'id': 7100}));
        await musicShowRelease(tester, forum, sid: 7100, size: size);
        expect(tester.takeException(), isNull);
        expect(musicTextOf(tester, 'bgmmusic-release-name'), 'Only a name');
        expect(_key('bgmmusic-release-tags'), findsNothing);
        expect(_key('bgmmusic-release-artists'), findsNothing);
        expect(_key('bgmmusic-release-works'), findsNothing);
        for (final title in ['版本', '同名发行', '收录于', '制作人员', '简介']) {
          expect(find.text(title), findsNothing, reason: title);
        }
        expect(_key('bgmmusic-release-tracks-title'), findsNothing);
        expect(_key('bgmmusic-release-offers'), findsNothing);
        // A release without a source given is Bangumi's, as the plugin's page takes it.
        expect(_key('bgmmusic-release-link'), findsOneWidget);
        expect(find.text('相关帖子（1）'), findsOneWidget);
        expect(_key('bgmmusic-thread-1001'), findsOneWidget);
      });
    }
  });
}
