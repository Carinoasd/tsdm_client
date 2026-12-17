/// The forum page's entry to the poster wall of the Bangumi index plugin:
///
/// - The menu item is there only when the plugin answered that the forum is indexed; any other answer (not enabled,
///   refused, no plugin, no answer) or none yet gives no item. The item opens the wall of the forum.
/// - The plugin is asked once per account and forum (`typeid=-1`), again after no answer; a forum id that is not a
///   number is not asked.
/// - Another account asks again, without the answer of the account before meanwhile; an account switched while the
///   probe of the account before is out: the answer for the new account is kept.
library;

import 'dart:async';
import 'dart:io';

import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:talker_flutter/talker_flutter.dart';
import 'package:tsdm_client/features/bgmindex/models/bgmindex.dart';
import 'package:tsdm_client/features/bgmindex/repository/bgmindex_repository.dart';
import 'package:tsdm_client/features/bgmindex/widgets/wall_forum_entry.dart';
import 'package:tsdm_client/features/settings/repositories/settings_repository.dart';
import 'package:tsdm_client/i18n/strings.g.dart';
import 'package:tsdm_client/instance.dart';
import 'package:tsdm_client/routes/screen_paths.dart';
import 'package:tsdm_client/shared/models/models.dart';
import 'package:tsdm_client/shared/providers/storage_provider/models/database/database.dart';
import 'package:tsdm_client/shared/providers/storage_provider/storage_provider.dart';
import 'package:tsdm_client/widgets/list_app_bar/list_app_bar.dart';

void main() {
  setUpAll(() async {
    talker = TalkerFlutter.init(settings: TalkerSettings(enabled: false));
    await LocaleSettings.setLocale(AppLocale.zhCn);
  });
  setUp(BgmIndexRepository.resetMemory);

  const info = BgmIndexForumInfo(forum: BgmIndexForum(fid: 10, name: 'A'));

  /// The menu item [access] gives, built in a page under a router that records where it went.
  Future<(MenuCustomItem?, List<String>)> itemOf(WidgetTester tester, BgmIndexAccess? access) async {
    MenuCustomItem? item;
    final opened = <String>[];
    final router = GoRouter(
      routes: [
        GoRoute(
          path: '/',
          builder: (context, _) {
            item = bgmIndexMenuItem(context, fid: 10, access: access);
            return const SizedBox();
          },
        ),
        GoRoute(
          path: ScreenPaths.bgmIndexWall,
          name: ScreenPaths.bgmIndexWall,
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
    return (item, opened);
  }

  testWidgets('an indexed forum gives the item, opening its wall', (tester) async {
    final (item, opened) = await itemOf(tester, const BgmIndexAvailable(info));
    expect(item, isNotNull);
    expect(item!.id, 'bgmindex-wall');
    expect(item.description, LocaleSettings.instance.currentTranslations.bgmIndex.menu);
    expect(item.icon, Icons.view_module_outlined);
    // Not awaited: the push completes when the wall is closed.
    unawaited(Future.value(item.onSelected()));
    await tester.pumpAndSettle();
    expect(opened, ['/bgmIndexWall/10']);
  });

  for (final (name, access) in [
    ('not enabled', const BgmIndexDisabled()),
    ('refused', const BgmIndexForbidden('no_permission', login: true)),
    ('no plugin', const BgmIndexPluginAbsent()),
    ('no answer', const BgmIndexUnanswered()),
    ('not asked yet', null),
  ]) {
    testWidgets('$name: no item', (tester) async {
      final (item, _) = await itemOf(tester, access);
      expect(item, isNull);
    });
  }

  group('asking', () {
    late List<String> gets;
    late BgmIndexHttp? Function() answer;

    BgmIndexForumEntry entry() => BgmIndexForumEntry(
      repository: () => BgmIndexRepository(
        currentUid: () => 0,
        get: (url) async {
          gets.add(url);
          return answer();
        },
        post: (url, body) async => fail('no POST expected'),
      ),
    );

    setUp(() {
      gets = [];
      answer = () => (status: 200, data: File('test/data/bgmindex/probe_member.json').readAsStringSync());
    });

    test('once per forum; the change of the answer is told', () async {
      final e = entry();
      expect(await e.ask('11'), isTrue);
      expect(e.access, isA<BgmIndexAvailable>());
      expect(gets, ['${BgmIndexRepository.apiUrl}&do=list&fid=11&typeid=-1']);
      expect(await e.ask('11'), isFalse);
      expect(gets, hasLength(1));
    });

    test('not enabled: no change to tell; no answer: asked again next time', () async {
      answer = () => (status: 404, data: '{"error":"forum_disabled"}');
      final e = entry();
      expect(await e.ask('12'), isFalse);
      expect(e.access, isA<BgmIndexDisabled>());
      answer = () => null;
      final again = entry();
      expect(await again.ask('13'), isFalse);
      expect(await again.ask('13'), isFalse);
      expect(gets.where((u) => u.contains('fid=13')), hasLength(2));
    });

    test('a forum id that is not a number is not asked', () async {
      final e = entry();
      expect(await e.ask('abc'), isFalse);
      expect(await e.ask(''), isFalse);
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
    final answers = <Completer<BgmIndexHttp?>>[];
    final e = BgmIndexForumEntry(
      repository: () => BgmIndexRepository(
        currentUid: uid,
        get: (url) {
          asked.add(uid());
          answers.add(Completer());
          return answers.last.future;
        },
        post: (url, body) async => fail('no POST expected'),
      ),
    );
    String member() => File('test/data/bgmindex/probe_member.json').readAsStringSync();
    final first = e.ask('11');
    await Future<void>.delayed(Duration.zero);
    answers.single.complete((status: 200, data: member()));
    expect(await first, isTrue);
    expect(e.access, isA<BgmIndexAvailable>());

    await settings.setValue(SettingsKeys.loginUid, 1001);
    final second = e.ask('11');
    await Future<void>.delayed(Duration.zero);
    // The same forum is asked again for the new account; meanwhile the answer of the account before is not shown.
    expect(asked, [1000, 1001]);
    expect(e.access, isNull);
    answers.last.complete((status: 404, data: '{"error":"forum_disabled"}'));
    expect(await second, isTrue, reason: 'the item goes away');
    expect(e.access, isA<BgmIndexDisabled>());
  });

  test('an account switched while the probe of the account before is out: the new answer is kept', () async {
    final settings = await loggedIn();
    int uid() => settings.currentSettings.loginUid;
    final answers = <Completer<BgmIndexHttp?>>[];
    final e = BgmIndexForumEntry(
      repository: () => BgmIndexRepository(
        currentUid: uid,
        get: (url) {
          answers.add(Completer());
          return answers.last.future;
        },
        post: (url, body) async => fail('no POST expected'),
      ),
    );
    final old = e.ask('10');
    await Future<void>.delayed(Duration.zero);
    // The forum page reloads for the account switched to and asks again.
    await settings.setValue(SettingsKeys.loginUid, 1001);
    final current = e.ask('10');
    await Future<void>.delayed(Duration.zero);
    expect(answers, hasLength(2));
    String member() => File('test/data/bgmindex/probe_member.json').readAsStringSync();
    // The answer for the account before comes first: dropped, without forgetting the newer ask.
    answers[0].complete((status: 200, data: member()));
    expect(await old, isFalse);
    answers[1].complete((status: 200, data: member()));
    expect(await current, isTrue);
    expect(e.access, isA<BgmIndexAvailable>());
  });
}
