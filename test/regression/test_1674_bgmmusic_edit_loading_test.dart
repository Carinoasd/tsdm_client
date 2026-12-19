/// The music editor's main page, loading (`mod.js` `L.load`, `L.drawTabs`, `L.drawPager`):
///
/// - The configuration comes first, then the tab of the route. No configuration (not an editor, not logged in, or a
///   forum that has not finished updating the plugin: the three look the same) is one state with words that fit all
///   three and a retry; nothing is posted then. The same state told by an `op` (`not_upgraded`) has its own words.
/// - A load that failed shows why with a retry; a reload that failed keeps the list with a note.
/// - The tabs show the plugin's counts; the doubt tab counts itself (the total of its own answer).
/// - The board selector lists the configuration's boards (names decoded); the search takes a title or a thread id.
/// - Pages by the total; a page past the end is read again as the last one.
/// - An answer of an older load is dropped.
library;

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tsdm_client/features/bgmmusic/repository/bgmmusic_shared.dart';
import 'package:tsdm_client/features/bgmmusic/widgets/music_edit_scope.dart';
import 'package:tsdm_client/i18n/strings.g.dart';
import 'package:tsdm_client/widgets/failure_view.dart';

import 'fixtures/bgmmusic_e_edit.dart';
import 'fixtures/bgmmusic_mod_editor.dart';

void main() {
  musicEditSetUp();

  group('the configuration', () {
    testWidgets('read first, then the tab of the route', (tester) async {
      final edit = MusicEditForum();
      await pumpMusicEdit(tester, edit, tab: 'pending');
      expect(edit.gets, hasLength(1));
      expect(edit.gets.single, bgmMusicModUrl);
      expect(edit.bodiesOf('list').single, {'tab': 'pending', 'page': '1'});
      expect(musicEditKey('row-2004'), findsOneWidget);
      expect(find.text(musicTr.bgmMusic.edit.title), findsOneWidget);
    });

    testWidgets("the route's tab: the log; any other name is the first tab", (tester) async {
      final edit = MusicEditForum();
      await pumpMusicEdit(tester, edit, tab: 'log');
      expect(edit.ops, ['log']);

      final other = MusicEditForum();
      await pumpMusicEdit(tester, other, tab: 'queued');
      expect(other.bodiesOf('list').single['tab'], 'unmatched');
      expect(BgmMusicEditTab.byName('excluded'), BgmMusicEditTab.excluded);
      expect(BgmMusicEditTab.byName(null), isNull);
    });

    for (final page in ['mod_page_denied.html', 'mod_page_not_upgraded.html']) {
      testWidgets('none ($page): one state for the three causes, a retry, nothing posted', (tester) async {
        final edit = MusicEditForum(page: bgmMusicSample(page));
        await pumpMusicEdit(tester, edit);
        final tr = musicTr.bgmMusic.edit;
        expect(find.text(tr.noEditor), findsOneWidget);
        expect(find.text(tr.noEditorDetail), findsOneWidget);
        // The words fit a member who is no editor, a guest, and a forum still updating the plugin.
        expect(tr.noEditorDetail, allOf(contains('登录'), contains('版主'), contains('更新')));
        expect(find.byType(TabBar), findsNothing);
        expect(musicEditKey('wall'), findsNothing);
        expect(edit.posts, isEmpty);

        // Asked again: still none.
        await tester.tap(musicEditKey('retry'));
        await tester.pumpAndSettle();
        expect(edit.gets, hasLength(2));
        expect(find.text(tr.noEditor), findsOneWidget);
        expect(edit.posts, isEmpty);

        // The forum finished updating (or the member logged in): the retry opens the editor.
        edit.page = bgmMusicSample('mod_page.html');
        await tester.tap(musicEditKey('retry'));
        await tester.pumpAndSettle();
        expect(find.text(tr.noEditor), findsNothing);
        expect(musicEditKey('row-2002'), findsOneWidget);
      });
    }

    testWidgets('no editor in each language', (tester) async {
      for (final (locale, words) in [
        (AppLocale.en, ['logged-in', 'moderators', 'updating']),
        (AppLocale.zhTw, ['登入', '版主', '更新']),
      ]) {
        final edit = MusicEditForum(page: bgmMusicSample('mod_page_denied.html'));
        await pumpMusicEdit(tester, edit, locale: locale);
        final tr = musicTr.bgmMusic.edit;
        expect(find.text(tr.noEditorDetail), findsOneWidget, reason: '$locale');
        for (final word in words) {
          expect(tr.noEditorDetail, contains(word));
        }
      }
    });

    testWidgets('no answer: a failure with a retry', (tester) async {
      final edit = MusicEditForum()..page = null;
      await pumpMusicEdit(tester, edit);
      expect(find.byType(FailureView), findsOneWidget);
      expect(find.byType(CircularProgressIndicator), findsNothing);
      expect(edit.posts, isEmpty);

      edit.page = bgmMusicSample('mod_page.html');
      await tester.tap(find.byKey(failureRetryKey));
      await tester.pumpAndSettle();
      expect(edit.gets, hasLength(2));
      expect(find.byType(FailureView), findsNothing);
      expect(musicEditKey('row-2002'), findsOneWidget);
    });
  });

  group('a load that failed', () {
    testWidgets('not upgraded, told by the op: its own words, and a retry', (tester) async {
      var upgraded = false;
      final edit = MusicEditForum(
        answer: (op, body) => upgraded
            ? MusicEditForum.defaultAnswer(op, body)
            : (status: 200, data: bgmMusicSample('mod_err_not_upgraded.json')),
      );
      await pumpMusicEdit(tester, edit);
      expect(find.text(musicTr.bgmMusic.errors.notUpgraded), findsOneWidget);
      // The tabs stay: the configuration was read.
      expect(find.byType(TabBar), findsOneWidget);

      upgraded = true;
      await tester.tap(find.byKey(failureRetryKey));
      await tester.pumpAndSettle();
      expect(find.text(musicTr.bgmMusic.errors.notUpgraded), findsNothing);
      expect(musicEditKey('row-2002'), findsOneWidget);
      // Only the list was asked again, with the form hash kept.
      expect(edit.gets, hasLength(1));
      expect(edit.ops, ['list', 'list']);
    });

    testWidgets('no answer: a failure with a retry', (tester) async {
      var answers = false;
      final edit = MusicEditForum(answer: (op, body) => answers ? MusicEditForum.defaultAnswer(op, body) : null);
      await pumpMusicEdit(tester, edit);
      expect(find.byType(FailureView), findsOneWidget);
      answers = true;
      await tester.tap(find.byKey(failureRetryKey));
      await tester.pumpAndSettle();
      expect(find.byType(FailureView), findsNothing);
      expect(musicEditKey('row-2001'), findsOneWidget);
    });

    testWidgets('a reload that failed keeps the list, with a note and a retry', (tester) async {
      var answers = true;
      final edit = MusicEditForum(answer: (op, body) => answers ? MusicEditForum.defaultAnswer(op, body) : null);
      await pumpMusicEdit(tester, edit);
      expect(musicEditKey('stale'), findsNothing);

      answers = false;
      await tester.tap(musicEditKey('refresh'));
      await tester.pumpAndSettle();
      expect(edit.ops, ['list', 'list']);
      expect(find.byType(FailureView), findsNothing);
      expect(musicEditKey('row-2002'), findsOneWidget);
      expect(musicEditKey('row-2001'), findsOneWidget);
      expect(musicEditKey('stale'), findsOneWidget);
      expect(find.text(musicTr.bgmMusic.edit.reloadFailed), findsOneWidget);
      // The counts stay too.
      expect(find.descendant(of: musicEditKey('tab-matched'), matching: find.text('3')), findsOneWidget);

      answers = true;
      await tester.tap(musicEditKey('stale-retry'));
      await tester.pumpAndSettle();
      expect(musicEditKey('stale'), findsNothing);
      expect(musicEditKey('row-2002'), findsOneWidget);
    });

    testWidgets('a refused reload says why in the note', (tester) async {
      var busy = false;
      final edit = MusicEditForum(
        answer: (op, body) =>
            busy ? (status: 200, data: bgmMusicSample('mod_err_busy.json')) : MusicEditForum.defaultAnswer(op, body),
      );
      await pumpMusicEdit(tester, edit);
      busy = true;
      await tester.tap(musicEditKey('refresh'));
      await tester.pumpAndSettle();
      final t = musicTr;
      expect(
        find.text(t.general.withNote(text: t.bgmMusic.edit.reloadFailed, note: t.bgmMusic.errors.busy)),
        findsOneWidget,
      );
      expect(musicEditKey('row-2002'), findsOneWidget);
    });

    testWidgets('another tab that failed shows no rows of the tab before', (tester) async {
      final edit = MusicEditForum(
        answer: (op, body) => body['tab'] == 'matched' ? null : MusicEditForum.defaultAnswer(op, body),
      );
      await pumpMusicEdit(tester, edit);
      await tester.tap(musicEditKey('tab-matched'));
      await tester.pumpAndSettle();
      expect(find.byType(FailureView), findsOneWidget);
      expect(musicEditKey('row-2002'), findsNothing);
      expect(musicEditKey('stale'), findsNothing);
    });

    testWidgets('another search that failed shows no rows of the search before', (tester) async {
      final edit = MusicEditForum(
        answer: (op, body) => body['kw'] == 'gone' ? null : MusicEditForum.defaultAnswer(op, body),
      );
      await pumpMusicEdit(tester, edit);
      await tester.enterText(musicEditKey('search'), 'gone');
      await tester.testTextInput.receiveAction(TextInputAction.search);
      await tester.pumpAndSettle();
      expect(find.byType(FailureView), findsOneWidget);
      expect(musicEditKey('row-2002'), findsNothing);
    });
  });

  group('the tabs', () {
    Finder count(String tab, String n) => find.descendant(of: musicEditKey('tab-$tab'), matching: find.text(n));

    testWidgets("the six of the web page with the plugin's counts; the doubt tab counts itself", (tester) async {
      final edit = MusicEditForum();
      await pumpMusicEdit(tester, edit);
      final tr = musicTr.bgmMusic.edit.tabs;
      expect(
        [for (final tab in tester.widgetList<Tab>(find.byType(Tab))) (tab.key! as ValueKey<String>).value],
        [
          for (final name in ['unmatched', 'doubt', 'pending', 'matched', 'excluded', 'log']) 'bgmmusic-edit-tab-$name',
        ],
      );
      for (final name in [tr.unmatched, tr.doubt, tr.pending, tr.matched, tr.excluded, tr.log]) {
        expect(find.text(name), findsOneWidget);
      }
      expect(
        [tr.unmatched, tr.doubt, tr.pending, tr.matched, tr.excluded, tr.log],
        [
          '未匹配',
          '待确认',
          '排队中',
          '已收录',
          '已排除',
          '记录',
        ],
      );
      expect(count('unmatched', '2'), findsOneWidget);
      expect(count('pending', '1'), findsOneWidget);
      expect(count('matched', '3'), findsOneWidget);
      expect(count('excluded', '2'), findsOneWidget);
      // The plugin does not count the doubtful matches, and the log has no count.
      expect(find.descendant(of: musicEditKey('tab-doubt'), matching: find.byType(Badge)), findsNothing);
      expect(find.descendant(of: musicEditKey('tab-log'), matching: find.byType(Badge)), findsNothing);

      await tester.tap(musicEditKey('tab-doubt'));
      await tester.pumpAndSettle();
      expect(edit.bodiesOf('list').last['tab'], 'doubt');
      expect(count('doubt', '1'), findsOneWidget);
      expect(musicEditKey('row-2003'), findsOneWidget);

      // Kept on the other tabs while it counts the same threads.
      await tester.tap(musicEditKey('tab-excluded'));
      await tester.pumpAndSettle();
      expect(count('doubt', '1'), findsOneWidget);
      expect(musicEditKey('row-2009'), findsOneWidget);

      // Another search: it no longer counts these threads.
      await tester.enterText(musicEditKey('search'), 'Sample');
      await tester.testTextInput.receiveAction(TextInputAction.search);
      await tester.pumpAndSettle();
      expect(find.descendant(of: musicEditKey('tab-doubt'), matching: find.byType(Badge)), findsNothing);

      await tester.tap(musicEditKey('tab-log'));
      await tester.pumpAndSettle();
      expect(edit.ops.last, 'log');
      expect(musicEditKey('log-44'), findsOneWidget);
    });

    testWidgets('a write drops the doubt count read before it', (tester) async {
      final edit = MusicEditForum();
      await pumpMusicEdit(tester, edit, tab: 'doubt');
      expect(count('doubt', '1'), findsOneWidget);
      await tester.tap(musicEditKey('tab-unmatched'));
      await tester.pumpAndSettle();
      expect(count('doubt', '1'), findsOneWidget);
      await tester.tap(musicEditKey('exclude-2001'));
      await tester.pumpAndSettle();
      expect(find.descendant(of: musicEditKey('tab-doubt'), matching: find.byType(Badge)), findsNothing);
    });

    testWidgets('a write drops the doubt count at once: a tab opened before its reload is answered', (tester) async {
      // The reload after the write is overtaken by the tab's own load: that answer must not bring the old count back.
      final edit = MusicEditForum();
      await pumpMusicEdit(tester, edit, tab: 'doubt');
      await tester.tap(musicEditKey('tab-matched'));
      await tester.pumpAndSettle();
      expect(count('doubt', '1'), findsOneWidget);
      final reload = Completer<void>();
      var excluded = false;
      edit.hold = (op, body) {
        if (op == 'exclude') excluded = true;
        return op == 'list' && excluded && body['tab'] == 'matched' ? reload.future : null;
      };
      await tester.tap(musicEditKey('exclude-2006'));
      await tester.pump();
      await tester.pump();
      await tester.tap(musicEditKey('tab-unmatched'));
      await tester.pumpAndSettle();
      reload.complete();
      await tester.pumpAndSettle();
      expect(edit.ops, ['list', 'list', 'exclude', 'list', 'list']);
      expect(edit.bodiesOf('list').last['tab'], 'unmatched');
      expect(find.descendant(of: musicEditKey('tab-doubt'), matching: find.byType(Badge)), findsNothing);
    });

    testWidgets("a screen reader hears a tab's count with its name", (tester) async {
      final handle = tester.ensureSemantics();
      await pumpMusicEdit(tester, MusicEditForum());
      final tr = musicTr.bgmMusic.edit;
      // The tab bar adds the tab's position after the label.
      final label = RegExp.escape(tr.tabCount(tab: tr.tabs.matched, n: 3));
      expect(find.bySemanticsLabel(RegExp('^$label')), findsOneWidget);
      handle.dispose();
    });
  });

  group('the board selector', () {
    DropdownButton<int> selector(WidgetTester tester) => tester.widget(musicEditKey('forum'));

    testWidgets("the configuration's boards, names decoded; a choice reaches the list", (tester) async {
      final edit = MusicEditForum();
      await pumpMusicEdit(tester, edit);
      final tr = musicTr.bgmMusic.edit;
      expect(selector(tester).value, 0);
      expect(selector(tester).items!.map((e) => e.value), [0, 21, 22]);
      // All boards: no board is sent.
      expect(edit.bodiesOf('list').single.containsKey('fid'), isFalse);

      await tester.tap(musicEditKey('forum'));
      await tester.pumpAndSettle();
      expect(find.text(tr.allForums), findsWidgets);
      expect(find.text('音乐区'), findsWidgets);
      // The name is HTML-escaped twice on the page: decoded to what the forum shows.
      await tester.tap(find.text("原声 & 同人 'A'").last);
      await tester.pumpAndSettle();
      expect(edit.bodiesOf('list').last, {'tab': 'unmatched', 'fid': '22', 'page': '1'});
      expect(selector(tester).value, 22);
    });

    testWidgets('another board starts at its first page', (tester) async {
      // `mod.js` sets `L.page = 1` on a board change: the page shown of one board means nothing in another.
      final edit = MusicEditForum(
        answer: (op, body) => musicList([musicRow(2100)], total: 90),
      );
      await pumpMusicEdit(tester, edit);
      await tester.tap(musicEditKey('next'));
      await tester.pumpAndSettle();
      expect(edit.bodiesOf('list').last['page'], '2');
      await tester.tap(musicEditKey('forum'));
      await tester.pumpAndSettle();
      await tester.tap(find.text("原声 & 同人 'A'").last);
      await tester.pumpAndSettle();
      expect(edit.bodiesOf('list').last, {'tab': 'unmatched', 'fid': '22', 'page': '1'});
      expect(find.text(musicTr.bgmMusic.edit.pageOf(page: 1, pages: 3)), findsOneWidget);
    });

    testWidgets("the route's board is preselected when the member edits it", (tester) async {
      final edit = MusicEditForum();
      await pumpMusicEdit(tester, edit, fid: 22);
      expect(selector(tester).value, 22);
      expect(edit.bodiesOf('list').single['fid'], '22');

      final other = MusicEditForum();
      await pumpMusicEdit(tester, other, fid: 99);
      expect(selector(tester).value, 0);
      expect(other.bodiesOf('list').single.containsKey('fid'), isFalse);
    });

    testWidgets('one board is the only choice', (tester) async {
      final edit = MusicEditForum(page: musicEditPage(forums: [(21, '音乐区')]));
      await pumpMusicEdit(tester, edit);
      expect(selector(tester).value, 21);
      expect(selector(tester).items!.map((e) => e.value), [21]);
      expect(edit.bodiesOf('list').single['fid'], '21');
      // One board: the rows do not name it.
      expect(find.textContaining('音乐区 ·'), findsNothing);
    });
  });

  group('the search', () {
    Future<void> search(WidgetTester tester, String text) async {
      await tester.enterText(musicEditKey('search'), text);
      await tester.testTextInput.receiveAction(TextInputAction.search);
      await tester.pumpAndSettle();
    }

    testWidgets('a title or a thread id, trimmed, from the first page; cleared', (tester) async {
      final edit = MusicEditForum(
        answer: (op, body) => {
          ...musicList([musicRow(2101), musicRow(2102)], total: 70),
        },
      );
      await pumpMusicEdit(tester, edit);
      expect(find.text(musicTr.bgmMusic.edit.searchHint), findsOneWidget);
      expect(musicEditKey('clear-search'), findsNothing);
      await tester.tap(musicEditKey('next'));
      await tester.pumpAndSettle();
      expect(edit.bodiesOf('list').last['page'], '2');

      await search(tester, '  Sample Single ');
      expect(edit.bodiesOf('list').last, {'tab': 'unmatched', 'page': '1', 'kw': 'Sample Single'});

      await search(tester, '2002');
      expect(edit.bodiesOf('list').last['kw'], '2002');

      await tester.tap(musicEditKey('clear-search'));
      await tester.pumpAndSettle();
      expect(edit.bodiesOf('list').last.containsKey('kw'), isFalse);
      expect(tester.widget<TextField>(musicEditKey('search')).controller!.text, isEmpty);
    });

    testWidgets('kept across the tabs', (tester) async {
      final edit = MusicEditForum();
      await pumpMusicEdit(tester, edit);
      await search(tester, 'Album');
      await tester.tap(musicEditKey('tab-matched'));
      await tester.pumpAndSettle();
      expect(edit.bodiesOf('list').last, {'tab': 'matched', 'page': '1', 'kw': 'Album'});
    });
  });

  group('pages', () {
    testWidgets('by the total; the buttons and the total', (tester) async {
      final edit = MusicEditForum(
        answer: (op, body) => musicList([musicRow(2100 + int.parse(body['page']!))], total: 65),
      );
      await pumpMusicEdit(tester, edit);
      final tr = musicTr.bgmMusic.edit;
      expect(find.text(tr.pageOf(page: 1, pages: 3)), findsOneWidget);
      expect(find.text(tr.total(n: 65)), findsOneWidget);

      await tester.tap(find.byTooltip(tr.nextPage));
      await tester.pumpAndSettle();
      expect(edit.bodiesOf('list').last['page'], '2');
      expect(find.text(tr.pageOf(page: 2, pages: 3)), findsOneWidget);
      expect(musicEditKey('row-2102'), findsOneWidget);
      expect(musicEditKey('row-2101'), findsNothing);

      await tester.tap(find.byTooltip(tr.nextPage));
      await tester.pumpAndSettle();
      // The last page: a press does nothing.
      await tester.tap(find.byTooltip(tr.nextPage));
      await tester.pumpAndSettle();
      expect(edit.bodiesOf('list'), hasLength(3));

      await tester.tap(find.byTooltip(tr.previousPage));
      await tester.pumpAndSettle();
      expect(edit.bodiesOf('list').last['page'], '2');
    });

    testWidgets('one page: no buttons, the total stays', (tester) async {
      await pumpMusicEdit(tester, MusicEditForum());
      expect(musicEditKey('next'), findsNothing);
      expect(find.text(musicTr.bgmMusic.edit.total(n: 2)), findsOneWidget);
    });

    testWidgets('a page past the end is read again as the last there is', (tester) async {
      var total = 65;
      final edit = MusicEditForum(
        answer: (op, body) {
          final page = int.parse(body['page']!);
          return musicList([if (page <= (total + 29) ~/ 30) musicRow(2100 + page)], total: total);
        },
      );
      await pumpMusicEdit(tester, edit);
      await tester.tap(musicEditKey('next'));
      await tester.pumpAndSettle();
      await tester.tap(musicEditKey('next'));
      await tester.pumpAndSettle();
      expect(musicEditKey('row-2103'), findsOneWidget);

      // Another editor emptied the last page meanwhile.
      total = 31;
      await tester.tap(musicEditKey('refresh'));
      await tester.pumpAndSettle();
      expect(edit.bodiesOf('list').map((b) => b['page']).toList(), ['1', '2', '3', '3', '2']);
      expect(musicEditKey('row-2102'), findsOneWidget);
      expect(find.text(musicTr.bgmMusic.edit.pageOf(page: 2, pages: 2)), findsOneWidget);
    });

    testWidgets('no thread: said so', (tester) async {
      await pumpMusicEdit(tester, MusicEditForum(answer: (op, body) => musicList([])));
      expect(find.text(musicTr.bgmMusic.edit.empty), findsOneWidget);
    });
  });

  group('one load at a time', () {
    testWidgets("an older tab's answer is dropped", (tester) async {
      final slow = Completer<void>();
      final edit = MusicEditForum()..hold = (op, body) => body['tab'] == 'matched' ? slow.future : null;
      await pumpMusicEdit(tester, edit);
      await tester.tap(musicEditKey('tab-matched'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      await tester.tap(musicEditKey('tab-pending'));
      await tester.pumpAndSettle();
      expect(musicEditKey('row-2004'), findsOneWidget);

      // The matched tab's answer comes last: it is not shown on the queued tab.
      slow.complete();
      await tester.pumpAndSettle();
      expect(musicEditKey('row-2004'), findsOneWidget);
      expect(musicEditKey('row-2007'), findsNothing);
      expect(edit.bodiesOf('list').map((b) => b['tab']).toList(), ['unmatched', 'matched', 'pending']);
    });

    testWidgets('the configuration of an account that left is a failure, no endless wait', (tester) async {
      final page = Completer<void>();
      final edit = MusicEditForum()..holdPage = (() => page.future);
      await pumpMusicEdit(tester, edit, settle: false);
      expect(find.byType(CircularProgressIndicator), findsOneWidget);
      // The account changed; the page has not heard of it.
      edit.uid = 1001;
      page.complete();
      await tester.pumpAndSettle();
      expect(find.byType(FailureView), findsOneWidget);
      expect(find.byType(CircularProgressIndicator), findsNothing);
      expect(edit.posts, isEmpty);
    });
  });
}
