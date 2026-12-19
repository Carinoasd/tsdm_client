/// The assign page of the music index's editor in a test app (tests 1680 to 1689): a fake editor that answers each
/// `op` from the samples of test/data/bgmmusic (`mod_*`), can hold an answer back or give none, and records every
/// request; the page on its route in [MusicTestApp], opened from a button that records what the page closed with.
///
/// The samples (see `mod_thread.json`): thread 2002 with the candidates 7001 (0.41), the stub 7009 and the imported
/// 3000000001, read as "Sample Single" by "Alice"; a Bangumi search finds 7001, 7002 and 7003, `local` the index's
/// own 3000000001, 3000000002 (typed in by hand, without a page) and 7001, a store two releases known only by their
/// address, a pasted address the one release of that page; the music of the same work is 7004 and 7005.
library;

import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:tsdm_client/features/bgmmusic/repository/bgmmusic_mod_repository.dart';
import 'package:tsdm_client/features/bgmmusic/repository/bgmmusic_shared.dart';
import 'package:tsdm_client/features/bgmmusic/view/bgmmusic_assign_page.dart';
import 'package:tsdm_client/i18n/strings.g.dart';
import 'package:tsdm_client/routes/screen_paths.dart';
import 'package:tsdm_client/shared/models/data_saver_mode.dart';
import 'package:tsdm_client/utils/chinese_display/chinese_converter.dart';

import 'bgmmusic_mod_editor.dart';
import 'bgmmusic_pages.dart';

/// The translations of the language the test set.
Translations get assignT => LocaleSettings.instance.currentTranslations;

/// Finds the widget keyed `bgmmusic-assign-[what]`.
Finder assignKey(String what) => find.byKey(ValueKey('bgmmusic-assign-$what'));

/// Finds the widget keyed `bgmmusic-manual-[what]`.
Finder manualKey(String what) => find.byKey(ValueKey('bgmmusic-manual-$what'));

/// The answer of an `op`, decoded.
Map<String, dynamic> assignSample(String name) => jsonDecode(bgmMusicSample(name)) as Map<String, dynamic>;

/// An answer with the JSON [json].
BgmMusicHttp assignJson(Object? json, {int status = 200}) => (status: status, data: jsonEncode(json));

/// A release known only by its address, as an outside source finds it.
Map<String, Object?> assignUrlItem(String url, {String name = 'Sample Outside', String? link}) => {
  'sid': 0,
  'url': url,
  'link': link ?? url,
  'name': name,
  'cn': '',
  'artist': 'Carol',
  'date': '2023-05-06',
  'img': '',
  'pf': 'mora · 2 首',
  'eps': 0,
};

/// A fake editor: the page (form hash and sources of `mod_page.html`), and each `op` answered by [answer], else by
/// [defaultAnswer].
final class AssignEditor {
  /// [answer] answers an `op` before [defaultAnswer] (null hands it on; [none] is no answer at all). [hold] keeps the
  /// answer of an `op` back until the future it returns completes (null: answered at once).
  AssignEditor({this.answer, this.hold});

  /// The answer of an `op`; null to leave it to [defaultAnswer].
  BgmMusicHttp? Function(String op, Map<String, String> body)? answer;

  /// Holds the answer of an `op` back.
  Future<void>? Function(String op, Map<String, String> body)? hold;

  /// Returned by [answer] when no answer comes (a timeout).
  static const BgmMusicHttp none = (status: -2, data: null);

  /// The editor's page; null answers the forum's message page (no editor).
  String? page = bgmMusicSample('mod_page.html');

  /// The account logged in.
  int? uid = 1000;

  /// The urls asked with GET.
  final gets = <String>[];

  /// The POSTs: the `op` and the body without its form hash.
  final posts = <(String, Map<String, String>)>[];

  /// The `op`s sent, in order.
  List<String> get ops => [for (final (op, _) in posts) op];

  /// The bodies of `op` [op].
  List<Map<String, String>> bodiesOf(String op) => [
    for (final (o, body) in posts)
      if (o == op) body,
  ];

  /// A repository of the account logged in now.
  BgmMusicModRepository repo() => BgmMusicModRepository(
    currentUid: () => uid,
    get: (url) async {
      gets.add(url);
      return (status: 200, data: page ?? bgmMusicSample('mod_page_denied.html'));
    },
    post: (url, body) async {
      expect(url, startsWith('$bgmMusicModUrl&op='));
      final op = url.substring('$bgmMusicModUrl&op='.length);
      expect(body['formhash'], 'XXXXXXXX');
      final sent = {...body}..remove('formhash');
      posts.add((op, sent));
      await hold?.call(op, sent);
      final reply = answer?.call(op, sent) ?? defaultAnswer(op, sent);
      return reply.status == none.status ? null : reply;
    },
  );

  static int _count(String? ids) => (ids ?? '').split(',').where((e) => e.isNotEmpty).length;

  /// The samples; a write answers for the threads it was sent.
  static BgmMusicHttp defaultAnswer(String op, Map<String, String> body) => switch (op) {
    'thread' => (status: 200, data: bgmMusicSample('mod_thread.json')),
    'search' when (body['kw'] ?? '').startsWith('http') => (status: 200, data: bgmMusicSample('mod_search_url.json')),
    'search' => (
      status: 200,
      data: bgmMusicSample(switch (body['src']) {
        'bgm' => 'mod_search_bgm.json',
        'local' => 'mod_search_local.json',
        _ => 'mod_search_store.json',
      }),
    ),
    'related' => (status: 200, data: bgmMusicSample('mod_related.json')),
    'assign' => assignJson({
      'n': _count(body['tids']),
      'batch': 51,
      'sids': [
        for (final s in (body['sids'] ?? '').split(','))
          if (s.isNotEmpty) int.parse(s),
        // The releases imported from the addresses get ids of the index.
        for (final (i, u) in (body['urls'] ?? '').split('\n').indexed)
          if (u.isNotEmpty) 3000000100 + i,
      ],
      'same': <Object?>[],
      'partial': false,
    }),
    'manual' => assignJson({
      'n': _count(body['tids']),
      'batch': 52,
      'sid': 3000000004,
      'same': <Object?>[],
      'sids': [3000000004],
    }),
    'exclude' => assignJson({'n': _count(body['tids']), 'batch': 55}),
    'rematch' => (status: 200, data: bgmMusicSample('mod_rematch.json')),
    'undo' => assignJson({'n': 1, 'skip': 0, 'left': 0}),
    _ => assignJson({'error': 'bad_op'}, status: 400),
  };
}

/// The assign page in an app: [editor] behind it, what it closed with in [results], the pages of releases it was
/// asked to open in [links].
final class AssignApp {
  /// Constructor.
  AssignApp(this.editor);

  /// The editor.
  final AssignEditor editor;

  /// The app around the page; its `opened` has the thread page.
  final app = MusicTestApp(MusicFakeForum(wall: musicEditorWall));

  /// What the page closed with, one for each time it was opened.
  final results = <Object?>[];

  /// The pages of releases the member opened.
  final links = <String>[];

  /// Open the page for thread [tid] ([tids], [query] and [next] as the editor's list passes them) in a window of
  /// [size]. Without [settle] the page is left as it is after its first frames (an answer held back).
  Future<void> open(
    WidgetTester tester, {
    int tid = 2002,
    List<int> tids = const [],
    String? query,
    List<int> next = const [],
    AppLocale locale = AppLocale.zhCn,
    ChineseDisplayMode chineseDisplay = ChineseDisplayMode.off,
    Size size = const Size(800, 2400),
    bool settle = true,
  }) async {
    await app.pump(
      tester,
      (_) => Builder(
        builder: (context) => Scaffold(
          body: Center(
            child: TextButton(
              key: const ValueKey('opener'),
              onPressed: () async => results.add(
                await context.pushNamed<Object?>(
                  ScreenPaths.bgmMusicAssign,
                  pathParameters: {'tid': '$tid'},
                  queryParameters: BgmMusicAssignPage.routeQuery(fid: 21, tids: tids, query: query, next: next),
                ),
              ),
              child: const Text('open'),
            ),
          ),
        ),
      ),
      locale: locale,
      chineseDisplay: chineseDisplay,
      size: size,
      pages: {
        ScreenPaths.bgmMusicAssign: (state) => BgmMusicAssignPage.fromRoute(
          state,
          repository: editor.repo,
          dataSaver: DataSaverMode.always,
          openLink: links.add,
        ),
      },
    );
    await tester.tap(find.byKey(const ValueKey('opener')));
    if (settle) {
      await tester.pumpAndSettle();
    } else {
      // The route's transition, the page still waiting.
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
    }
  }

  /// Log in as [uid], as a switch from the avatar menu ends.
  Future<void> switchTo(WidgetTester tester, int uid) async {
    editor.uid = uid;
    app.auth.switchTo(uid);
    await tester.pumpAndSettle();
  }
}

/// Bring [finder] on the screen: on a small screen the list builds only what is near, so it is scrolled to first.
Future<void> assignReveal(WidgetTester tester, Finder finder) async {
  if (finder.evaluate().isEmpty) {
    await tester.scrollUntilVisible(finder, 200, scrollable: find.byType(Scrollable).first, maxScrolls: 200);
  }
  await tester.ensureVisible(finder);
  await tester.pumpAndSettle();
}

/// Show tab [tab] (`candidates`, `search`, `related`, `manual`).
Future<void> assignTab(WidgetTester tester, String tab) async {
  await assignReveal(tester, assignKey('tab-$tab'));
  await tester.tap(assignKey('tab-$tab'));
  await tester.pumpAndSettle();
}

/// Type [text] in the search box and send it with the keyboard's search key.
Future<void> assignSearch(WidgetTester tester, String text) async {
  await tester.enterText(assignKey('query'), text);
  await tester.testTextInput.receiveAction(TextInputAction.search);
  await tester.pumpAndSettle();
}

/// Search source [key] from now on.
Future<void> assignSource(WidgetTester tester, String key) async {
  await assignReveal(tester, assignKey('source'));
  await tester.tap(assignKey('source'));
  await tester.pumpAndSettle();
  await tester.tap(assignKey('source-$key').last);
  await tester.pumpAndSettle();
}

/// Tick or untick the release keyed [key] (`s7001`, `u<address>`) in the list offered.
Future<void> assignPick(WidgetTester tester, String key) async {
  await assignReveal(tester, assignKey('check-$key'));
  await tester.tap(assignKey('check-$key'));
  await tester.pumpAndSettle();
}

/// The text of the snack bar shown, null for none.
String? assignSnackText(WidgetTester tester) {
  final bar = find.byType(SnackBar);
  if (bar.evaluate().isEmpty) return null;
  final content = tester.widget<SnackBar>(bar.first).content;
  return content is Text ? content.data : null;
}

/// Whether [button] (found by its key) can be pressed.
bool assignEnabled(WidgetTester tester, Finder button) => tester.widget<ButtonStyleButton>(button).onPressed != null;
