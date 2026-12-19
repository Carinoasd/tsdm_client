/// The editor's page of a release of the music index (tests 1690 to 1694): a fake editor that answers each `op` from
/// the samples of test/data/bgmmusic (`mod_*`), can hold an answer back or give none, and records every request; the
/// page on its route in [MusicTestApp], opened from a button that records what the page closed with.
///
/// The samples: release 7001 ("Sample Single", Chinese name 示例单曲 set by an editor over the fetched 示例单曲旧名,
/// Alice, from Bangumi, 4 threads); release 3000000002 ("Sample Doujin", 示例同人专辑, Bob, typed in by hand, no page,
/// 1 thread). A move searches the index (`local`): 3000000001, 3000000002 and 7001. `override` answers batch 61,
/// `manual` 53, `move` 4 threads in batch 60, `refresh` ok with an outside site limiting the plugin.
library;

import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:tsdm_client/features/bgmmusic/repository/bgmmusic_mod_repository.dart';
import 'package:tsdm_client/features/bgmmusic/repository/bgmmusic_shared.dart';
import 'package:tsdm_client/features/bgmmusic/view/bgmmusic_release_edit_page.dart';
import 'package:tsdm_client/i18n/strings.g.dart';
import 'package:tsdm_client/routes/screen_paths.dart';
import 'package:tsdm_client/shared/models/data_saver_mode.dart';
import 'package:tsdm_client/utils/chinese_display/chinese_converter.dart';

import 'bgmmusic_mod_editor.dart';
import 'bgmmusic_pages.dart';

/// The translations of the language the test set.
Translations get editT => LocaleSettings.instance.currentTranslations;

/// Finds the widget keyed `bgmmusic-release-edit-[what]`.
Finder editKey(String what) => find.byKey(ValueKey('bgmmusic-release-edit-$what'));

/// An answer with the JSON [json].
BgmMusicHttp editJson(Object? json, {int status = 200}) => (status: status, data: jsonEncode(json));

/// The release typed in by hand of the samples.
const int editManualSid = 3000000002;

/// A fake editor: the page (form hash and sources of `mod_page.html`), and each `op` answered by [answer], else by
/// [defaultAnswer].
final class ReleaseEditor {
  /// [answer] answers an `op` before [defaultAnswer] (null hands it on; [none] is no answer at all). [hold] keeps the
  /// answer of an `op` back until the future it returns completes (null: answered at once).
  ReleaseEditor({this.answer, this.hold});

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

  /// The samples.
  static BgmMusicHttp defaultAnswer(String op, Map<String, String> body) => switch (op) {
    'subject' when body['sid'] == '$editManualSid' => (status: 200, data: bgmMusicSample('mod_subject_manual.json')),
    'subject' => (status: 200, data: bgmMusicSample('mod_subject.json')),
    'override' => (status: 200, data: bgmMusicSample('mod_override.json')),
    'refresh' => (status: 200, data: bgmMusicSample('mod_refresh.json')),
    'manual' => (status: 200, data: bgmMusicSample('mod_manual_edit.json')),
    'move' => (status: 200, data: bgmMusicSample('mod_move.json')),
    'search' when body['src'] == 'local' => (status: 200, data: bgmMusicSample('mod_search_local.json')),
    'search' => (status: 200, data: bgmMusicSample('mod_search_store.json')),
    'related' => (status: 200, data: bgmMusicSample('mod_related.json')),
    'undo' => editJson({'n': 1, 'skip': 0, 'left': 0}),
    _ => editJson({'error': 'bad_op'}, status: 400),
  };
}

/// The page in an app: [editor] behind it, what it closed with in [results], the pages it was asked to open in
/// [links].
final class ReleaseEditApp {
  /// Constructor.
  ReleaseEditApp(this.editor);

  /// The editor.
  final ReleaseEditor editor;

  /// The app around the page.
  final app = MusicTestApp(MusicFakeForum(wall: musicEditorWall));

  /// What the page closed with, one for each time it was opened.
  final results = <Object?>[];

  /// The pages outside the app the member opened.
  final links = <String>[];

  /// Open the page of release [sid] in a window of [size], the text scaled by [textScale]. Without [settle] the page
  /// is left as it is after its first frames (an answer held back).
  Future<void> open(
    WidgetTester tester, {
    int sid = 7001,
    AppLocale locale = AppLocale.zhCn,
    ChineseDisplayMode chineseDisplay = ChineseDisplayMode.off,
    Size size = const Size(800, 2400),
    double textScale = 1,
    bool settle = true,
  }) async {
    if (textScale != 1) {
      tester.platformDispatcher.textScaleFactorTestValue = textScale;
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    }
    await app.pump(
      tester,
      (_) => Builder(
        builder: (context) => Scaffold(
          body: Center(
            child: TextButton(
              key: const ValueKey('opener'),
              onPressed: () async => results.add(
                await context.pushNamed<Object?>(
                  ScreenPaths.bgmMusicReleaseEdit,
                  pathParameters: {'sid': '$sid'},
                  queryParameters: {'fid': '21'},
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
      pages: {ScreenPaths.bgmMusicReleaseEdit: page},
    );
    await tester.tap(find.byKey(const ValueKey('opener')));
    if (settle) {
      await tester.pumpAndSettle();
    } else {
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
    }
  }

  /// The real page of the route, on [editor].
  Widget page(GoRouterState state) => BgmMusicReleaseEditPage.fromRoute(
    state,
    repository: editor.repo,
    dataSaver: DataSaverMode.always,
    openLink: links.add,
  );

  /// Log in as [uid], as a switch from the avatar menu ends.
  Future<void> switchTo(WidgetTester tester, int uid) async {
    editor.uid = uid;
    app.auth.switchTo(uid);
    await tester.pumpAndSettle();
  }

  /// Go back as the system's Back does (the page may ask first), once what was typed last is built.
  Future<void> back(WidgetTester tester) async {
    await tester.pump();
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
  }
}

/// The text of the field of override key [key].
String editFieldText(WidgetTester tester, String key) =>
    tester.widget<TextField>(editKey('field-$key')).controller!.text;

/// The decoration of the field of override key [key].
InputDecoration editFieldDecoration(WidgetTester tester, String key) =>
    tester.widget<TextField>(editKey('field-$key')).decoration!;

/// Bring [finder] in view and tap it.
Future<void> editTap(WidgetTester tester, Finder finder) async {
  await tester.ensureVisible(finder);
  await tester.pumpAndSettle();
  await tester.tap(finder);
  await tester.pumpAndSettle();
}

/// The text of the snack bar shown, null for none.
String? editSnackText(WidgetTester tester) {
  final bar = find.byType(SnackBar);
  if (bar.evaluate().isEmpty) return null;
  final content = tester.widget<SnackBar>(bar.last).content;
  return content is Text ? content.data : null;
}

/// The label of the action of the snack bar shown, null for none.
String? editSnackAction(WidgetTester tester) {
  final bar = find.byType(SnackBar);
  if (bar.evaluate().isEmpty) return null;
  return tester.widget<SnackBar>(bar.last).action?.label;
}

/// Whether [button] (found by its key) can be pressed.
bool editEnabled(WidgetTester tester, Finder button) => tester.widget<ButtonStyleButton>(button).onPressed != null;
