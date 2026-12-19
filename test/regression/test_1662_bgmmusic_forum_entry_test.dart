/// The forum page's entry to the music wall of the music index plugin (`bgmmusic`):
///
/// - The menu item and the chip are there only when the plugin answered that the forum is a music board; any other
///   answer (not a music board, refused, no plugin, no answer) or none yet gives no item. Both open the wall of the
///   forum, with the thread type the forum page is filtered by.
/// - The plugin is asked once per account and forum (its bare page, not the whole wall), again after no answer; a
///   forum id that is not a number is not asked.
/// - Another account asks again, without the answer of the account before meanwhile; an account switched while the
///   probe of the account before is out: the answer for the new account is kept.
library;

import 'dart:async';

import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:talker_flutter/talker_flutter.dart';
import 'package:tsdm_client/features/bgmmusic/repository/bgmmusic_repository.dart';
import 'package:tsdm_client/features/bgmmusic/repository/bgmmusic_shared.dart';
import 'package:tsdm_client/features/bgmmusic/widgets/music_forum_entry.dart';
import 'package:tsdm_client/features/settings/repositories/settings_repository.dart';
import 'package:tsdm_client/i18n/strings.g.dart';
import 'package:tsdm_client/instance.dart';
import 'package:tsdm_client/routes/screen_paths.dart';
import 'package:tsdm_client/shared/models/models.dart';
import 'package:tsdm_client/shared/providers/storage_provider/models/database/database.dart';
import 'package:tsdm_client/shared/providers/storage_provider/storage_provider.dart';
import 'package:tsdm_client/widgets/list_app_bar/list_app_bar.dart';

/// The plugin's bare page of a music board (index.inc.php with `embed=1`), cut to what tells it apart.
const _boardPage =
    '<!doctype html><html><body><div id="bgmmusic-app" data-api="plugin.php?id=bgmmusic:api" data-embed="1" '
    'data-frame="app" data-fid="21" data-typeid="0"></div></body></html>';

/// The forum's message for a forum that is no music board (`showmessage` with `inajax`).
const _otherPage = '<?xml version="1.0" encoding="utf-8"?>\n<root><![CDATA[not a music board]]></root>';

void main() {
  setUpAll(() async {
    talker = TalkerFlutter.init(settings: TalkerSettings(enabled: false));
    await LocaleSettings.setLocale(AppLocale.zhCn);
  });
  setUp(BgmMusicRepository.resetMemory);

  String menu() => LocaleSettings.instance.currentTranslations.bgmMusic.menu;

  /// A page holding what [build] makes, under a router that records the walls opened.
  Future<List<String>> pumpWith(WidgetTester tester, Widget Function(BuildContext context) build) async {
    final opened = <String>[];
    final router = GoRouter(
      routes: [
        GoRoute(
          path: '/',
          builder: (context, _) => Scaffold(body: Center(child: build(context))),
        ),
        GoRoute(
          path: ScreenPaths.bgmMusicWall,
          name: ScreenPaths.bgmMusicWall,
          builder: (_, state) {
            opened.add(state.uri.toString());
            return const SizedBox();
          },
        ),
      ],
    );
    addTearDown(router.dispose);
    await tester.pumpWidget(TranslationProvider(child: MaterialApp.router(routerConfig: router)));
    await tester.pumpAndSettle();
    return opened;
  }

  testWidgets('a music board gives the item, opening its wall', (tester) async {
    MenuCustomItem? item;
    final opened = await pumpWith(tester, (context) {
      item = bgmMusicMenuItem(context, fid: 21, access: const BgmMusicAvailable());
      return const SizedBox();
    });
    expect(item, isNotNull);
    expect(item!.id, 'bgmmusic-wall');
    expect(item!.description, menu());
    expect(item!.icon, Icons.library_music_outlined);
    // Not awaited: the push completes when the wall is closed.
    unawaited(Future.value(item!.onSelected()));
    await tester.pumpAndSettle();
    expect(opened, ['/bgmMusicWall?fid=21']);
  });

  testWidgets('the item carries the thread type the forum page is filtered by', (tester) async {
    MenuCustomItem? item;
    final opened = await pumpWith(tester, (context) {
      item = bgmMusicMenuItem(context, fid: 21, access: const BgmMusicAvailable(), typeId: '3');
      return const SizedBox();
    });
    unawaited(Future.value(item!.onSelected()));
    await tester.pumpAndSettle();
    expect(opened, ['/bgmMusicWall?fid=21&typeid=3']);
  });

  for (final (name, access) in <(String, BgmMusicAccess?)>[
    ('not a music board', const BgmMusicDisabled()),
    ('refused', const BgmMusicForbidden('no_permission', login: true)),
    ('no plugin', const BgmMusicPluginAbsent()),
    ('no answer', const BgmMusicUnanswered()),
    ('not asked yet', null),
  ]) {
    testWidgets('$name: no item', (tester) async {
      MenuCustomItem? item;
      await pumpWith(tester, (context) {
        item = bgmMusicMenuItem(context, fid: 21, access: access);
        return const SizedBox();
      });
      expect(item, isNull);
    });
  }

  testWidgets('the chip names the wall and opens it', (tester) async {
    final opened = await pumpWith(tester, (_) => const BgmMusicEntryChip(fid: 21));
    expect(find.widgetWithText(ActionChip, menu()), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('bgmmusic-entry-chip')));
    await tester.pumpAndSettle();
    expect(opened, ['/bgmMusicWall?fid=21']);
  });

  testWidgets('the chip carries the thread type; one that is no number or "all" is left out', (tester) async {
    for (final (typeId, expected) in [
      ('7', '/bgmMusicWall?fid=21&typeid=7'),
      ('0', '/bgmMusicWall?fid=21'),
      ('abc', '/bgmMusicWall?fid=21'),
    ]) {
      final opened = await pumpWith(tester, (_) => BgmMusicEntryChip(fid: 21, typeId: typeId));
      await tester.tap(find.byKey(const ValueKey('bgmmusic-entry-chip')));
      await tester.pumpAndSettle();
      expect(opened, [expected], reason: 'type $typeId');
    }
  });

  group('asking', () {
    late List<String> gets;
    late BgmMusicHttp? Function() answer;

    BgmMusicForumEntry entry() => BgmMusicForumEntry(
      repository: () => BgmMusicRepository(
        currentUid: () => 0,
        get: (url) async {
          gets.add(url);
          return answer();
        },
      ),
    );

    setUp(() {
      gets = [];
      answer = () => (status: 200, data: _boardPage);
    });

    test('once per forum, with the bare page and not the wall; the change of the answer is told', () async {
      final e = entry();
      expect(await e.ask('21'), isTrue);
      expect(e.access, isA<BgmMusicAvailable>());
      expect(gets, ['$bgmMusicPageUrl&fid=21&embed=1&frame=app&inajax=1']);
      expect(gets.single, isNot(contains('bgmmusic:api')), reason: 'the whole wall is not downloaded to learn this');
      expect(await e.ask('21'), isFalse);
      expect(gets, hasLength(1));
    });

    test('not a music board: no change to tell; no answer: asked again next time', () async {
      answer = () => (status: 200, data: _otherPage);
      final e = entry();
      expect(await e.ask('22'), isFalse);
      expect(e.access, isA<BgmMusicDisabled>());
      answer = () => null;
      final again = entry();
      expect(await again.ask('23'), isFalse);
      expect(again.access, isA<BgmMusicUnanswered>());
      expect(await again.ask('23'), isFalse);
      expect(gets.where((u) => u.contains('fid=23')), hasLength(2));
    });

    test('a forum id that is not a number is not asked', () async {
      final e = entry();
      expect(await e.ask('abc'), isFalse);
      expect(await e.ask(''), isFalse);
      expect(await e.ask('0'), isFalse);
      expect(gets, isEmpty);
      expect(e.access, isNull);
    });
  });

  /// The settings of an app logged in as 1000, registered for the test.
  Future<SettingsRepository> loggedIn() async {
    final db = AppDatabase(NativeDatabase.memory());
    final settings = SettingsRepository(StorageProvider(db, {}, {}));
    await settings.init();
    await settings.setValue(SettingsKeys.loginUid, 1000);
    getIt.registerSingleton<SettingsRepository>(settings);
    addTearDown(() async {
      getIt.unregister<SettingsRepository>();
      await settings.dispose();
      await db.close();
    });
    return settings;
  }

  test("another account asks again and does not see the first one's answer", () async {
    final settings = await loggedIn();
    int uid() => settings.currentSettings.loginUid;
    final asked = <int>[];
    final answers = <Completer<BgmMusicHttp?>>[];
    final e = BgmMusicForumEntry(
      repository: () => BgmMusicRepository(
        currentUid: uid,
        get: (url) {
          asked.add(uid());
          answers.add(Completer());
          return answers.last.future;
        },
      ),
    );
    final first = e.ask('21');
    await Future<void>.delayed(Duration.zero);
    answers.single.complete((status: 200, data: _boardPage));
    expect(await first, isTrue);
    expect(e.access, isA<BgmMusicAvailable>());

    await settings.setValue(SettingsKeys.loginUid, 1001);
    final second = e.ask('21');
    await Future<void>.delayed(Duration.zero);
    // The same forum is asked again for the new account; meanwhile the answer of the account before is not shown.
    expect(asked, [1000, 1001]);
    expect(e.access, isNull);
    answers.last.complete((status: 200, data: _otherPage));
    expect(await second, isTrue, reason: 'the entry goes away');
    expect(e.access, isA<BgmMusicDisabled>());
  });

  test('an account switched while the probe of the account before is out: the new answer is kept', () async {
    final settings = await loggedIn();
    int uid() => settings.currentSettings.loginUid;
    final answers = <Completer<BgmMusicHttp?>>[];
    final e = BgmMusicForumEntry(
      repository: () => BgmMusicRepository(
        currentUid: uid,
        get: (url) {
          answers.add(Completer());
          return answers.last.future;
        },
      ),
    );
    final old = e.ask('21');
    await Future<void>.delayed(Duration.zero);
    // The forum page reloads for the account switched to and asks again.
    await settings.setValue(SettingsKeys.loginUid, 1001);
    final current = e.ask('21');
    await Future<void>.delayed(Duration.zero);
    expect(answers, hasLength(2));
    // The answer for the account before comes first: dropped, without forgetting the newer ask.
    answers[0].complete((status: 200, data: _boardPage));
    expect(await old, isFalse);
    answers[1].complete((status: 200, data: _boardPage));
    expect(await current, isTrue);
    expect(e.access, isA<BgmMusicAvailable>());
  });

  test('the account changed during the only probe: the entry shown before goes away and the page is told', () async {
    final settings = await loggedIn();
    int uid() => settings.currentSettings.loginUid;
    final answers = <Completer<BgmMusicHttp?>>[];
    final e = BgmMusicForumEntry(
      repository: () => BgmMusicRepository(
        currentUid: uid,
        get: (url) {
          answers.add(Completer());
          return answers.last.future;
        },
      ),
    );
    final first = e.ask('21');
    await Future<void>.delayed(Duration.zero);
    answers.single.complete((status: 200, data: _boardPage));
    expect(await first, isTrue);

    // Asked for forum 22 as account 1000; the account changes before the answer.
    final second = e.ask('22');
    await Future<void>.delayed(Duration.zero);
    await settings.setValue(SettingsKeys.loginUid, 1001);
    answers.last.complete((status: 200, data: _boardPage));
    // The answer is not this account's: nothing is shown, and the page hears that the entry it showed is gone.
    expect(await second, isTrue);
    expect(e.access, isNull);
    // The same forum is asked again for the new account.
    final third = e.ask('22');
    await Future<void>.delayed(Duration.zero);
    expect(answers, hasLength(3));
    answers.last.complete((status: 200, data: _boardPage));
    expect(await third, isTrue);
    expect(e.access, isA<BgmMusicAvailable>());
  });
}
