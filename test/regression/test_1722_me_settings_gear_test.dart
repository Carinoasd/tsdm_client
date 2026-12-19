/// The "me" tab has a settings gear in its app bar, on the first screen for a member and a guest alike: the settings
/// row at the end of the list stays, a screen or two of entries down.
library;

import 'dart:async';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:talker_flutter/talker_flutter.dart';
import 'package:tsdm_client/features/authentication/repository/authentication_repository.dart';
import 'package:tsdm_client/features/me/view/me_page.dart';
import 'package:tsdm_client/features/settings/repositories/settings_repository.dart';
import 'package:tsdm_client/i18n/strings.g.dart';
import 'package:tsdm_client/instance.dart';
import 'package:tsdm_client/routes/screen_paths.dart';
import 'package:tsdm_client/shared/models/models.dart';
import 'package:tsdm_client/shared/providers/cookie_provider/cookie_provider.dart';
import 'package:tsdm_client/shared/providers/image_cache_provider/image_cache_provider.dart';
import 'package:tsdm_client/shared/providers/net_client_provider/net_client_provider.dart';
import 'package:tsdm_client/shared/providers/providers.dart';
import 'package:tsdm_client/shared/providers/storage_provider/models/database/database.dart';
import 'package:tsdm_client/shared/providers/storage_provider/storage_provider.dart';
import 'package:tsdm_client/shared/repositories/forum_home_repository/forum_home_repository.dart';

Translations get tr => LocaleSettings.instance.currentTranslations;

const _alice = UserLoginInfo(username: 'Alice', uid: 1000);

/// The services in order, their page and whether a guest is asked for a login.
const _services = <(String, String, bool)>[
  ('me-tasks', ScreenPaths.taskCenter, true),
  ('me-magic', ScreenPaths.magicCenter, true),
  ('me-bank', ScreenPaths.bank, true),
  ('me-ranklist', ScreenPaths.ranklist, false),
  ('me-activities', ScreenPaths.activities, true),
  ('me-medals', ScreenPaths.medalTitleHub, true),
  ('me-achievements', ScreenPaths.achievements, true),
  ('me-pokemon', ScreenPaths.pokemon, true),
];

final class _OfflineAdapter implements HttpClientAdapter {
  @override
  Future<ResponseBody> fetch(RequestOptions options, Stream<Uint8List>? requestStream, Future<void>? cancelFuture) =>
      throw DioException.connectionError(requestOptions: options, reason: 'offline');

  @override
  void close({bool force = false}) {}
}

final class _Auth extends Fake implements AuthenticationRepository {
  _Auth(this.currentUser);

  @override
  final UserLoginInfo? currentUser;
}

class _Stub extends StatelessWidget {
  const _Stub(this.state);

  final GoRouterState state;

  @override
  Widget build(BuildContext context) => Scaffold(appBar: AppBar(), body: Text('at ${state.uri}'));
}

Future<void> _settle(WidgetTester tester, {int rounds = 6}) async {
  for (var i = 0; i < rounds; i++) {
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
    await tester.pump(const Duration(milliseconds: 60));
  }
}

void main() {
  late AppDatabase db;
  late SettingsRepository settings;
  late GoRouter router;

  setUpAll(() async {
    talker = TalkerFlutter.init(settings: TalkerSettings(enabled: false));
  });

  setUp(() async {
    await LocaleSettings.setLocale(AppLocale.zhCn);
    db = AppDatabase(NativeDatabase.memory());
    final storage = StorageProvider(db, {}, {});
    settings = SettingsRepository(storage);
    getIt
      ..registerSingleton<StorageProvider>(storage)
      ..registerSingleton<SettingsRepository>(settings)
      ..registerFactory<CookieProvider>(CookieProvider.buildEmpty, instanceName: ServiceKeys.empty)
      ..registerSingleton<ImageCacheProvider>(
        ImageCacheProvider(NetClientProvider.buildNoCookie(dio: Dio()..httpClientAdapter = _OfflineAdapter())),
      );
    await settings.init();
  });

  tearDown(() async {
    router.dispose();
    await getIt.get<ImageCacheProvider>().dispose();
    await getIt.reset();
    await settings.dispose();
    await db.close();
  });

  Future<void> pump(
    WidgetTester tester, {
    required bool guest,
    Size size = const Size(411, 868),
    ForumHomeRepository? home,
  }) async {
    tester.view
      ..physicalSize = size
      ..devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    router = GoRouter(
      initialLocation: ScreenPaths.me,
      routes: [
        GoRoute(path: ScreenPaths.me, name: ScreenPaths.me, builder: (_, _) => const MePage()),
        for (final path in {
          ScreenPaths.login,
          ScreenPaths.loggedUserProfile,
          ScreenPaths.manageAccount,
          ScreenPaths.settings.path,
          ScreenPaths.about,
          ScreenPaths.editUserProfile,
          for (final (_, path, _) in _services) path,
        })
          GoRoute(path: path, name: path, builder: (_, state) => _Stub(state)),
      ],
    );
    await tester.pumpWidget(
      TranslationProvider(
        child: MultiRepositoryProvider(
          providers: [
            RepositoryProvider<AuthenticationRepository>.value(value: _Auth(guest ? null : _alice)),
            if (home != null) RepositoryProvider<ForumHomeRepository>.value(value: home),
          ],
          child: Builder(
            builder: (context) => MaterialApp.router(
              routerConfig: router,
              locale: TranslationProvider.of(context).flutterLocale,
              supportedLocales: AppLocaleUtils.supportedLocales,
              localizationsDelegates: GlobalMaterialLocalizations.delegates,
            ),
          ),
        ),
      ),
    );
    await _settle(tester);
  }

  final list = find.descendant(of: find.byKey(const ValueKey('me-page-list')), matching: find.byType(Scrollable)).first;

  Future<void> reveal(WidgetTester tester, Finder finder) async {
    await tester.scrollUntilVisible(finder, 200, scrollable: list);
    await tester.ensureVisible(finder);
    await _settle(tester, rounds: 2);
  }

  final gear = find.byKey(const ValueKey('me-settings-action'));

  for (final guest in [false, true]) {
    final who = guest ? 'a guest' : 'a member';
    testWidgets('$who: the gear is in the app bar and opens the settings', (tester) async {
      await pump(tester, guest: guest);
      expect(find.descendant(of: find.byType(AppBar), matching: gear), findsOneWidget);
      expect(tester.widget<IconButton>(gear).tooltip, tr.navigation.settings);
      // On the first screen, the list not scrolled.
      expect(gear.hitTestable(), findsOneWidget);
      await tester.tap(gear);
      await _settle(tester);
      expect(find.text('at ${ScreenPaths.settings.path}'), findsOneWidget);
      router.pop();
      await _settle(tester, rounds: 12);
      expect(find.text('at ${ScreenPaths.settings.path}'), findsNothing);
      expect(gear.hitTestable(), findsOneWidget);
    });
  }

  testWidgets('the settings row at the end of the list stays', (tester) async {
    await pump(tester, guest: false);
    await reveal(tester, find.byKey(const ValueKey('me-settings')));
    expect(find.byKey(const ValueKey('me-settings')), findsOneWidget);
  });

  testWidgets('a small phone with large text: the title and the gear both fit', (tester) async {
    tester.platformDispatcher.textScaleFactorTestValue = 1.3;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    await pump(tester, guest: false, size: const Size(360, 760));
    expect(gear.hitTestable(), findsOneWidget);
    expect(tester.takeException(), isNull);
    expect(tester.getRect(gear).right, lessThanOrEqualTo(360));
  });
}
