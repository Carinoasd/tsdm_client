/// The rows of the music editor's lists (`mod.js` `L.row`, `chip`):
///
/// - A row says the thread's title (entities decoded; it opens the thread), its id, board (when the member edits
///   several), author and date, what the plugin read from the title ("解析：title · artist"), and how many candidates
///   the plugin keeps.
/// - The releases a thread is linked to are chips (name, "artist · year"); a chip opens the editor's page of that
///   release, for the board shown, with the editor's own route extra. Without links, the best candidate with its
///   score; it opens the plugin's link for a look, when there is one.
/// - The doubt tab shows the plugin's reasons; the excluded tab tells a thread the plugin skipped from one an editor
///   excluded, and offers "match again" for the first and "restore" for the second.
/// - The actions of a row by tab.
library;

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tsdm_client/features/bgmmusic/view/bgmmusic_release_edit_page.dart';
import 'package:tsdm_client/features/bgmmusic/widgets/music_edit_row.dart';
import 'package:tsdm_client/i18n/strings.g.dart';
import 'package:tsdm_client/routes/screen_paths.dart';
import 'package:tsdm_client/shared/models/data_saver_mode.dart';
import 'package:tsdm_client/utils/chinese_display/chinese_converter.dart';
import 'package:tsdm_client/utils/chinese_display/chinese_display.dart';

import 'fixtures/bgmmusic_e_edit.dart';
import 'fixtures/bgmmusic_mod_editor.dart';

Finder _in(String key, Finder what) => find.descendant(of: musicEditKey(key), matching: what);

void main() {
  musicEditSetUp();

  group('the unmatched tab', () {
    testWidgets('everything a row says', (tester) async {
      final edit = MusicEditForum();
      await pumpMusicEdit(tester, edit);
      final tr = musicTr.bgmMusic.edit;

      // The title as the forum shows it, not as it stores it.
      expect(_in('row-2002', find.text('[示例] Alice - Sample Single & B-side <FLAC>')), findsOneWidget);
      // Id, board (two boards are edited), author, date.
      expect(_in('row-2002', find.text('#2002 · 原声 & 同人 · Alice · 2026-12-1')), findsOneWidget);
      expect(_in('row-2002', find.text('解析：Sample Single · Alice')), findsOneWidget);
      expect(tr.parsed(text: 'a'), '解析：a');
      // No release yet: the best candidate, fainter, with its score, and the number of candidates.
      expect(_in('row-2002', find.text(tr.bestCandidate)), findsOneWidget);
      final best = _in('row-2002', musicEditKey('best-2002'));
      expect(best, findsOneWidget);
      expect(tester.widget<BgmMusicEditReleaseChip>(best).ghost, isTrue);
      expect(find.descendant(of: best, matching: find.text('示例单曲')), findsOneWidget);
      expect(find.descendant(of: best, matching: find.text('Alice · 2024')), findsOneWidget);
      expect(
        find.descendant(
          of: best,
          matching: find.text(tr.score(score: '0.41')),
        ),
        findsOneWidget,
      );
      expect(_in('row-2002', find.text(tr.candidates(n: 3))), findsOneWidget);

      // Nothing read from the title, no candidate: neither line.
      expect(_in('row-2001', find.text('没有解析出名称的帖子')), findsOneWidget);
      expect(_in('row-2001', find.text('#2001 · 音乐区 · Bob · 2026-12-1')), findsOneWidget);
      expect(musicEditKey('parsed-2001'), findsNothing);
      expect(musicEditKey('best-2001'), findsNothing);
      expect(musicEditKey('ncand-2001'), findsNothing);
      expect(_in('row-2001', find.text(tr.bestCandidate)), findsNothing);

      // The actions of the tab.
      for (final tid in [2002, 2001]) {
        expect(musicEditKey('assign-$tid'), findsOneWidget);
        expect(musicEditKey('exclude-$tid'), findsOneWidget);
        expect(musicEditKey('confirm-$tid'), findsNothing);
        expect(musicEditKey('requeue-$tid'), findsNothing);
        expect(musicEditKey('rematch-$tid'), findsNothing);
        expect(musicEditKey('kind-$tid'), findsNothing);
      }
      expect(_in('assign-2002', find.text(tr.assignRow)), findsOneWidget);
      expect(_in('exclude-2002', find.text(musicTr.bgmMusic.actions.exclude)), findsOneWidget);
    });

    testWidgets('the title opens the thread; the best candidate the link for a look', (tester) async {
      final app = await pumpMusicEdit(tester, MusicEditForum());
      await tester.tap(musicEditKey('title-2002'));
      await tester.pumpAndSettle();
      expect(app.opened, ['${ScreenPaths.threadV1}?tid=2002']);
      await app.back(tester);

      // The candidate may not be in the index: no page of the editor is opened for it.
      final chip = tester.widget<BgmMusicEditReleaseChip>(musicEditKey('best-2002'));
      expect(chip.onOpen, isNotNull);
      expect(chip.openLabel, musicTr.bgmMusic.edit.openCandidate(name: '示例单曲'));
      expect(app.opened, hasLength(1));
    });

    testWidgets('a candidate without a link opens nothing; one part read from the title', (tester) async {
      final edit = MusicEditForum(
        answer: (op, body) => musicList([
          musicRow(
            2101,
            artist: 'Bob',
            best: musicItem(7001, link: 'javascript:alert(1)', score: 0.3),
            candidates: 1,
          ),
          musicRow(2102, title: 'Only Title'),
        ]),
      );
      await pumpMusicEdit(tester, edit);
      expect(tester.widget<BgmMusicEditReleaseChip>(musicEditKey('best-2101')).onOpen, isNull);
      expect(find.text('解析：Bob'), findsOneWidget);
      expect(find.text('解析：Only Title'), findsOneWidget);
      expect(find.text(musicTr.bgmMusic.edit.candidates(n: 1)), findsOneWidget);
      expect(find.text(musicTr.bgmMusic.edit.score(score: '0.30')), findsOneWidget);
    });
  });

  group('the doubt tab', () {
    testWidgets("the plugin's reasons, the releases linked, confirm", (tester) async {
      final edit = MusicEditForum();
      await pumpMusicEdit(tester, edit, tab: 'doubt');
      final tr = musicTr.bgmMusic.edit;
      expect(_in('row-2003', find.text('分数接近门槛')), findsOneWidget);
      expect(_in('row-2003', find.text('关联了 3 个发行')), findsOneWidget);
      expect(_in('row-2003', find.text('解析：Sample Album · Alice')), findsOneWidget);

      // The releases it is linked to, not the best candidate.
      expect(musicEditKey('best-2003'), findsNothing);
      expect(_in('row-2003', find.text(tr.bestCandidate)), findsNothing);
      expect(_in('chip-2003-7002', find.text('示例专辑')), findsOneWidget);
      expect(_in('chip-2003-7002', find.text('Alice、Bob · 2023')), findsOneWidget);
      expect(_in('chip-2003-7001', find.text('示例单曲')), findsOneWidget);
      // No Chinese name: the original.
      expect(_in('chip-2003-3000000001', find.text('Sample Import')), findsOneWidget);
      expect(_in('chip-2003-3000000001', find.text('Carol · 2022')), findsOneWidget);
      // A link is not a candidate: no score, not faint.
      expect(tester.widget<BgmMusicEditReleaseChip>(musicEditKey('chip-2003-7002')).ghost, isFalse);
      expect(_in('row-2003', find.textContaining('0.62')), findsNothing);
      expect(_in('row-2003', find.text(tr.candidates(n: 4))), findsOneWidget);
      // The number is the thread's: on the line of what was read from the title, above the chips, not after the last
      // release as if it were that release's.
      final ncand = tester.getRect(musicEditKey('ncand-2003'));
      final parsed = tester.getRect(musicEditKey('parsed-2003'));
      expect(ncand.center.dy, moreOrLessEquals(parsed.center.dy, epsilon: 1));
      for (final sid in [7002, 7001, 3000000001]) {
        expect(ncand.bottom, lessThanOrEqualTo(tester.getRect(musicEditKey('chip-2003-$sid')).top));
      }

      expect(musicEditKey('assign-2003'), findsOneWidget);
      expect(_in('confirm-2003', find.text(tr.confirmRow)), findsOneWidget);
      expect(musicEditKey('exclude-2003'), findsOneWidget);
    });

    testWidgets("a chip opens the editor's page of its release, with the editor's own extra", (tester) async {
      const origin = 'the wall that opened the editor';
      final app = await pumpMusicEdit(tester, MusicEditForum(), tab: 'doubt', fromWall: origin);
      await tester.tap(musicEditKey('chip-2003-3000000001'));
      await tester.pumpAndSettle();
      // An id of ten digits, whole.
      expect(app.opened, ['/bgmMusicReleaseEdit/3000000001']);
      expect(app.extras.single, origin);
      await app.back(tester);

      // A board shown: the release's page is opened for it.
      await tester.tap(musicEditKey('forum'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('音乐区').last);
      await tester.pumpAndSettle();
      await tester.tap(musicEditKey('chip-2003-7002'));
      await tester.pumpAndSettle();
      expect(app.opened.last, '/bgmMusicReleaseEdit/7002?fid=21');
      expect(
        tester
            .widget<BgmMusicEditReleaseChip>(
              find.byKey(const ValueKey('bgmmusic-edit-chip-2003-7002'), skipOffstage: false),
            )
            .openLabel,
        musicTr.bgmMusic.edit.openRelease(name: '示例专辑'),
      );
    });

    testWidgets('a save on the real release page: the tab is read again once it shows again', (tester) async {
      final edit = MusicEditForum(
        answer: (op, body) => switch (op) {
          'subject' => (status: 200, data: bgmMusicSample('mod_subject.json')),
          'override' => (status: 200, data: bgmMusicSample('mod_override.json')),
          _ => MusicEditForum.defaultAnswer(op, body),
        },
      );
      int doubtReads() => edit.bodiesOf('list').where((b) => b['tab'] == 'doubt').length;
      await pumpMusicEdit(
        tester,
        edit,
        tab: 'doubt',
        pages: {
          ScreenPaths.bgmMusicReleaseEdit: (state) =>
              BgmMusicReleaseEditPage.fromRoute(state, repository: edit.current, dataSaver: DataSaverMode.always),
        },
      );
      expect(doubtReads(), 1);
      await tester.tap(musicEditKey('chip-2003-7001'));
      await tester.pumpAndSettle();
      expect(find.byType(BgmMusicReleaseEditPage), findsOneWidget);
      await tester.enterText(find.byKey(const ValueKey('bgmmusic-release-edit-field-name')), 'Another');
      await tester.pump();
      await tester.tap(find.byKey(const ValueKey('bgmmusic-release-edit-save')));
      await tester.pumpAndSettle();
      expect(edit.bodiesOf('override'), hasLength(1));
      expect(doubtReads(), 1, reason: 'not while the release page is on top');
      // The system's Back, as the member leaves (the page closes with `true`, which the list does not need).
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(find.byType(BgmMusicReleaseEditPage), findsNothing);
      expect(doubtReads(), 2);
    });

    testWidgets('a linked item without an id is no link', (tester) async {
      final edit = MusicEditForum(
        answer: (op, body) => musicList([
          musicRow(
            2101,
            status: 1,
            links: [
              musicItem(0, url: 'https://example.com/x', link: 'https://example.com/x'),
              musicItem(7001),
            ],
          ),
        ]),
      );
      final app = await pumpMusicEdit(tester, edit, tab: 'matched');
      expect(tester.widget<BgmMusicEditReleaseChip>(musicEditKey('chip-2101-0')).onOpen, isNull);
      await tester.tap(musicEditKey('chip-2101-0'), warnIfMissed: false);
      await tester.pumpAndSettle();
      expect(app.opened, isEmpty);
      expect(tester.widget<BgmMusicEditReleaseChip>(musicEditKey('chip-2101-7001')).onOpen, isNotNull);
    });
  });

  group('the matched and queued tabs', () {
    testWidgets('matched: the releases, hand-typed and imported ones too; assign and exclude', (tester) async {
      await pumpMusicEdit(tester, MusicEditForum(), tab: 'matched');
      expect(_in('chip-2007-3000000002', find.text('示例同人专辑')), findsOneWidget);
      expect(_in('chip-2007-3000000002', find.text('Bob · 2009')), findsOneWidget);
      // A hand-typed release without a page outside still has its page in the editor.
      expect(tester.widget<BgmMusicEditReleaseChip>(musicEditKey('chip-2007-3000000002')).onOpen, isNotNull);
      // Linked: the best candidate the plugin still keeps is not shown.
      expect(musicEditKey('best-2006'), findsNothing);
      expect(find.text('#7009'), findsNothing);
      expect(musicEditKey('chip-2006-3000000001'), findsOneWidget);
      for (final tid in [2007, 2006, 2003]) {
        expect(musicEditKey('assign-$tid'), findsOneWidget);
        expect(musicEditKey('exclude-$tid'), findsOneWidget);
        expect(musicEditKey('confirm-$tid'), findsNothing);
        expect(musicEditKey('kind-$tid'), findsNothing);
      }
      // The reasons are of the doubt tab only (the plugin sends none here).
      expect(find.text('分数接近门槛'), findsNothing);
    });

    testWidgets('queued: assign and exclude', (tester) async {
      await pumpMusicEdit(tester, MusicEditForum(), tab: 'pending');
      expect(_in('row-2004', find.text('解析：Sample Queue · Carol')), findsOneWidget);
      expect(musicEditKey('assign-2004'), findsOneWidget);
      expect(musicEditKey('exclude-2004'), findsOneWidget);
      expect(musicEditKey('requeue-2004'), findsNothing);
    });
  });

  group('the excluded tab', () {
    testWidgets('skipped by the plugin: match again; excluded by an editor: restore', (tester) async {
      await pumpMusicEdit(tester, MusicEditForum(), tab: 'excluded');
      final tr = musicTr.bgmMusic.edit;
      expect((tr.skipped, tr.excludedByEditor, tr.rematchRow, tr.restoreRow), ('自动跳过', '人工排除', '重新匹配', '恢复'));

      // Status 4.
      expect(_in('kind-2009', find.text(tr.skipped)), findsOneWidget);
      expect(_in('rematch-2009', find.text(tr.rematchRow)), findsOneWidget);
      expect(musicEditKey('requeue-2009'), findsNothing);
      // Status 5.
      expect(_in('kind-2008', find.text(tr.excludedByEditor)), findsOneWidget);
      expect(_in('requeue-2008', find.text(tr.restoreRow)), findsOneWidget);
      expect(musicEditKey('rematch-2008'), findsNothing);
      expect(_in('row-2008', find.text(tr.candidates(n: 2))), findsOneWidget);

      for (final tid in [2009, 2008]) {
        expect(musicEditKey('assign-$tid'), findsOneWidget);
        expect(musicEditKey('exclude-$tid'), findsNothing);
      }
    });
  });

  group('names and scripts', () {
    testWidgets('an English reader gets the original name of a release', (tester) async {
      await pumpMusicEdit(tester, MusicEditForum(), tab: 'doubt', locale: AppLocale.en);
      expect(_in('chip-2003-7002', find.text('Sample Album')), findsOneWidget);
      expect(_in('chip-2003-7002', find.text('示例专辑')), findsNothing);
      expect(_in('row-2003', find.text('Parsed: Sample Album · Alice')), findsOneWidget);
      // The plugin's own sentences are shown as they are.
      expect(_in('row-2003', find.text('分数接近门槛')), findsOneWidget);
    });

    testWidgets('the Traditional script: forum text converted, an original name left alone', (tester) async {
      // A dictionary of the test: 数 and 门 to Traditional, and 紅 too, which a Japanese name must not go through.
      ChineseDisplay.instance.useConverters(s2t: ChineseConverter.parse('数\t數\n门\t門\n红\t紅\n莲\t蓮\n华\t華\n'));
      addTearDown(ChineseDisplay.instance.useConverters);
      final edit = MusicEditForum(
        answer: (op, body) => musicList([
          musicRow(
            2101,
            status: 1,
            subject: '[示例] 分数 红莲华',
            doubts: ['分数接近门槛'],
            links: [
              musicItem(7001, name: '红莲华（原名）', cn: ''),
              musicItem(7002, name: 'Gurenge', cn: '红莲华'),
            ],
          ),
        ]),
      );
      await pumpMusicEdit(tester, edit, tab: 'doubt', chineseDisplay: ChineseDisplayMode.traditional);
      // The plugin's sentence and the thread's title follow the member's script.
      expect(find.text('分數接近門槛'), findsOneWidget);
      expect(find.text('[示例] 分數 紅蓮華'), findsOneWidget);
      // An original name is never converted (its characters are not Chinese text); the Chinese name is.
      expect(_in('chip-2101-7001', find.text('红莲华（原名）')), findsOneWidget);
      expect(_in('chip-2101-7002', find.text('紅蓮華')), findsOneWidget);
    });
  });
}
