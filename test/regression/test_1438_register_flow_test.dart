import 'dart:convert';
import 'dart:io';

import 'package:dio/dio.dart';
import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:talker_flutter/talker_flutter.dart';
import 'package:tsdm_client/exceptions/exceptions.dart';
import 'package:tsdm_client/extensions/fp.dart';
import 'package:tsdm_client/features/authentication/repository/authentication_repository.dart';
import 'package:tsdm_client/features/authentication/repository/models/register_form.dart';
import 'package:tsdm_client/features/authentication/view/register_page.dart';
import 'package:tsdm_client/features/authentication/widgets/captcha_image.dart';
import 'package:tsdm_client/features/notification/bloc/auto_notification_cubit.dart';
import 'package:tsdm_client/features/notification/repository/notification_repository.dart';
import 'package:tsdm_client/features/settings/repositories/settings_repository.dart';
import 'package:tsdm_client/i18n/strings.g.dart';
import 'package:tsdm_client/instance.dart';
import 'package:tsdm_client/shared/models/models.dart';
import 'package:tsdm_client/shared/providers/cookie_provider/cookie_provider.dart';
import 'package:tsdm_client/shared/providers/net_client_provider/net_client_provider.dart';
import 'package:tsdm_client/shared/providers/net_client_provider/net_error_saver.dart';
import 'package:tsdm_client/shared/providers/providers.dart';
import 'package:tsdm_client/shared/providers/storage_provider/models/database/database.dart';
import 'package:tsdm_client/shared/providers/storage_provider/storage_provider.dart';

/// A 1x1 png, the captcha the forum of the page test serves.
final List<int> _png = base64Decode(
  'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNkYPhfDwAChwGA60e6kgAAAABJRU5ErkJggg==',
);

/// Sign up in the app: the form is sent as the forum's page would send it, in the session the form came from, and
/// the account the forum made is the one this device uses from then on. A refusal changes nothing.
void main() {
  const alice = UserLoginInfo(username: 'Alice', uid: 1);
  late AppDatabase db;
  late StorageProvider storage;
  late SettingsRepository settings;
  late CookieProvider current;

  setUpAll(() {
    talker = TalkerFlutter.init(settings: TalkerSettings(enabled: false));
  });
  setUp(() async {
    db = AppDatabase(NativeDatabase.memory());
    storage = StorageProvider(db, {}, {});
    current = CookieProvider(alice, {'marker': 'Alice'});
    settings = SettingsRepository(storage);
    getIt
      ..registerSingleton<StorageProvider>(storage)
      ..registerSingleton<CookieProvider>(current)
      ..registerSingleton<SettingsRepository>(settings)
      ..registerSingleton<NetErrorSaver>(NetErrorSaver())
      ..registerFactory<CookieProvider>(CookieProvider.buildEmpty, instanceName: ServiceKeys.empty);
    await settings.init();
    await settings.setValue<String>(SettingsKeys.loginUsername, 'Alice');
    await settings.setValue<int>(SettingsKeys.loginUid, 1);
    await storage.saveCookie(username: 'Alice', uid: 1, cookie: {'marker': 'Alice'});
  });
  tearDown(() async {
    await getIt.reset();
    await settings.dispose();
    await db.close();
  });

  for (final accepted in [false, true]) {
    test('sign up ${accepted ? 'logs in as the new account' : 'refused keeps the account in use'}', () async {
      final page = File('test/data/register_form.html').readAsStringSync();
      RequestOptions? posted;
      final repo = AuthenticationRepository(
        user: alice,
        clientFactory: (cookie) {
          expect(identical(cookie, current), isFalse);
          final dio = Dio()
            ..interceptors.add(
              InterceptorsWrapper(
                onRequest: (options, handler) async {
                  final String response;
                  if (options.method == 'POST') {
                    posted = options;
                    expect(await cookie.read('marker'), 'sign-up-session');
                    response = accepted
                        ? "succeedhandle_register('url', '感谢您注册', {'username':'Carol','usergroup':'新手上路','uid':'1002'});"
                        : "errorhandle_register('该用户名已被注册', {});";
                  } else {
                    await cookie.write('marker', 'sign-up-session');
                    response = page;
                  }
                  handler.resolve(Response<String>(requestOptions: options, data: response, statusCode: 200));
                },
              ),
            );
          return NetClientProvider.buildNoCookie(dio: dio, cookie: cookie);
        },
      );
      addTearDown(repo.dispose);

      final form = (await repo.fetchRegisterForm().run()).unwrap();
      final result = await repo
          .register(
            values: {'o34Rtv': 'Carol', 'R3qf1l': 'test', 'jEYeT3': 'test', 'ayI94N': ''},
            captcha: 'abcd',
          )
          .run();

      // Sent where the form says, as an ajax post answered through the `register` handler.
      final uri = posted!.uri;
      expect(uri.path, endsWith('/member.php'));
      expect(uri.queryParameters, {'mod': 'register', 'inajax': '1', 'handlekey': 'register'});
      expect(posted!.headers[HttpHeaders.refererHeader], isNotNull);
      expect(posted!.data as Map, {
        ...form.hidden,
        'o34Rtv': 'Carol',
        'R3qf1l': 'test',
        'jEYeT3': 'test',
        'ayI94N': '',
        'seccodehash': 'cSnCh6rd',
        'seccodemodid': 'member::register',
        'seccodeverify': 'abcd',
      });

      if (accepted) {
        final done = result.unwrap();
        expect(done, isA<RegisterLoggedIn>());
        expect(repo.currentUser?.uid, 1002);
        expect(settings.currentSettings.loginUid, 1002);
        expect(settings.currentSettings.loginUsername, 'Carol');
        expect(await current.read('marker'), 'sign-up-session');
      } else {
        final e = result.unwrapErr();
        expect(e, isA<RegisterRejectedException>());
        expect(e.message, '该用户名已被注册');
        expect(repo.currentUser?.uid, 1);
        expect(settings.currentSettings.loginUid, 1);
        expect(await current.read('marker'), 'Alice');
      }
    });
  }

  test('sign up without a form fetched', () async {
    final repo = AuthenticationRepository(user: alice, clientFactory: (cookie) => fail('nothing is sent'));
    addTearDown(repo.dispose);
    expect((await repo.register(values: const {}).run()).unwrapErr(), isA<RegisterFormNotFoundException>());
    expect((await repo.fetchRegisterCaptchaImage().run()).unwrapErr(), isA<RegisterFormNotFoundException>());
  });

  for (final closed in [false, true]) {
    testWidgets(
      'the page ${closed ? 'offers the browser when the forum has no form' : 'draws the fields of the form'}',
      (
        tester,
      ) async {
        tester.view
          ..physicalSize = const Size(400, 900)
          ..devicePixelRatio = 1;
        addTearDown(tester.view.reset);
        final page = closed
            ? '<html><body><div id="messagetext" class="alert_error"><p>抱歉，目前站点禁止新用户注册</p></div></body></html>'
            : File('test/data/register_form.html').readAsStringSync();
        final repo = AuthenticationRepository(
          clientFactory: (cookie) => NetClientProvider.buildNoCookie(
            dio: Dio()
              ..interceptors.add(
                InterceptorsWrapper(
                  onRequest: (options, handler) => handler.resolve(
                    options.uri.path.endsWith('misc.php')
                        ? Response<List<int>>(requestOptions: options, data: _png, statusCode: 200)
                        : Response<String>(requestOptions: options, data: page, statusCode: 200),
                  ),
                ),
              ),
            cookie: cookie,
          ),
        );
        addTearDown(repo.dispose);
        await tester.pumpWidget(
          RepositoryProvider<AuthenticationRepository>.value(
            value: repo,
            child: TranslationProvider(child: const MaterialApp(home: RegisterPage())),
          ),
        );
        for (var i = 0; i < 8; i++) {
          await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
          await tester.pump(const Duration(milliseconds: 50));
        }
        final tr = LocaleSettings.instance.currentTranslations.registerPage;
        if (closed) {
          expect(find.text('抱歉，目前站点禁止新用户注册'), findsOneWidget);
          expect(find.text(tr.openInBrowser), findsOneWidget);
          expect(find.byType(TextFormField), findsNothing);
        } else {
          // The four fields of the page and the captcha.
          expect(find.byType(TextFormField), findsNWidgets(5));
          for (final label in ['用户名', '密码', '确认密码', 'Email']) {
            expect(find.text(label), findsOneWidget);
          }
          expect(find.byType(CaptchaImage), findsOneWidget);
          // The password and its confirmation tell the platform they take a new password: a password manager may
          // offer a strong one.
          for (final label in ['密码', '确认密码']) {
            await tester.showKeyboard(find.widgetWithText(TextFormField, label));
            final autofill = tester.testTextInput.setClientArgs?['autofill'] as Map<String, Object?>?;
            expect(autofill?['hints'], [AutofillHints.newPassword], reason: label);
          }
          expect(find.widgetWithText(FilledButton, tr.submit), findsOneWidget);
          // Nothing is sent while a required field is empty.
          await tester.tap(find.widgetWithText(FilledButton, tr.submit));
          await tester.pump();
          expect(find.text(tr.fieldEmpty(name: '用户名')), findsOneWidget);
        }
        // The captcha's reload debounce.
        await tester.pump(const Duration(seconds: 5));
      },
    );
  }

  testWidgets('the sync still fetching after the wait: nothing is sent, and the page says so', (tester) async {
    tester.view
      ..physicalSize = const Size(400, 1600)
      ..devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final page = File('test/data/register_form.html').readAsStringSync();
    final posts = <String>[];
    final repo = AuthenticationRepository(
      clientFactory: (cookie) => NetClientProvider.buildNoCookie(
        dio: Dio()
          ..interceptors.add(
            InterceptorsWrapper(
              onRequest: (options, handler) {
                if (options.method == 'POST') {
                  posts.add(options.uri.path);
                }
                handler.resolve(
                  options.uri.path.endsWith('misc.php')
                      ? Response<List<int>>(requestOptions: options, data: _png, statusCode: 200)
                      : Response<String>(requestOptions: options, data: page, statusCode: 200),
                );
              },
            ),
          ),
        cookie: cookie,
      ),
    );
    final notices = NotificationRepository();
    final sync = AutoNotificationCubit(
      authenticationRepository: repo,
      notificationRepository: notices,
      storageProvider: storage,
    );
    addTearDown(() async {
      await sync.close();
      await notices.dispose();
      await repo.dispose();
    });
    await tester.pumpWidget(
      RepositoryProvider<AuthenticationRepository>.value(
        value: repo,
        child: BlocProvider.value(
          value: sync,
          child: TranslationProvider(
            child: MaterialApp(scaffoldMessengerKey: snackbarKey, home: const RegisterPage()),
          ),
        ),
      ),
    );
    for (var i = 0; i < 8; i++) {
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
      await tester.pump(const Duration(milliseconds: 50));
    }
    final tr = LocaleSettings.instance.currentTranslations;
    for (final (label, value) in [
      ('用户名', 'Alice'),
      ('密码', 'secret123'),
      ('确认密码', 'secret123'),
      ('Email', 'alice@example.com'),
    ]) {
      await tester.enterText(find.widgetWithText(TextFormField, label), value);
    }
    // The captcha's field, the last one.
    await tester.enterText(find.byType(TextFormField).last, 'abcd');
    if (find.byType(Checkbox).evaluate().isNotEmpty) {
      await tester.tap(find.byType(Checkbox));
    }
    await tester.pump();

    // A fetch of the auto sync in flight for longer than the wait.
    sync.emit(AutoNoticeStatePending(DateTime.now()));
    await tester.ensureVisible(find.widgetWithText(FilledButton, tr.registerPage.submit));
    await tester.tap(find.widgetWithText(FilledButton, tr.registerPage.submit));
    await tester.pump(const Duration(seconds: 4));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
    expect(posts, isEmpty, reason: 'not sent');
    expect(find.text(tr.loginPage.syncBusy).hitTestable(), findsOneWidget);
    // The snack bar and the captcha's reload debounce go by themselves.
    await tester.pump(const Duration(seconds: 5));
  });
}
